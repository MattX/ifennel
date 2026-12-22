local fennel = require("fennel")
local context = require("ifennel.context")
local modules = require("ifennel.modules")
local module_loaders = {["import-macros"] = true, ["require-macros"] = true, include = false, require = false}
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
local function lookup_syntax(scope, name)
  local or_8_ = scope.specials[name]
  if not or_8_ then
    local found
    do
      local t = scope.macros
      for part in name:gmatch("[^.]+") do
        if (nil == t) then break end
        if ("table" == type(t)) then
          t = t[part]
        else
          t = nil
        end
      end
      found = t
    end
    if (found ~= scope.macros) then
      or_8_ = found
    else
      or_8_ = nil
    end
  end
  return or_8_
end
local function escape(s)
  return (s:gsub("[%[\\]", "\\%0"))
end
local function shorten(s, max)
  if (#s <= max) then
    return s
  else
    return (s:sub(1, (max - 3)):gsub("[\192-\255]?[\128-\191]*$", "") .. "...")
  end
end
local function describe(value)
  if (nil ~= value) then
    local arglist = fennel.metadata:get(value, "fnl/arglist")
    local docstring = fennel.metadata:get(value, "fnl/docstring")
    local parts = {}
    if arglist then
      local _13_
      do
        local tbl_26_ = {}
        local i_27_ = 0
        for _, arg in ipairs(arglist) do
          local val_28_ = tostring(arg)
          if (nil ~= val_28_) then
            i_27_ = (i_27_ + 1)
            tbl_26_[i_27_] = val_28_
          else
          end
        end
        _13_ = tbl_26_
      end
      table.insert(parts, ("(" .. table.concat(_13_, " ") .. ")"))
    else
    end
    do
      local case_16_ = (docstring and docstring:match("[^\r\n]+"))
      if (nil ~= case_16_) then
        local line = case_16_
        table.insert(parts, line)
      else
      end
    end
    if next(parts) then
      return escape(shorten(table.concat(parts, "  "), 60))
    else
      return type(value)
    end
  else
    return nil
  end
end
local function symbol_part_3f(k)
  return (("string" == type(k)) and (k ~= "") and (k == current_word(k)) and not k:find("[.:]"))
end
local function field_candidates(env, word)
  local case_20_, case_21_, case_22_ = word:match("^(.+)([.:])([^.:]*)$")
  if ((nil ~= case_20_) and (nil ~= case_21_) and (nil ~= case_22_)) then
    local base = case_20_
    local sep = case_21_
    local stem = case_22_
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
        if (symbol_part_3f(k) and not seen[k] and (stem == k:sub(1, #stem)) and ((sep == ".") or ("function" == type(v)))) then
          seen[k] = true
          table.insert(out, {(base .. sep .. k), v})
        else
        end
      end
      t = index_table(t)
    end
    return out
  else
    local _ = case_20_
    return {}
  end
end
local function module_candidates(_26_, word, list_dir)
  local inside = _26_.inside
  local string = _26_.string
  local call_head = _26_["call-head"]
  local previous = _26_.previous
  local loader
  if call_head then
    if (previous == "require") then
      loader = previous
    else
      loader = call_head
    end
  else
    loader = nil
  end
  local macros_3f = module_loaders[(loader or "")]
  local sigil, stem
  if (inside == "string") then
    sigil, stem = "", string
  elseif (":" == word:sub(1, 1)) then
    sigil, stem = ":", word:sub(2)
  else
    sigil, stem = nil
  end
  if ((nil ~= macros_3f) and stem and not stem:find("[%s\"]")) then
    local _30_
    do
      local tbl_26_ = {}
      local i_27_ = 0
      for _, name in ipairs(modules.find(stem, macros_3f, list_dir)) do
        local val_28_ = {(sigil .. name), display = escape(name)}
        if (nil ~= val_28_) then
          i_27_ = (i_27_ + 1)
          tbl_26_[i_27_] = val_28_
        else
        end
      end
      _30_ = tbl_26_
    end
    return _30_, (sigil .. stem)
  else
    return nil
  end
end
local function symbol_candidates(word, fennel_completer, env, scope, locals)
  local out
  do
    local tbl_26_ = {}
    local i_27_ = 0
    for name in pairs(locals) do
      local val_28_
      if (word == name:sub(1, #word)) then
        val_28_ = {name, nil, "local"}
      else
        val_28_ = nil
      end
      if (nil ~= val_28_) then
        i_27_ = (i_27_ + 1)
        tbl_26_[i_27_] = val_28_
      else
      end
    end
    out = tbl_26_
  end
  local function _35_()
    if fennel_completer then
      return fennel_completer(word)
    else
      return {}
    end
  end
  for _, name in ipairs(_35_()) do
    if not locals[name] then
      table.insert(out, {name, (lookup_syntax(scope, name) or resolve(env, name))})
    else
    end
  end
  return out
end
local function complete(input, fennel_completer, env, _3fopts)
  local _let_37_ = (_3fopts or {})
  local scope = _let_37_.scope
  local list_dir = _let_37_["list-dir"]
  local word = current_word(input)
  local ctx = context.analyze(input, word)
  local case_38_, case_39_ = module_candidates(ctx, word, list_dir)
  if ((nil ~= case_38_) and (nil ~= case_39_)) then
    local entries = case_38_
    local replaced = case_39_
    return entries, #replaced
  else
    local _ = case_38_
    local base = word:match("^([^.:]+)[.:]")
    local candidates
    if (ctx.inside or (word == "") or (":" == word:sub(1, 1))) then
      candidates = {}
    elseif (base and ctx.locals[base]) then
      candidates = {}
    elseif base then
      candidates = field_candidates(env, word)
    else
      candidates = symbol_candidates(word, fennel_completer, env, (scope or fennel.scope()), ctx.locals)
    end
    local function _41_(_241, _242)
      return (_241[1] < _242[1])
    end
    table.sort(candidates, _41_)
    local _42_
    do
      local tbl_26_ = {}
      local i_27_ = 0
      for _0, _43_ in ipairs(candidates) do
        local c = _43_[1]
        local value = _43_[2]
        local help = _43_[3]
        local val_28_
        local function _45_()
          local case_44_ = c:match("[.:]([^.:]+)$")
          if (nil ~= case_44_) then
            local last = case_44_
            return last
          else
            local _1 = case_44_
            return c
          end
        end
        val_28_ = {c, display = escape(_45_()), help = (help or describe(value))}
        if (nil ~= val_28_) then
          i_27_ = (i_27_ + 1)
          tbl_26_[i_27_] = val_28_
        else
        end
      end
      _42_ = tbl_26_
    end
    return _42_, #word
  end
end
local function doc_for(name, env, scope)
  local case_49_ = (lookup_syntax(scope, name) or resolve(env, name))
  if (case_49_ == nil) then
    return nil
  elseif (nil ~= case_49_) then
    local value = case_49_
    if (fennel.metadata:get(value, "fnl/arglist") or fennel.metadata:get(value, "fnl/docstring")) then
      return fennel.doc(value, name)
    else
      return (name .. ": " .. type(value) .. ", undocumented")
    end
  else
    return nil
  end
end
local function doc_at(input, pos, env, _3fscope)
  local scope = (_3fscope or fennel.scope())
  local before = input:sub(1, pos)
  local _let_52_ = context.analyze(before, current_word(before))
  local head = _let_52_.head
  local locals = _let_52_.locals
  local inside = _let_52_.inside
  local name
  if not inside then
    name = context["symbol-at"](input, pos)
  else
    name = nil
  end
  local function doc(name0)
    if not name0 then
      return nil
    elseif locals[name0:match("^[^.:]*")] then
      return (name0 .. ": local")
    else
      return doc_for(name0, env, scope)
    end
  end
  return (doc(name) or doc(head))
end
return {complete = complete, ["current-word"] = current_word, ["doc-at"] = doc_at, escape = escape}
