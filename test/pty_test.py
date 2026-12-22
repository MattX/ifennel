#!/usr/bin/env python3
"""End-to-end tests: run ifennel in a pseudo-terminal, type at it the way a
person would, and check what shows up on screen.

Run through `make test-pty`, which sets LUA_PATH and LUA_CPATH (fennel.lua,
lua/ and the built isocline module). IFENNEL_LUA picks the interpreter.
"""

import os
import pty
import re
import select
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import fcntl
import threading
import time
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LUA = os.environ.get("IFENNEL_LUA", "lua")
IFENNEL = [LUA, os.path.join(ROOT, "bin", "ifennel")]
LUAJIT = subprocess.run(
    [LUA, "-e", "io.write(jit and 'yes' or 'no')"], capture_output=True, text=True
).stdout == "yes"

ENTER = "\r"
UP = "\x1b[A"
END = "\x05"  # Ctrl-E
TAB = "\t"
CTRL_C = "\x03"
CTRL_D = "\x04"
CTRL_O = "\x0f"

ESCAPES = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\r")


class Repl:
    """ifennel running in a pty. Output is drained continuously by a thread:
    isocline restores the terminal with TCSADRAIN, so a reader that falls
    behind would leave the terminal in raw mode (and Ctrl-C would be typed
    as a character instead of raising SIGINT)."""

    def __init__(self, home, *args, cwd=None):
        env = dict(os.environ, HOME=home, TERM="xterm-256color")
        env.pop("NO_COLOR", None)
        env.pop("XDG_CONFIG_HOME", None)
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            try:
                os.chdir(cwd or home)
                os.execvpe(LUA, IFENNEL + list(args), env)
            finally:
                os._exit(127)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
        self.output = bytearray()
        self.lock = threading.Lock()
        self.mark = 0
        self.status = None
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()

    def _read(self):
        while True:
            try:
                ready, _, _ = select.select([self.fd], [], [], 0.05)
                if ready:
                    data = os.read(self.fd, 4096)
                    if not data:
                        return
                    with self.lock:
                        self.output += data
            except OSError:  # EIO once the child exits
                return

    def screen(self):
        """Output so far, with escape sequences stripped."""
        with self.lock:
            text = self.output.decode("utf-8", "replace")
        return ESCAPES.sub("", text)

    def type(self, keys):
        os.write(self.fd, keys.encode())

    def enter(self, form, n):
        """Enter form number n, and wait for the next prompt: isocline
        discards keys typed while a form is being evaluated."""
        self.type(form + ENTER)
        self.expect(r"In \[%d\]: " % (n + 1))

    def expect(self, pattern, timeout=10):
        """Wait for pattern to appear after the last match, and return it."""
        regex = re.compile(pattern)
        deadline = time.time() + timeout
        while time.time() < deadline:
            match = regex.search(self.screen(), self.mark)
            if match:
                self.mark = match.end()
                return match
            time.sleep(0.02)
        raise AssertionError(
            f"timed out waiting for {pattern!r}; screen after last match:\n"
            + self.screen()[self.mark:][-2000:]
        )

    def assert_quiet(self, pattern, wait=0.5):
        """Check that pattern does not show up within wait seconds."""
        time.sleep(wait)
        text = self.screen()[self.mark:]
        if re.search(pattern, text):
            raise AssertionError(f"unexpected {pattern!r} in:\n{text}")

    def wait(self, timeout=10):
        """Wait for the process to exit and return its exit code."""
        deadline = time.time() + timeout
        while time.time() < deadline:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                self.status = os.waitstatus_to_exitcode(status)
                return self.status
            time.sleep(0.02)
        raise AssertionError("ifennel did not exit:\n" + self.screen()[-2000:])

    def close(self):
        if self.status is None:
            try:
                os.kill(self.pid, signal.SIGKILL)
                os.waitpid(self.pid, 0)
            except (ProcessLookupError, ChildProcessError):
                pass
        os.close(self.fd)


class ReplTest(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="ifennel-test-")
        self.addCleanup(shutil.rmtree, self.home, ignore_errors=True)

    def start(self, *args, cwd=None):
        repl = Repl(self.home, *args, cwd=cwd)
        self.addCleanup(repl.close)
        repl.expect(r"Ctrl-D to exit")
        repl.expect(r"In \[1\]: ")
        return repl

    def write(self, path, text):
        path = os.path.join(self.home, path)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def test_evaluates_and_exits_on_ctrl_d(self):
        repl = self.start()
        repl.type("(+ 1 2)" + ENTER)
        repl.expect(r"Out\[1\]: 3\n")
        repl.expect(r"In \[2\]: ")
        repl.type(CTRL_D)
        self.assertEqual(0, repl.wait())

    def test_enter_on_incomplete_form_keeps_editing(self):
        repl = self.start()
        repl.type("(+ 1" + ENTER)
        repl.expect(r"\.\.\.: ")
        repl.assert_quiet(r"Out\[|error")
        # Up moves into the first line of the same form; if Enter had
        # submitted "(+ 1", Up would recall history instead.
        repl.type("2)" + UP + END + " 100" + ENTER)
        repl.expect(r"Out\[1\]: 103\n")

    def test_multiline_form_is_one_history_entry(self):
        repl = self.start()
        repl.type("(+ 1" + ENTER + "2)" + ENTER)
        repl.expect(r"Out\[1\]: 3\n")
        repl.type(CTRL_D)
        repl.wait()
        repl = self.start()
        repl.type(UP + ENTER)
        repl.expect(r"Out\[1\]: 3\n")

    def test_tab_completes_fields(self):
        repl = self.start()
        repl.type("(string.for" + TAB)
        repl.expect(r"\(string\.format")
        repl.type(' "<%d>" 5)' + ENTER)
        repl.expect(r'Out\[1\]: "<5>"')

    def test_tab_completes_name_bound_in_form(self):
        repl = self.start()
        repl.type("(let [my-long-name 3] (+ 1 my-lo" + TAB)
        repl.expect(r"\(\+ 1 my-long-name")
        repl.type("))" + ENTER)
        repl.expect(r"Out\[1\]: 4\n")

    def test_tab_completes_module(self):
        self.write("mymodule.fnl", "{:answer 42}\n")
        repl = self.start()
        repl.type("(. (require :mymo" + TAB)
        repl.expect(r"require :mymodule")
        repl.type(") :answer)" + ENTER)
        repl.expect(r"Out\[1\]: 42\n")

    def test_ctrl_o_shows_docs_and_keeps_input(self):
        repl = self.start()
        repl.enter('(fn add [a [b]] "Add [them]." (+ a b))', 1)
        repl.enter('(macro twice [x] "Do it twice." `(do ,x ,x))', 2)
        repl.type("(add" + CTRL_O)
        repl.expect(r"\(add a \[b\]\)\n\s+Add \[them\]\.\n")
        repl.expect(r"In \[3\]: \(add")
        repl.type(" 1 [2])" + ENTER)
        repl.expect(r"Out\[3\]: 3\n")
        repl.expect(r"In \[4\]: ")
        repl.type("(twice " + CTRL_O)
        repl.expect(r"\(twice x\)\n\s+Do it twice\.\n")

    # Ctrl-C works through a debug hook, and LuaJIT does not run hooks inside
    # compiled loops, so a tight loop cannot be interrupted there.
    @unittest.skipIf(LUAJIT, "LuaJIT does not run hooks in compiled loops")
    def test_ctrl_c_interrupts_evaluation(self):
        repl = self.start()
        repl.type("(while true)" + ENTER)
        time.sleep(0.3)
        repl.type(CTRL_C)
        repl.expect(r"interrupted!")
        repl.type("(+ 1 1)" + ENTER)
        repl.expect(r"Out\[2\]: 2\n")

    # Each coroutine has its own hook in PUC Lua, so these need the resume and
    # wrap wrappers.
    def check_interrupts(self, *forms):
        repl = self.start()
        for n, form in enumerate(forms[:-1], 1):
            repl.enter(form, n)
        repl.type(forms[-1] + ENTER)
        time.sleep(0.3)
        repl.type(CTRL_C)
        repl.expect(r"Runtime error: .*interrupted!")
        repl.type("(+ 1 1)" + ENTER)
        repl.expect(r"Out\[%d\]: 2\n" % (len(forms) + 1))

    @unittest.skipIf(LUAJIT, "LuaJIT does not run hooks in compiled loops")
    def test_ctrl_c_interrupts_wrapped_coroutine(self):
        self.check_interrupts("((coroutine.wrap #(while true)))")

    @unittest.skipIf(LUAJIT, "LuaJIT does not run hooks in compiled loops")
    def test_ctrl_c_interrupts_nested_coroutines(self):
        self.check_interrupts(
            "(fn spin [] (while true))",
            "(fn outer [] (coroutine.resume (coroutine.create spin)))",
            "(coroutine.resume (coroutine.create outer))",
        )

    def test_ctrl_c_interrupts_coroutine_scheduler(self):
        self.check_interrupts(
            "(fn task [] (while true (coroutine.yield)))",
            "(while true (let [co (coroutine.create task)]"
            " (for [_ 1 50] (coroutine.resume co))))",
        )

    def test_coroutines_behave_normally(self):
        repl = self.start()
        repl.enter("(local co (coroutine.create"
                  " (fn [a] (let [b (coroutine.yield (+ a 1))] (error b)))))",
                  1)
        repl.type("(coroutine.resume co 1)" + ENTER)
        repl.expect(r"Out\[2\]: true\s+2\n")
        repl.type("(coroutine.resume co {:e 5})" + ENTER)
        repl.expect(r"Out\[3\]: false\s+\{:e 5\}\n")
        repl.type("(coroutine.resume co)" + ENTER)
        repl.expect(r'Out\[4\]: false\s+"cannot resume dead coroutine"')
        repl.type("(icollect [x (coroutine.wrap #(for [i 1 3]"
                  " (coroutine.yield i)))] x)" + ENTER)
        repl.expect(r"Out\[5\]: \[1 2 3\]")
        repl.type("(coroutine.resume 1)" + ENTER)
        repl.expect(r"Runtime error: .*bad argument #1")

    def test_runtime_error_shows_user_frames(self):
        repl = self.start()
        repl.enter('(fn f [x] (error "boom") x)', 1)
        # Even a single function called from the entered form gets a traceback.
        repl.type("(+ 1 (f 1))" + ENTER)
        repl.expect(r"Runtime error: .*boom\nstack traceback:\n")
        trace = repl.expect(r"(?s)(.*?)In \[3\]: ").group(1)
        self.assertRegex(trace, r"in (function|upvalue|local) 'f'")
        # Nothing of fennel.repl or ifennel, which run everything via xpcall.
        self.assertNotRegex(trace, r"xpcall|fennel\.lua|ifennel")

    def test_error_in_entered_form_has_no_traceback(self):
        repl = self.start()
        repl.type('(error "boom")' + ENTER)
        repl.expect(r"Runtime error: .*boom\n")
        self.assertNotIn(
            "traceback", repl.expect(r"(?s).*?In \[2\]: ").group(0))

    def test_result_starts_on_fresh_line(self):
        repl = self.start()
        repl.type('(do (io.write "hi") 5)' + ENTER)
        # The row of spaces wraps in a terminal; here it follows the text.
        repl.expect(r"\nhi {100}Out\[1\]: 5\n")
        repl.type('(do (io.write "hi") nil)' + ENTER)
        repl.expect(r"\nhi {100}In \[3\]: ")

    def test_completes_local_that_shadows_global(self):
        repl = self.start()
        repl.enter("(local string {:zebra 1})", 1)
        repl.type("string.z" + TAB)
        repl.expect(r"string\.zebra")

    def test_loads_fennelrc(self):
        self.write(".fennelrc", "(set _G.rcvalue 42)\n")
        repl = self.start()
        repl.type("rcvalue" + ENTER)
        repl.expect(r"Out\[1\]: 42\n")

    def test_prefers_xdg_fennelrc(self):
        self.write(".fennelrc", "(set _G.rcvalue :home)\n")
        self.write(".config/fennel/fennelrc", "(set _G.rcvalue :xdg)\n")
        repl = self.start()
        repl.type("rcvalue" + ENTER)
        repl.expect(r'Out\[1\]: "xdg"')

    def test_no_fennelrc(self):
        self.write(".fennelrc", "(set _G.rcvalue 42)\n")
        repl = self.start("--no-fennelrc")
        repl.type("(tostring (. _G :rcvalue))" + ENTER)
        repl.expect(r'Out\[1\]: "nil"')

    def test_broken_fennelrc_still_starts(self):
        self.write(".fennelrc", '(error "broken rc")\n')
        repl = self.start()
        repl.type("(+ 2 2)" + ENTER)
        repl.expect(r"Out\[1\]: 4\n")
        self.assertIn("broken rc", repl.screen())

    def test_requires_fennel_modules(self):
        self.write("mymod.fnl", "{:answer 42}\n")
        repl = self.start()
        repl.type("(. (require :mymod) :answer)" + ENTER)
        repl.expect(r"Out\[1\]: 42\n")

    def test_path_and_load_flags(self):
        self.write("lib/other.fnl", "{:x 7}\n")
        self.write("pre.fnl", "(set _G.preloaded 5)\n")
        repl = self.start("--add-fennel-path", "lib/?.fnl", "-l", "pre.fnl")
        repl.type("(+ (. (require :other) :x) preloaded)" + ENTER)
        repl.expect(r"Out\[1\]: 12\n")

    def test_globals_allows_globals_from_earlier_load(self):
        self.write("pre.fnl", "(set _G.preloaded 5)\n")
        self.write("usesit.fnl", "{:x preloaded}\n")
        repl = self.start("-l", "pre.fnl", "--globals", "foo")
        repl.type("preloaded" + ENTER)
        repl.expect(r"Out\[1\]: 5\n")
        # The module searcher gets the same allowed globals.
        repl.type("(. (require :usesit) :x)" + ENTER)
        repl.expect(r"Out\[2\]: 5\n")

    def test_load_ignores_later_flags(self):
        self.write("hi.fnl", "(print :hi-from-load)\n")
        repl = self.start("-l", "hi.fnl", "--globals-only", "x")
        self.assertIn("hi-from-load", repl.screen())
        repl.type("print" + ENTER)
        repl.expect(r"unknown identifier: print")

    def test_load_respects_earlier_flags(self):
        self.write("hi.fnl", "(print :hi)\n")
        result = subprocess.run(
            IFENNEL + ["--globals-only", "x", "-l", self.home + "/hi.fnl"],
            capture_output=True, text=True, timeout=10,
            stdin=subprocess.DEVNULL,
        )
        self.assertEqual(1, result.returncode)
        self.assertIn("unknown identifier: print", result.stderr)

    def test_repl_flag(self):
        repl = self.start("--repl")
        repl.type("(+ 1 2)" + ENTER)
        repl.expect(r"Out\[1\]: 3\n")


class CommandLineTest(unittest.TestCase):
    def run_ifennel(self, *args):
        return subprocess.run(
            IFENNEL + list(args), capture_output=True, text=True, timeout=10,
            stdin=subprocess.DEVNULL,
        )

    def test_version(self):
        result = self.run_ifennel("--version")
        self.assertEqual(0, result.returncode)
        self.assertRegex(result.stdout, r"^ifennel \d+\.\d+\.\d+ \(Fennel ")

    def test_help(self):
        result = self.run_ifennel("--help")
        self.assertEqual(0, result.returncode)
        self.assertIn("--add-fennel-path", result.stdout)

    def test_unknown_option(self):
        result = self.run_ifennel("--nope")
        self.assertEqual(2, result.returncode)
        self.assertIn("unknown option: --nope", result.stderr)

    def test_failing_load_exits_1(self):
        result = self.run_ifennel("-l", "/nonexistent/file.fnl")
        self.assertEqual(1, result.returncode)
        self.assertIn("/nonexistent/file.fnl", result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
