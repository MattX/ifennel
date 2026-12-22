local fennel = require("fennel")
local symbol_stop = "[%s%(%)%[%]{}\"';,`@~]"
local delim_depth = {["("] = 1, ["["] = 1, ["{"] = 1, [")"] = -1, ["]"] = -1, ["}"] = -1}
local prefixes = {["'"] = true, ["`"] = true, [","] = true}
local theme = {comment = {ic = "ansi-gray", ansi = "90"}, string = {ic = "ansi-green", ansi = "32"}, keyword = {ic = "ansi-purple", ansi = "35"}, number = {ic = "ansi-teal", ansi = "36"}, constant = {ic = "ansi-teal", ansi = "36"}, special = {ic = "b ansi-blue", ansi = "1;94"}, global = {ic = "ansi-olive", ansi = "33"}, quote = {ic = "ansi-purple", ansi = "35"}}
local specials
do
  local tbl_21_ = {}
  for name, info in pairs(fennel.syntax()) do
    local k_22_, v_23_
    if (info["special?"] or info["macro?"]) then
      k_22_, v_23_ = name, true
    else
      k_22_, v_23_ = nil
    end
    if ((k_22_ ~= nil) and (v_23_ ~= nil)) then
      tbl_21_[k_22_] = v_23_
    else
    end
  end
  specials = tbl_21_
end
local function classify(tok)
  if ((":" == tok:sub(1, 1)) and (1 < #tok)) then
    return "keyword"
  elseif ((tok == "true") or (tok == "false") or (tok == "nil")) then
    return "constant"
  elseif (tok:find("^[-+.%d]") and tonumber((tok:gsub("_", "")))) then
    return "number"
  elseif specials[tok] then
    return "special"
  else
    local _3_
    do
      local head = tok:match("^([^.:]+)")
      _3_ = (head and (nil ~= rawget(_G, head)))
    end
    if _3_ then
      return "global"
    else
      return "symbol"
    end
  end
end
local function scan_string(s, i, n)
  local j = (i + 1)
  local close = nil
  while ((j <= n) and not close) do
    local case_5_ = s:sub(j, j)
    if (case_5_ == "\\") then
      j = (j + 2)
    elseif (case_5_ == "\"") then
      close = j
    else
      local _ = case_5_
      j = (j + 1)
    end
  end
  return close
end
local function tokenize(s)
  local tokens = {}
  local n = #s
  local i = 1
  local depth = 0
  local open_string_3f = false
  local function emit(kind, start, stop)
    return table.insert(tokens, {kind = kind, start = start, stop = stop})
  end
  while (i <= n) do
    local c = s:sub(i, i)
    if c:find("%s") then
      i = (i + 1)
    elseif (c == ";") then
      local eol = (s:find("\n", i, true) or (n + 1))
      emit("comment", i, (eol - 1))
      i = eol
    elseif (c == "\"") then
      local case_7_ = scan_string(s, i, n)
      if (nil ~= case_7_) then
        local close = case_7_
        emit("string", i, close)
        i = (close + 1)
      elseif (case_7_ == nil) then
        table.insert(tokens, {kind = "string", start = i, stop = n, ["open?"] = true})
        open_string_3f = true
        i = (n + 1)
      else
      end
    elseif delim_depth[c] then
      depth = (depth + delim_depth[c])
      emit("delim", i, i)
      i = (i + 1)
    elseif prefixes[c] then
      emit("quote", i, i)
      i = (i + 1)
    else
      local stop = ((s:find(symbol_stop, (i + 1)) or (n + 1)) - 1)
      emit(classify(s:sub(i, stop)), i, stop)
      i = (stop + 1)
    end
  end
  return tokens, (open_string_3f or (0 < depth))
end
local function incomplete_3f(s)
  return select(2, tokenize(s))
end
local function highlight(s)
  local out = {}
  for _, tok in ipairs(tokenize(s)) do
    if theme[tok.kind] then
      table.insert(out, tok.start)
      table.insert(out, (1 + (tok.stop - tok.start)))
      table.insert(out, ("fnl-" .. tok.kind))
    else
    end
  end
  return out
end
local function colorize(s)
  local out = {}
  local pos = 1
  for _, tok in ipairs(tokenize(s)) do
    local case_11_ = theme[tok.kind]
    if (nil ~= case_11_) then
      local style = case_11_
      table.insert(out, s:sub(pos, (tok.start - 1)))
      table.insert(out, ("\27[" .. style.ansi .. "m" .. s:sub(tok.start, tok.stop) .. "\27[0m"))
      pos = (tok.stop + 1)
    else
    end
  end
  table.insert(out, s:sub(pos))
  return table.concat(out)
end
return {theme = theme, tokenize = tokenize, ["incomplete?"] = incomplete_3f, highlight = highlight, colorize = colorize}
