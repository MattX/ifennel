local fennel = require("fennel")
local version = "0.1.0"
local usage = "Usage: ifennel [OPTION]...\n\nStart an interactive Fennel REPL. These options work as they do for the fennel\ncommand; its other options, such as those for compiling, are not supported:\n\n  -l, --load FILE          : Load FILE before starting the REPL\n  --add-package-path PATH  : Add PATH to package.path for finding Lua modules\n  --add-package-cpath PATH : Add PATH to package.cpath for finding Lua modules\n  --add-fennel-path PATH   : Add PATH to fennel.path for finding Fennel modules\n  --add-macro-path PATH    : Add PATH to fennel.macro-path for macro modules\n  --globals G1[,G2...]     : Allow these globals in addition to standard ones\n  --globals-only G1[,G2]   : Same as above, but exclude standard ones\n  --plugin FILE            : Activate the compiler plugin in FILE\n  --keywords K1[,K2...]    : Treat these symbols as reserved Lua keywords\n  --correlate              : Make Lua output line numbers try to match Fennel's\n  --assert-as-repl         : Replace assert calls with assert-repl\n  --lambda-as-fn           : Replace lambda function definitions with fn\n  --to-be-closed           : Use to-be-closed vars in with-open (Lua 5.4+ only)\n  --use-bit-lib            : Use LuaJIT's bit library instead of operators\n  --metadata               : Enable function metadata (the REPL's default)\n  --no-metadata            : Disable function metadata\n  --no-compiler-sandbox    : Don't limit compiler environment to minimal sandbox\n  --raw-errors             : Disable friendly compile error reporting\n  --no-searcher            : Skip installing package.searchers entry\n  --no-fennelrc            : Skip loading the init file\n  --repl                   : Accepted for compatibility; has no effect\n\n  -h, --help               : Display this text\n  -v, --version            : Show version\n\nLike fennel, ifennel loads $XDG_CONFIG_HOME/fennel/fennelrc, or else\n~/.fennelrc, before the first prompt."
local switches = {["--correlate"] = {"correlate", true}, ["--assert-as-repl"] = {"assertAsRepl", true}, ["--lambda-as-fn"] = {"lambdaAsFn", true}, ["--to-be-closed"] = {"toBeClosed", true}, ["--use-bit-lib"] = {"useBitLib", true}, ["--metadata"] = {"useMetadata", true}, ["--no-metadata"] = {"useMetadata", false}, ["--no-compiler-sandbox"] = {"compiler-env", _G}, ["--raw-errors"] = {"unfriendly", true}}
local actions = {["--add-package-path"] = "package-path", ["--add-package-cpath"] = "package-cpath", ["--add-fennel-path"] = "fennel-path", ["--add-macro-path"] = "macro-path", ["--globals"] = "globals", ["--globals-only"] = "globals-only", ["--keywords"] = "keywords", ["-l"] = "load", ["--load"] = "load", ["--plugin"] = "plugin"}
local function split(names)
  local tbl_26_ = {}
  local i_27_ = 0
  for name in names:gmatch("[^,]+") do
    local val_28_ = name
    if (nil ~= val_28_) then
      i_27_ = (i_27_ + 1)
      tbl_26_[i_27_] = val_28_
    else
    end
  end
  return tbl_26_
end
local function allowed_globals(names, _3fstandard)
  if (names == "*") then
    return false
  else
    local out = split(names)
    for k in pairs((_3fstandard or {})) do
      table.insert(out, k)
    end
    return out
  end
end
local function parse(args)
  local result = {actions = {}}
  local i = 1
  local err = nil
  while ((i <= #args) and not err) do
    local flag = args[i]
    local value = args[(i + 1)]
    if actions[flag] then
      if (nil == value) then
        err = (flag .. " needs an argument")
      else
        i = (i + 1)
        table.insert(result.actions, {actions[flag], value})
      end
    elseif switches[flag] then
      table.insert(result.actions, {"option", switches[flag]})
    elseif ((flag == "-h") or (flag == "--help")) then
      result["help?"] = true
    elseif ((flag == "-v") or (flag == "--version")) then
      result["version?"] = true
    elseif (flag == "--no-searcher") then
      result["no-searcher?"] = true
    elseif (flag == "--no-fennelrc") then
      result["no-fennelrc?"] = true
    elseif (flag == "--repl") then
    elseif ("-" == flag:sub(1, 1)) then
      err = ("unknown option: " .. flag)
    else
      err = ("unexpected argument: " .. flag)
    end
    i = (i + 1)
  end
  if err then
    return nil, err
  else
    return result
  end
end
local function find_initfile(_3fgetenv)
  local getenv = (_3fgetenv or os.getenv)
  local home = (getenv("HOME") or "/")
  local config = (getenv("XDG_CONFIG_HOME") or (home .. "/.config"))
  local found = nil
  for _, path in ipairs({(config .. "/fennel/fennelrc"), (home .. "/.fennelrc")}) do
    if found then break end
    local case_6_ = io.open(path, "rb")
    if (nil ~= case_6_) then
      local f = case_6_
      f:close()
      found = path
    else
      found = nil
    end
  end
  return found
end
local function load_initfile(options)
  local case_8_ = find_initfile()
  if (nil ~= case_8_) then
    local path = case_8_
    local case_9_, case_10_
    local function _11_()
      return fennel.dofile(path, options, options, fennel)
    end
    case_9_, case_10_ = xpcall(_11_, fennel.traceback)
    if ((case_9_ == false) and (nil ~= case_10_)) then
      local err = case_10_
      return io.stderr:write("Error loading ", path, ":\n", tostring(err), "\n")
    else
      return nil
    end
  else
    return nil
  end
end
local function load_plugin(filename)
  local opts = {["compiler-env"] = _G, env = "_COMPILER", useMetadata = true}
  if (".lua" == filename:sub(-4)) then
    local specials = require("fennel.specials")
    local f = assert(io.open(filename, "rb"))
    local code = f:read("*a")
    f:close()
    return fennel["load-code"](code, specials["make-compiler-env"](nil, fennel.scope(), nil, opts), filename)()
  else
    return fennel.dofile(filename, opts)
  end
end
local function apply_action(options, _15_)
  local kind = _15_[1]
  local value = _15_[2]
  if (kind == "option") then
    local k = value[1]
    local v = value[2]
    options[k] = v
    return nil
  elseif (kind == "keywords") then
    for _, k in ipairs(split(value)) do
      options.keywords[k] = true
    end
    return nil
  elseif (kind == "globals") then
    options.allowedGlobals = allowed_globals(value, _G)
    return nil
  elseif (kind == "globals-only") then
    options.allowedGlobals = allowed_globals(value)
    return nil
  elseif (kind == "package-path") then
    package.path = (value .. ";" .. package.path)
    return nil
  elseif (kind == "package-cpath") then
    package.cpath = (value .. ";" .. package.cpath)
    return nil
  elseif (kind == "fennel-path") then
    fennel.path = (value .. ";" .. fennel.path)
    return nil
  elseif (kind == "macro-path") then
    fennel["macro-path"] = (value .. ";" .. fennel["macro-path"])
    return nil
  elseif (kind == "plugin") then
    return table.insert(options.plugins, 1, load_plugin(value))
  elseif (kind == "load") then
    local function _16_()
      local tbl_21_ = {}
      for k, v in pairs(options) do
        local k_22_, v_23_ = k, v
        if ((k_22_ ~= nil) and (v_23_ ~= nil)) then
          tbl_21_[k_22_] = v_23_
        else
        end
      end
      return tbl_21_
    end
    return fennel.dofile(value, _16_())
  else
    return nil
  end
end
local function apply(_19_)
  local actions0 = _19_.actions
  local no_searcher_3f = _19_["no-searcher?"]
  local no_fennelrc_3f = _19_["no-fennelrc?"]
  local options = {keywords = {}, plugins = {}}
  local searcher_opts = {}
  local function update_searcher()
    for k, v in pairs(options) do
      searcher_opts[k] = v
    end
    searcher_opts.useMetadata = (false ~= options.useMetadata)
    return nil
  end
  update_searcher()
  if not no_searcher_3f then
    table.insert((package.searchers or package.loaders), fennel["make-searcher"](searcher_opts))
  else
  end
  for _, action in ipairs(actions0) do
    apply_action(options, action)
    update_searcher()
  end
  if not no_fennelrc_3f then
    local function _21_()
      return load_initfile(options)
    end
    options.fennelrc = _21_
  else
  end
  return options
end
return {version = version, usage = usage, parse = parse, apply = apply, ["find-initfile"] = find_initfile}
