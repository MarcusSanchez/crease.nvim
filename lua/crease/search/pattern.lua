-- The pattern in a search being typed, as Vim finds it: a line typed
-- after `/` is a pattern as far as the next `/` that is no part of it,
-- and what follows says where the cursor goes. These are Vim's own steps
-- (its skip_regexp), by the byte: none of the bytes looked for is part of
-- a character of several.
local M = {}

local classes = {} ---@type string[] the names a `[:name:]` may have, with what ends one

for name in
  ("alnum alpha backspace blank cntrl digit escape fname graph ident keyword lower print punct return space tab upper xdigit"):gmatch(
    "%a+"
  )
do
  classes[#classes + 1] = name .. ":]"
end

--- Past a `[:name:]`, a `[=x=]` or a `[.x.]` inside a `[]`, from its `[`:
--- the byte after it, or nothing where it is none of them.
---@return integer?
local function past_class(text, p)
  local kind = text:sub(p + 1, p + 1)
  if kind == ":" then
    for _, name in ipairs(classes) do
      if text:sub(p + 2, p + 1 + #name) == name then
        return p + 2 + #name
      end
    end
  elseif (kind == "=" or kind == ".") and p + 2 <= #text then
    -- (one character, with what is composed onto it)
    local len = #vim.fn.strcharpart(text:sub(p + 2), 0, 1, true)
    if text:sub(p + 2 + len, p + 3 + len) == kind .. "]" then
      return p + len + 4
    end
  end
end

--- Past the inside of a `[]`, from the byte after its `[`: to the `]`
--- that ends it, or past the end of the text where none does.
---@return integer
local function past_collection(text, p)
  local function at(i)
    return text:sub(i, i)
  end
  if at(p) == "^" then
    p = p + 1
  end
  if at(p) == "]" or at(p) == "-" then
    p = p + 1
  end
  while p <= #text and at(p) ~= "]" do
    local c, after = at(p), at(p + 1)
    if c == "-" then
      p = p + 1
      if p <= #text and at(p) ~= "]" then
        p = p + 1
      end
    elseif c == "\\" and after ~= "" and ("]^-n\\"):find(after, 1, true) then
      -- (the other characters a backslash goes before end nothing either way)
      p = p + 2
    elseif c == "[" then
      p = past_class(text, p) or p + 1
    else
      p = p + 1
    end
  end
  return p
end

--- The pattern a text begins with, up to the separator: the pattern
--- (in a `?` search a `\?` is a `?`), how magic it is at its end (1 `\V`,
--- 2 `\M`, 3 `\m`, 4 `\v`), and what follows the separator, if there is
--- one.
---@return string pattern, integer level, string? rest
local function cut(text, delim)
  local level, p = vim.o.magic and 3 or 2, 1
  while p <= #text do
    local c, after = text:sub(p, p), text:sub(p + 1, p + 1)
    if c == delim then
      return text:sub(1, p - 1), level, text:sub(p + 1)
    elseif (c == "[" and level >= 3) or (c == "\\" and after == "[" and level <= 2) then
      p = past_collection(text, p + 1)
    elseif c == "\\" and after ~= "" then
      if delim == "?" and after == "?" then
        text = text:sub(1, p - 1) .. text:sub(p + 1)
      else
        p = p + 1
      end
      local now = text:sub(p, p)
      level = now == "v" and 4 or now == "V" and 1 or level
    end
    p = p + 1
  end
  return text, level, nil
end

--- The pattern Vim searches for as a line typed after `/` or `?` stands,
--- and lights the matches of: the line up to the separator that ends the
--- pattern. "" is the last pattern (the line begins with the separator).
--- Nothing where Vim lights nothing: no line yet, or a pattern that ends
--- in a bar that is a bar, which matches everywhere.
---@param line string
---@param delim "/"|"?"
---@param from? integer[] where the search begins, line and column as a cursor's: where the cursor is, if not given
---@return string?
function M.pattern(line, delim, from)
  local pat, level, rest = cut(line, delim)
  local len = #line
  while len >= 2 and line:sub(len - 1, len - 1) == "\\" and ("mMvVcCZ"):find(line:sub(len, len), 1, true) do
    len = len - 2
  end
  local bar = len > 1 and line:sub(len, len) == "|" and (line:sub(len - 1, len - 1) == "\\") == (level == 3)
  if len == 0 or (bar and level >= 3) then
    return nil
  end
  -- After the separator comes where the cursor is to go, and after that
  -- a `;` and another search may: it is made from where this one was
  -- found, and its pattern is the one lit then. So this one is looked
  -- for as Vim looks for it: from where the search began, its own way
  -- (`?` is backwards), a match the search begins on not being the next,
  -- and round the end of the file only with 'wrapscan'.
  local view ---@type table? the window as it was, where the cursor was moved to look
  while rest do
    local offset = rest:match("^[esb]?[%+%-]?%d*")
    local again = rest:sub(#offset + 2, #offset + 2)
    if rest:sub(#offset + 1, #offset + 1) ~= ";" or (again ~= "/" and again ~= "?") then
      break
    end
    if not view then
      view = vim.fn.winsaveview()
      if from then
        -- (lines may have gone since: then from where the cursor is)
        pcall(vim.api.nvim_win_set_cursor, 0, from)
      end
    end
    local flags = (delim == "?" and "b" or "") .. (vim.o.wrapscan and "w" or "W")
    local ok, at = pcall(vim.fn.search, pat, flags, 0, 100)
    if not ok or at == 0 then
      break -- (not found: Vim goes no further)
    end
    local after
    after, level, rest = cut(rest:sub(#offset + 3), again)
    pat, delim = after ~= "" and after or pat, again
  end
  if view then
    vim.fn.winrestview(view)
  end
  return pat
end

return M
