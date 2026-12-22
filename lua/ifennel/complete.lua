local fennel = require("fennel")
local function current_word(input)
  return input:match("[^%s%(%)%[%]{}\"';,`@~]*$")
end
local function lookup(t, k)
  if ("table" == type(t)) then
    return rawget(t, k)
  else
    return nil
  end
end
local function index_table(v)
  local mt = getmetatable(v)
  local idx = (("table" == type(mt)) and rawget(mt, "__index"))
  if ("table" == type(idx)) then
    return idx
  else
    return nil
  end
end
local function field(v, k)
  local t = v
  local found = nil
  for _ = 1, 10 do
    if ((nil ~= found) or (nil == t)) then break end
    found = lookup(t, k)
    t = index_table(t)
  end
  return found
end
local function resolve(env, path)
  local v = nil
  local first_3f = true
  for part in path:gmatch("[^.:]+") do
    if first_3f then
      local locals = rawget(env, "___replLocals___")
      local case_3_ = lookup(locals, part)
      if (case_3_ == nil) then
        local case_4_ = lookup(locals, fennel.mangle(part))
        if (case_4_ == nil) then
          v = lookup(env, part)
        elseif (nil ~= case_4_) then
          local found = case_4_
          v = found
        else
          v = nil
        end
      elseif (nil ~= case_3_) then
        local found = case_3_
        v = found
      else
        v = nil
      end
    else
      v = field(v, part)
    end
    first_3f = false
  end
  return v
end
local function describe(value)
  local case_8_ = type(value)
  if (case_8_ == "function") then
    local case_9_ = fennel.metadata:get(value, "fnl/arglist")
    if (nil ~= case_9_) then
      local arglist = case_9_
      return ("(" .. table.concat(arglist, " ") .. ")")
    else
      local _ = case_9_
      return "function"
    end
  elseif (case_8_ == "nil") then
    return nil
  elseif (nil ~= case_8_) then
    local t = case_8_
    return t
  else
    return nil
  end
end
local function field_candidates(env, word)
  local case_12_, case_13_, case_14_ = word:match("^(.+)([.:])([^.:]*)$")
  if ((nil ~= case_12_) and (nil ~= case_13_) and (nil ~= case_14_)) then
    local base = case_12_
    local sep = case_13_
    local stem = case_14_
    local out = {}
    local seen = {}
    local t = resolve(env, base)
    if ("table" ~= type(t)) then
      t = index_table(t)
    else
    end
    for _ = 1, 10 do
      if (nil == t) then break end
      for k, v in pairs(t) do
        if (("string" == type(k)) and not seen[k] and (stem == k:sub(1, #stem)) and ((sep == ".") or ("function" == type(v)))) then
          seen[k] = true
          table.insert(out, {(base .. sep .. k), v})
        else
        end
      end
      t = index_table(t)
    end
    return out
  else
    local _ = case_12_
    return {}
  end
end
local function complete(input, fennel_completer, env)
  local word = current_word(input)
  local candidates
  if ((word == "") or (":" == word:sub(1, 1))) then
    candidates = {}
  elseif word:find("[.:]") then
    candidates = field_candidates(env, word)
  elseif fennel_completer then
    local tbl_26_ = {}
    local i_27_ = 0
    for _, c in ipairs(fennel_completer(word)) do
      local val_28_ = {c, resolve(env, c)}
      if (nil ~= val_28_) then
        i_27_ = (i_27_ + 1)
        tbl_26_[i_27_] = val_28_
      else
      end
    end
    candidates = tbl_26_
  else
    candidates = {}
  end
  local function _20_(_241, _242)
    return (_241[1] < _242[1])
  end
  table.sort(candidates, _20_)
  local _21_
  do
    local tbl_26_ = {}
    local i_27_ = 0
    for _, _22_ in ipairs(candidates) do
      local c = _22_[1]
      local value = _22_[2]
      local val_28_
      local _24_
      do
        local case_23_ = c:match("[.:]([^.:]+)$")
        if (nil ~= case_23_) then
          local last = case_23_
          _24_ = last
        else
          local _0 = case_23_
          _24_ = c
        end
      end
      val_28_ = {c, display = _24_, help = describe(value)}
      if (nil ~= val_28_) then
        i_27_ = (i_27_ + 1)
        tbl_26_[i_27_] = val_28_
      else
      end
    end
    _21_ = tbl_26_
  end
  return _21_, #word
end
return {complete = complete, ["current-word"] = current_word}
