local lexer = require("ifennel.lexer")
local function names(...)
  local xs = {...}
  local tbl_21_ = {}
  for _, x in ipairs(xs) do
    local k_22_, v_23_ = x, true
    if ((k_22_ ~= nil) and (v_23_ ~= nil)) then
      tbl_21_[k_22_] = v_23_
    else
    end
  end
  return tbl_21_
end
local vector_binders = {let = "pairs", ["with-open"] = "pairs", ["for"] = "first", fcollect = "first", each = "iterator", collect = "iterator", icollect = "iterator", accumulate = "accumulator", faccumulate = "faccumulator"}
local functions = names("fn", "lambda", "\206\187", "macro")
local definitions = names("local", "var", "global")
local matchers = {case = 3, match = 3, ["case-try"] = 3, ["match-try"] = 3, catch = 2}
local chained_matchers = names("case-try", "match-try")
local not_names = names("_", ":", "&", "&as", "...", ".", "=", "where", "or", "&until", "&into")
local name_kinds = names("symbol", "global", "special")
local function parse(input, tokens)
  local stack = {{open = "", children = {}}}
  for i, tok in ipairs(tokens) do
    local text = input:sub(tok.start, tok.stop)
    local top = stack[#stack]
    local after = tokens[(i + 1)]
    if (tok.kind == "delim") then
      if text:find("[%(%[{]") then
        local node = {open = text, children = {}}
        table.insert(top.children, node)
        table.insert(stack, node)
      elseif (1 < #stack) then
        table.remove(stack)["closed?"] = true
      else
      end
    elseif ((tok.kind == "comment") or (tok.kind == "quote") or ((text == "#") and after and (after.start == (tok.stop + 1)))) then
    else
      table.insert(top.children, {text = text, kind = tok.kind})
    end
  end
  return stack
end
local function head(node)
  if (node.open == "(") then
    local case_4_ = node.children[1]
    if ((_G.type(case_4_) == "table") and (nil ~= case_4_.text)) then
      local text = case_4_.text
      return text
    else
      return nil
    end
  else
    return nil
  end
end
local function add_names(out, node)
  if not node then
    return nil
  elseif ("where" == head(node)) then
    return add_names(out, node.children[2])
  elseif ("=" == head(node)) then
    return nil
  elseif node.children then
    for _, child in ipairs(node.children) do
      add_names(out, child)
    end
    return nil
  elseif (name_kinds[node.kind] and not not_names[node.text] and not node.text:find("[.:]")) then
    out[node.text] = true
    return nil
  else
    return nil
  end
end
local function add_iterator_names(out, children, start)
  local i = start
  while true do
    local _8_
    do
      local child = children[i]
      _8_ = (child and (child.open ~= "("))
    end
    if not _8_ then break end
    add_names(out, children[i])
    i = (i + 1)
  end
  return nil
end
local function add_vector_names(out, layout, _9_)
  local children = _9_.children
  local closed_3f = _9_["closed?"]
  if (layout == "pairs") then
    for i = 1, #children, 2 do
      local value = children[(i + 1)]
      if (closed_3f or (value and (value.text or value["closed?"]))) then
        add_names(out, children[i])
      else
      end
    end
    return nil
  else
    local or_11_ = closed_3f
    if not or_11_ then
      local found = false
      for _, _12_ in ipairs(children) do
        local text = _12_.text
        if found then break end
        found = (text == "&until")
      end
      or_11_ = found
    end
    if or_11_ then
      if (layout == "first") then
        return add_names(out, children[1])
      elseif (layout == "iterator") then
        return add_iterator_names(out, children, 1)
      elseif (layout == "accumulator") then
        add_names(out, children[1])
        return add_iterator_names(out, children, 3)
      elseif (layout == "faccumulator") then
        add_names(out, children[1])
        return add_names(out, children[3])
      else
        return nil
      end
    else
      return nil
    end
  end
end
local function add_scope_names(out, node)
  do
    local children = node.children
    local name = head(node)
    local second = children[2]
    if vector_binders[name] then
      if (second and (second.open == "[")) then
        add_vector_names(out, vector_binders[name], second)
      else
      end
    elseif functions[name] then
      if (second and second.text) then
        add_names(out, second)
      else
      end
      local args
      if (second and second.text) then
        args = children[3]
      else
        args = second
      end
      if (args and (args.open == "[")) then
        add_names(out, args)
      else
      end
    elseif (name == "where") then
      if (second and (second.text or second["closed?"])) then
        add_names(out, second)
      else
      end
    elseif matchers[name] then
      local first = matchers[name]
      local n = #children
      local last = children[n]
      local open_3f = (last and last.children and not last["closed?"])
      local pattern
      if open_3f then
        pattern = (n - 1)
      else
        pattern = n
      end
      if ((first <= pattern) and (0 == ((pattern - first) % 2))) then
        local _21_
        if chained_matchers[name] then
          _21_ = first
        else
          _21_ = pattern
        end
        for i = _21_, pattern, 2 do
          add_names(out, children[i])
        end
      else
      end
    else
    end
  end
  for _, child in ipairs(node.children) do
    if child["closed?"] then
      local name = head(child)
      local target = child.children[2]
      if (definitions[name] or (functions[name] and target and target.text)) then
        add_names(out, target)
      else
      end
    else
    end
  end
  return nil
end
local function analyze(input, word)
  local tokens = lexer.tokenize(input)
  local last = tokens[#tokens]
  local inside
  if (last and (last.stop == #input)) then
    if (last.kind == "comment") then
      inside = "comment"
    elseif last["open?"] then
      inside = "string"
    else
      inside = nil
    end
  else
    inside = nil
  end
  local string
  if (inside == "string") then
    string = input:sub((last.start + 1))
  else
    string = nil
  end
  if (inside or (last and (word ~= "") and (last.stop == #input))) then
    table.remove(tokens)
  else
  end
  local stack = parse(input, tokens)
  local locals = {}
  local call = nil
  for _, node in ipairs(stack) do
    add_scope_names(locals, node)
    if (node.open == "(") then
      call = node
    else
    end
  end
  local top = stack[#stack]
  local children = top.children
  local previous = children[#children]
  local _32_
  if call then
    _32_ = head(call)
  else
    _32_ = nil
  end
  local _34_
  if (top.open == "(") then
    _34_ = head(top)
  else
    _34_ = nil
  end
  local _36_
  if previous then
    _36_ = previous.text
  else
    _36_ = nil
  end
  return {inside = inside, string = string, head = _32_, ["call-head"] = _34_, previous = _36_, locals = locals}
end
local function symbol_at(input, pos)
  local found = nil
  for _, tok in ipairs(lexer.tokenize(input)) do
    if found then break end
    if (name_kinds[tok.kind] and (tok.start <= (pos + 1)) and (pos <= tok.stop)) then
      found = input:sub(tok.start, tok.stop)
    else
      found = nil
    end
  end
  return found
end
return {analyze = analyze, ["symbol-at"] = symbol_at}
