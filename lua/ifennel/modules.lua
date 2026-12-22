local fennel = require("fennel")
local function search_paths(macros_3f)
  if macros_3f then
    return {(fennel["macro-path"] or "")}
  else
    return {(fennel.path or ""), (package.path or ""), (package.cpath or "")}
  end
end
local function starts_with_3f(s, prefix)
  return (prefix == s:sub(1, #prefix))
end
local function ends_with_3f(s, suffix)
  return ((#suffix < #s) and (suffix == s:sub(( - #suffix))))
end
local function file_exists_3f(path)
  local case_2_ = io.open(path, "rb")
  if (nil ~= case_2_) then
    local f = case_2_
    f:close()
    return true
  else
    return nil
  end
end
local function add_from_template(out, template, parent, stem, list_dir)
  local case_4_, case_5_ = template:match("^([^?]*)%?([^?]*)$")
  if ((nil ~= case_4_) and (nil ~= case_5_)) then
    local before = case_4_
    local suffix = case_5_
    local root, file_prefix = before:match("^(.-)([^/]*)$")
    local file_prefix0
    if (parent == "") then
      file_prefix0 = file_prefix
    else
      file_prefix0 = ""
    end
    local dir
    if (parent == "") then
      dir = root
    else
      dir = (before .. parent:gsub("%.", "/"))
    end
    local function _8_()
      if (dir == "") then
        return "."
      else
        return dir
      end
    end
    for _, entry in ipairs((list_dir(_8_()) or {})) do
      if (starts_with_3f(entry, (file_prefix0 .. stem)) and not starts_with_3f(entry, ".")) then
        local path = (dir .. entry)
        local name = entry:sub((1 + #file_prefix0))
        if ("/" == suffix:sub(1, 1)) then
          if (not name:find("[.%s]") and file_exists_3f((path .. suffix))) then
            out[(parent .. name)] = true
          else
          end
        elseif ends_with_3f(name, suffix) then
          local name0 = name:sub(1, ( - (1 + #suffix)))
          if not name0:find("[.%s]") then
            out[(parent .. name0)] = true
          else
          end
        elseif not name:find("[.%s]") then
          local _11_
          do
            local found = false
            for _0, file in ipairs((list_dir(path) or {})) do
              if found then break end
              found = ends_with_3f(file, suffix)
            end
            _11_ = found
          end
          if _11_ then
            out[(parent .. name .. ".")] = true
          else
          end
        else
        end
      else
      end
    end
    return nil
  else
    return nil
  end
end
local function find(prefix, macros_3f, list_dir)
  if (starts_with_3f(prefix, ".") or prefix:find("..", 1, true)) then
    return {}
  else
    local found = {}
    local parent, stem = prefix:match("^(.-)([^.]*)$")
    if list_dir then
      for _, path in ipairs(search_paths(macros_3f)) do
        for template in path:gmatch("[^;]+") do
          add_from_template(found, template, parent, stem, list_dir)
        end
      end
    else
    end
    if not macros_3f then
      for _, t in ipairs({package.loaded, package.preload}) do
        for name in pairs(t) do
          if (("string" == type(name)) and starts_with_3f(name, prefix) and (name ~= "_G")) then
            found[name] = true
          else
          end
        end
      end
    else
    end
    local out
    do
      local tbl_26_ = {}
      local i_27_ = 0
      for name in pairs(found) do
        local val_28_ = name
        if (nil ~= val_28_) then
          i_27_ = (i_27_ + 1)
          tbl_26_[i_27_] = val_28_
        else
        end
      end
      out = tbl_26_
    end
    table.sort(out)
    return out
  end
end
return {find = find}
