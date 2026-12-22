local fennel = require("fennel")
local lexer = require("ifennel.lexer")
local complete = require("ifennel.complete")
local function history_file()
  local case_1_ = os.getenv("HOME")
  if (nil ~= case_1_) then
    local home = case_1_
    return (home .. "/.ifennel_history")
  else
    return nil
  end
end
local function color_3f()
  return (not os.getenv("NO_COLOR") and (os.getenv("TERM") ~= "dumb"))
end
local function sgr(code, s)
  if color_3f() then
    return ("\27[" .. code .. "m" .. s .. "\27[0m")
  else
    return s
  end
end
local function setup_editor(ic)
  for kind, style in pairs(lexer.theme) do
    ic.style_def(("fnl-" .. kind), style.ic)
  end
  ic.style_def("ic-prompt", "ansi-green")
  ic.set_prompt_marker(": ", "...: ")
  ic.set_history(history_file(), 1000)
  local function _4_(_241)
    return not lexer["incomplete?"](_241)
  end
  ic.set_is_complete(_4_)
  ic.set_multiline_eol(nil)
  ic.enable("brace_insertion", false)
  ic.enable("brace_matching", true)
  ic.enable("beep", false)
  ic.set_hint_delay(250)
  return ic.set_highlighter(lexer.highlight)
end
local function forget_history_lines(ic, lines)
  for _, line in ipairs(lines) do
    if (1 < #line) then
      ic.history_remove_last()
    else
    end
  end
  return nil
end
local function fresh_line(ic)
  io.stdout:flush()
  if (os.getenv("TERM") ~= "dumb") then
    local case_6_ = ic.columns()
    if (nil ~= case_6_) then
      local width = case_6_
      io.stdout:write(string.rep(" ", width), "\r\27[K")
      return io.stdout:flush()
    else
      return nil
    end
  else
    return nil
  end
end
local function user_frames(repl_fn)
  local count = 0
  local lua_count = 0
  local user, user_lua = 0, 0
  local level = 3
  local info = debug.getinfo(level, "Sf")
  while (info and (info.func ~= repl_fn)) do
    if (info.func == xpcall) then
      user, user_lua = (count - 1), (lua_count - 1)
    else
    end
    count = (count + 1)
    if (info.what == "Lua") then
      lua_count = (lua_count + 1)
    else
    end
    level = (level + 1)
    info = debug.getinfo(level, "Sf")
  end
  return user, user_lua
end
local function trim_traceback(text, count)
  local case_11_, case_12_ = text:match("^(.*)\nstack traceback:\n(.*)$")
  if ((nil ~= case_11_) and (nil ~= case_12_)) then
    local msg = case_11_
    local trace = case_12_
    local frames = {}
    for frame in trace:gmatch("[^\n]+") do
      if (count == #frames) then break end
      table.insert(frames, frame)
    end
    return msg, frames
  else
    local _ = case_11_
    return text, {}
  end
end
local function isocline_repl(ic, options)
  local opts
  do
    local tbl_21_ = {}
    for k, v in pairs(options) do
      local k_22_, v_23_ = k, v
      if ((k_22_ ~= nil) and (v_23_ ~= nil)) then
        tbl_21_[k_22_] = v_23_
      else
      end
    end
    opts = tbl_21_
  end
  local env = (opts.env or _G)
  local n = 1
  local submitted_3f = false
  local command_3f = false
  local fennel_completer = nil
  local scope = nil
  local function prompt()
    return ("In \\[" .. n .. "]")
  end
  local function continuation()
    return (string.rep(" ", (#("In [" .. n .. "]") - 3)) .. "...")
  end
  local function read_chunk(_15_)
    local depth = _15_["stack-size"]
    if (submitted_3f and (depth == 0)) then
      n = (n + 1)
    else
    end
    submitted_3f = false
    local lines = {}
    local chunk = nil
    local eof_3f = false
    while not (chunk or eof_3f) do
      local case_17_
      local function _18_()
        if ((0 < depth) or next(lines)) then
          return continuation()
        else
          return prompt()
        end
      end
      case_17_ = ic.readline(_18_())
      if (case_17_ == nil) then
        eof_3f = true
      elseif (case_17_ == "") then
        if next(lines) then
          io.write(sgr("90", "(cancelled)"), "\n")
          forget_history_lines(ic, lines)
          while next(lines) do
            table.remove(lines)
          end
        else
        end
      elseif (nil ~= case_17_) then
        local line = case_17_
        table.insert(lines, line)
        local text = table.concat(lines, "\n")
        if ((0 < depth) or not lexer["incomplete?"](text)) then
          chunk = (text .. "\n")
        else
        end
      else
      end
    end
    if chunk then
      if (1 < #lines) then
        forget_history_lines(ic, lines)
        ic.history_add(chunk:sub(1, -2))
      else
      end
      submitted_3f = true
      command_3f = (nil ~= chunk:find("^%s*,"))
      ic.catch_sigint()
    else
    end
    return chunk
  end
  local function on_values(xs)
    fresh_line(ic)
    if command_3f then
      return print(table.concat(xs, "\t"))
    elseif (next(xs) and not ((1 == #xs) and ("nil" == xs[1]))) then
      local out = table.concat(xs, "\t")
      local out0
      if color_3f() then
        out0 = lexer.colorize(out)
      else
        out0 = out
      end
      local _25_
      if out0:find("\n") then
        _25_ = "\n"
      else
        _25_ = " "
      end
      return io.write(sgr("31", ("Out[" .. n .. "]:")), _25_, out0, "\n")
    else
      return nil
    end
  end
  local function on_error(errtype, err, lua_source)
    fresh_line(ic)
    if ((errtype == "Lua Compile") and lua_source) then
      io.stderr:write("Bad code generated - likely a compiler bug:\n", lua_source, "\n")
    else
    end
    if (errtype == "Runtime") then
      local count, lua_count = user_frames(isocline_repl)
      local msg, frames = trim_traceback(fennel.traceback(tostring(err), 3), count)
      io.stderr:write(sgr("91", "Runtime error:"), " ", msg, "\n")
      if ((0 < lua_count) and next(frames)) then
        return io.stderr:write(sgr("90", ("stack traceback:\n" .. table.concat(frames, "\n"))), "\n")
      else
        return nil
      end
    else
      return io.stderr:write(sgr("91", (errtype .. " error:")), " ", tostring(err), "\n")
    end
  end
  setup_editor(ic)
  local function _31_(input)
    return complete.complete(input, fennel_completer, env, {scope = scope, ["list-dir"] = ic.list_dir})
  end
  ic.set_completer(_31_)
  local function _32_(input, pos)
    local case_33_ = complete["doc-at"](input, pos, env, scope)
    if (nil ~= case_33_) then
      local doc = case_33_
      return ("[ic-info]" .. complete.escape(doc) .. "[/]")
    else
      return nil
    end
  end
  ic.set_inspector(_32_)
  do
    local init = opts.init
    local function _35_(repl_opts, depth)
      scope = repl_opts.scope
      if init then
        return init(repl_opts, depth)
      else
        return nil
      end
    end
    opts.init = _35_
  end
  opts.readChunk = read_chunk
  opts.onValues = on_values
  opts.onError = on_error
  local function _37_(_241)
    fennel_completer = _241
    return nil
  end
  opts.registerCompleter = _37_
  print((fennel["runtime-version"]() .. sgr("90", "  (,help for commands, Ctrl-O for docs, Ctrl-D to exit)")))
  local resume = coroutine.resume
  local wrap = coroutine.wrap
  coroutine.resume, coroutine.wrap = ic.track_coroutines(resume, wrap)
  local result = fennel.repl(opts)
  coroutine.resume, coroutine.wrap = resume, wrap
  return result
end
local function start(_3fopts)
  local opts = (_3fopts or {})
  local case_38_, case_39_ = pcall(require, "ifennel.isocline")
  if ((case_38_ == true) and (nil ~= case_39_)) then
    local ic = case_39_
    return isocline_repl(ic, opts)
  elseif ((case_38_ == false) and (nil ~= case_39_)) then
    local err = case_39_
    if os.getenv("IFENNEL_DEBUG") then
      io.stderr:write(err, "\n")
    else
    end
    return fennel.repl(opts)
  else
    return nil
  end
end
local function main(args)
  local cli = require("ifennel.cli")
  local case_42_, case_43_ = cli.parse((args or {}))
  if ((case_42_ == nil) and (nil ~= case_43_)) then
    local err = case_43_
    io.stderr:write("ifennel: ", err, "\n", "Try 'ifennel --help' for more information.\n")
    return os.exit(2)
  elseif ((_G.type(case_42_) == "table") and (case_42_["help?"] == true)) then
    return print(cli.usage)
  elseif ((_G.type(case_42_) == "table") and (case_42_["version?"] == true)) then
    return print(("ifennel " .. cli.version .. " (" .. fennel["runtime-version"]() .. ")"))
  elseif (nil ~= case_42_) then
    local parsed = case_42_
    local case_44_, case_45_
    local function _46_()
      return cli.apply(parsed)
    end
    case_44_, case_45_ = xpcall(_46_, fennel.traceback)
    if ((case_44_ == true) and (nil ~= case_45_)) then
      local options = case_45_
      return start(options)
    elseif (true and (nil ~= case_45_)) then
      local _ = case_44_
      local err = case_45_
      io.stderr:write(tostring(err), "\n")
      return os.exit(1)
    else
      return nil
    end
  else
    return nil
  end
end
return {start = start, main = main}
