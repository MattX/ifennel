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
  local function prompt()
    return ("In \\[" .. n .. "]")
  end
  local function continuation()
    return (string.rep(" ", (#("In [" .. n .. "]") - 3)) .. "...")
  end
  local function read_chunk(_7_)
    local depth = _7_["stack-size"]
    if (submitted_3f and (depth == 0)) then
      n = (n + 1)
    else
    end
    submitted_3f = false
    local lines = {}
    local chunk = nil
    local eof_3f = false
    while not (chunk or eof_3f) do
      local case_9_
      local function _10_()
        if ((0 < depth) or next(lines)) then
          return continuation()
        else
          return prompt()
        end
      end
      case_9_ = ic.readline(_10_())
      if (case_9_ == nil) then
        eof_3f = true
      elseif (case_9_ == "") then
        if next(lines) then
          io.write(sgr("90", "(cancelled)"), "\n")
          forget_history_lines(ic, lines)
          while next(lines) do
            table.remove(lines)
          end
        else
        end
      elseif (nil ~= case_9_) then
        local line = case_9_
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
      local _17_
      if out0:find("\n") then
        _17_ = "\n"
      else
        _17_ = " "
      end
      return io.write(sgr("31", ("Out[" .. n .. "]:")), _17_, out0, "\n")
    else
      return nil
    end
  end
  local function on_error(errtype, err, lua_source)
    if ((errtype == "Lua Compile") and lua_source) then
      io.stderr:write("Bad code generated - likely a compiler bug:\n", lua_source, "\n")
    else
    end
    return io.stderr:write(sgr("91", (errtype .. " error:")), " ", tostring(err), "\n")
  end
  setup_editor(ic)
  local function _21_(input)
    return complete.complete(input, fennel_completer, env)
  end
  ic.set_completer(_21_)
  opts.readChunk = read_chunk
  opts.onValues = on_values
  opts.onError = on_error
  local function _22_(_241)
    fennel_completer = _241
    return nil
  end
  opts.registerCompleter = _22_
  print((fennel["runtime-version"]() .. sgr("90", "  (,help for commands, Ctrl-D to exit)")))
  return fennel.repl(opts)
end
local function start(_3fopts)
  local opts = (_3fopts or {})
  local case_23_, case_24_ = pcall(require, "ifennel.isocline")
  if ((case_23_ == true) and (nil ~= case_24_)) then
    local ic = case_24_
    return isocline_repl(ic, opts)
  elseif ((case_23_ == false) and (nil ~= case_24_)) then
    local err = case_24_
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
  local case_27_, case_28_ = cli.parse((args or {}))
  if ((case_27_ == nil) and (nil ~= case_28_)) then
    local err = case_28_
    io.stderr:write("ifennel: ", err, "\n", "Try 'ifennel --help' for more information.\n")
    return os.exit(2)
  elseif ((_G.type(case_27_) == "table") and (case_27_["help?"] == true)) then
    return print(cli.usage)
  elseif ((_G.type(case_27_) == "table") and (case_27_["version?"] == true)) then
    return print(("ifennel " .. cli.version .. " (" .. fennel["runtime-version"]() .. ")"))
  elseif (nil ~= case_27_) then
    local parsed = case_27_
    local case_29_, case_30_
    local function _31_()
      return cli.apply(parsed)
    end
    case_29_, case_30_ = xpcall(_31_, fennel.traceback)
    if ((case_29_ == true) and (nil ~= case_30_)) then
      local options = case_30_
      return start(options)
    elseif (true and (nil ~= case_30_)) then
      local _ = case_29_
      local err = case_30_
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
