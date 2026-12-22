;; ifennel: a friendlier Fennel REPL. fennel.repl does the evaluation, locals,
;; ,commands and error handling; we supply the line editor (isocline), input
;; and output highlighting, completion and IPython-style In/Out prompts.

(local fennel (require :fennel))
(local lexer (require :ifennel.lexer))
(local complete (require :ifennel.complete))

(fn history-file []
  (case (os.getenv :HOME)
    home (.. home "/.ifennel_history")))

(fn color? []
  (and (not (os.getenv :NO_COLOR)) (not= (os.getenv :TERM) :dumb)))

(fn sgr [code s]
  (if (color?) (.. "\027[" code "m" s "\027[0m") s))

(fn setup-editor [ic]
  (each [kind style (pairs lexer.theme)]
    (ic.style_def (.. :fnl- kind) style.ic))
  (ic.style_def :ic-prompt "ansi-green")
  ;; Continuation rows are padded to the prompt's width: "   ...: ".
  (ic.set_prompt_marker ": " "...: ")
  (ic.set_history (history-file) 1000)
  ;; Enter on an incomplete form inserts a newline, so the whole form stays
  ;; editable until it is submitted. Auto-closing would make every form look
  ;; complete, so Enter would submit `(fn f [x]` as `(fn f [x])`.
  (ic.set_is_complete #(not (lexer.incomplete? $)))
  ;; A trailing \ can be part of a string escape; never eat it on Enter.
  (ic.set_multiline_eol nil)
  (ic.enable :brace_insertion false)
  (ic.enable :brace_matching true)
  (ic.enable :beep false)
  (ic.set_hint_delay 250)
  (ic.set_highlighter lexer.highlight))

(fn forget-history-lines [ic lines]
  "isocline records each readline result; drop the pieces of a form read
over several calls so it can be stored as a whole. (Entries under two bytes
are never recorded.) A form edited in one buffer is already a single entry."
  (each [_ line (ipairs lines)]
    (when (< 1 (length line))
      (ic.history_remove_last))))

(fn fresh-line [ic]
  "Move to a new line unless the cursor is at the start of one, in case the
evaluated code printed something without a final newline. We can't tell where
the cursor is, so do as zsh does: a full row of spaces wraps onto the next line
only if something precedes it."
  (io.stdout:flush)
  (when (not= (os.getenv :TERM) :dumb)
    (case (ic.columns)
      width (do
              (io.stdout:write (string.rep " " width) "\r\027[K")
              (io.stdout:flush)))))

(fn user-frames [repl-fn]
  "How many stack frames, starting at the caller's caller, belong to code
entered in the REPL, and how many of those are Lua functions. repl-fn is the
function that called fennel.repl."
  (var count 0)
  (var lua-count 0)
  (var (user user-lua) (values 0 0))
  (var level 3)
  (var info (debug.getinfo level :Sf))
  (while (and info (not= info.func repl-fn))
    ;; The outermost xpcall is fennel.repl's own. The frame before it is the
    ;; function fennel.repl passes to it, which is not the user's either.
    (when (= info.func xpcall)
      (set (user user-lua) (values (- count 1) (- lua-count 1))))
    (set count (+ count 1))
    (when (= info.what :Lua)
      (set lua-count (+ lua-count 1)))
    (set level (+ level 1))
    (set info (debug.getinfo level :Sf)))
  (values user user-lua))

(fn trim-traceback [text count]
  "Split a traceback into its message and its first count frames."
  (case (text:match "^(.*)\nstack traceback:\n(.*)$")
    (msg trace) (let [frames []]
                  (each [frame (trace:gmatch "[^\n]+")
                         &until (= count (length frames))]
                    (table.insert frames frame))
                  (values msg frames))
    _ (values text [])))

(fn isocline-repl [ic options]
  (let [opts (collect [k v (pairs options)] k v)
        env (or opts.env _G)]
    (var n 1)
    (var submitted? false)
    (var command? false)
    (var fennel-completer nil)
    (var scope nil)
    (fn prompt [] (.. "In \\[" n "]"))
    (fn continuation []
      (.. (string.rep " " (- (length (.. "In [" n "]")) 3)) "..."))

    (fn read-chunk [{:stack-size depth}]
      ;; Fennel asks again once our previous chunk has been evaluated.
      (when (and submitted? (= depth 0))
        (set n (+ n 1)))
      (set submitted? false)
      ;; Normally one readline returns a whole form, since Enter only submits
      ;; complete input. We loop with continuation prompts when that fails:
      ;; stdin is not a terminal, or fennel's parser still wants more (depth).
      (local lines [])
      (var chunk nil)
      (var eof? false)
      (while (not (or chunk eof?))
        (case (ic.readline (if (or (< 0 depth) (next lines))
                               (continuation)
                               (prompt)))
          nil (set eof? true)
          ;; Ctrl-C (which clears the line) and Enter on an empty line both
          ;; read as "": at a continuation prompt that abandons the form.
          "" (when (next lines)
               (io.write (sgr "90" "(cancelled)") "\n")
               (forget-history-lines ic lines)
               (while (next lines) (table.remove lines)))
          line (do
                 (table.insert lines line)
                 (let [text (table.concat lines "\n")]
                   (when (or (< 0 depth) (not (lexer.incomplete? text)))
                     (set chunk (.. text "\n")))))))
      (when chunk
        (when (< 1 (length lines))
          (forget-history-lines ic lines)
          (ic.history_add (chunk:sub 1 -2)))
        (set submitted? true)
        (set command? (not= nil (chunk:find "^%s*,")))
        ;; Ctrl-C during evaluation raises "interrupted!" in the running code.
        (ic.catch_sigint))
      chunk)

    (fn on-values [xs]
      (fresh-line ic)
      ;; ,commands report through here too, with plain text rather than values.
      ;; Like IPython with None, a lone nil prints nothing.
      (if command? (print (table.concat xs "\t"))
          (and (next xs) (not (and (= 1 (length xs)) (= "nil" (. xs 1)))))
        (let [out (table.concat xs "\t")
              out (if (color?) (lexer.colorize out) out)]
          (io.write (sgr "31" (.. "Out[" n "]:"))
                    (if (out:find "\n") "\n" " ")
                    out "\n"))))

    (fn on-error [errtype err lua-source]
      (fresh-line ic)
      (when (and (= errtype "Lua Compile") lua-source)
        (io.stderr:write "Bad code generated - likely a compiler bug:\n"
                         lua-source "\n"))
      (if (= errtype :Runtime)
          (let [(count lua-count) (user-frames isocline-repl)
                (msg frames) (trim-traceback (fennel.traceback (tostring err) 3)
                                             count)]
            (io.stderr:write (sgr "91" "Runtime error:") " " msg "\n")
            ;; With only the entered form itself there is nothing to trace.
            (when (and (< 0 lua-count) (next frames))
              (io.stderr:write (sgr "90"
                                    (.. "stack traceback:\n"
                                        (table.concat frames "\n")))
                               "\n")))
          (io.stderr:write (sgr "91" (.. errtype " error:")) " " (tostring err)
                           "\n")))

    (setup-editor ic)
    (ic.set_completer (fn [input]
                        (complete.complete input fennel-completer env
                                           {: scope :list-dir ic.list_dir})))
    (ic.set_inspector (fn [input pos]
                        (case (complete.doc-at input pos env scope)
                          doc (.. "[ic-info]" (complete.escape doc) "[/]"))))
    ;; fennel.repl works on a copy of our options; this is where we get to see
    ;; its compiler scope, which holds the macros defined in the REPL.
    (let [init opts.init]
      (set opts.init (fn [repl-opts depth]
                       (set scope repl-opts.scope)
                       (when init (init repl-opts depth)))))
    (set opts.readChunk read-chunk)
    (set opts.onValues on-values)
    (set opts.onError on-error)
    (set opts.registerCompleter #(set fennel-completer $))
    (print (.. (fennel.runtime-version)
               (sgr "90" "  (,help for commands, Ctrl-O for docs, Ctrl-D to exit)")))
    ;; Let Ctrl-C reach code running in coroutines while the REPL is active.
    (let [{: resume : wrap} coroutine]
      (set (coroutine.resume coroutine.wrap) (ic.track_coroutines resume wrap))
      ;; Not a tail call: user-frames looks for this function on the stack.
      (let [result (fennel.repl opts)]
        (set (coroutine.resume coroutine.wrap) (values resume wrap))
        result))))

(fn start [?opts]
  "Start the REPL with fennel.repl options. Falls back to fennel's plain REPL
(which uses GNU readline when the `readline` rock is installed) if the
isocline module is missing. Unlike `main`, this loads no init file and
installs no module searcher unless the options say so."
  (let [opts (or ?opts {})]
    (case (pcall require :ifennel.isocline)
      (true ic) (isocline-repl ic opts)
      (false err) (do
                    (when (os.getenv :IFENNEL_DEBUG)
                      (io.stderr:write err "\n"))
                    (fennel.repl opts)))))

(fn main [args]
  "Entry point for bin/ifennel: handle command-line args like the fennel
launcher does (flags, .fnl module searcher, fennelrc), then start the REPL."
  (let [cli (require :ifennel.cli)]
    (case (cli.parse (or args []))
      (nil err) (do
                  (io.stderr:write "ifennel: " err "\n"
                                   "Try 'ifennel --help' for more information.\n")
                  (os.exit 2))
      {:help? true} (print cli.usage)
      {:version? true} (print (.. "ifennel " cli.version " ("
                                  (fennel.runtime-version) ")"))
      parsed (case (xpcall #(cli.apply parsed) fennel.traceback)
               (true options) (start options)
               (_ err) (do
                         (io.stderr:write (tostring err) "\n")
                         (os.exit 1))))))

{: start : main}
