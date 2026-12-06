-- What the normaliser asks of a line's text: its code, with what is in
-- a string or a comment blanked; the word or the bracket it begins by
-- closing; the tag it opens, closes or ends; the directive of the
-- preprocessor's it begins with, and how many conditionals a run of
-- lines leaves open. The fold line asks some of it too, by filetype,
-- through crease.ranges.normalise.
local M = {}

local languages = require("crease.languages")

--- The line with what is no code on it blanked, column for column, so that
--- brackets and words there do not count: the text of each string that
--- ends on the line (its quote marks stay) and a comment through the
--- line's end. What a string and a comment are is the language's. A quote
--- mark that nothing closes on the line is left as it is, with what
--- follows it; one that is no string's may be a character's (`'x'`,
--- `'\n'`).
---@param text string
---@param syn crease.Syntax
local function stripped(text, syn)
  local at = text:find(syn.marks)
  if not at then
    return text
  end
  local out, from = {}, 1
  --- Blank the text between two columns, both left as they are.
  local function blank(first, last)
    out[#out + 1] = text:sub(from, first)
    out[#out + 1] = (" "):rep(last - first - 1)
    from = last
  end
  while at do
    local ch, after = text:sub(at, at), at + 1
    local comment = false
    for _, leader in ipairs(syn.comment) do
      comment = comment
        or (text:sub(at, at + #leader - 1) == leader and (leader ~= "#" or at == 1 or text:find("^%s", at - 1) ~= nil))
    end
    if comment then
      -- Lua's comments in long brackets. One that closes on the line ends
      -- there, and code may follow it. One that does not leaves its
      -- opening brackets counted, and the line that closes it its closing
      -- ones (`--]]`): they pair, lines apart, as a long string's do.
      local open = syn.long and text:match("^%-%-(%[=*%[)", at)
      local shut = syn.long and text:match("^%-%-(%]=*%])", at)
      local _, close = nil, nil
      if open then
        _, close = text:find("]" .. open:sub(2, -2) .. "]", at + 2 + #open, true)
      end
      if close then
        blank(at - 1, close + 1)
        after = close + 1
      else
        local kept = open or shut
        if kept then
          blank(at - 1, at + 2)
          at = at + 2 + #kept
        end
        blank(at - 1, #text + 1)
        break
      end
    elseif syn.quote[ch] then
      -- the mark that closes it: the next of its kind, what a backslash
      -- escapes passed over
      local close, j = nil, at + 1
      while not close do
        local k = syn.raw[ch] and text:find(ch, j, true) or text:find("[\\%" .. ch .. "]", j)
        if not k then
          break
        elseif text:sub(k, k) == ch then
          close = k
        else
          j = k + 2
        end
      end
      if close then
        blank(at, close)
        after = close + 1
      end
    elseif syn.long and ch == "[" then
      -- (Lua: a string in long brackets that close on the line. What it
      -- holds is no code, two dashes least of all)
      local level = text:match("^%[(=*)%[", at)
      local close = level and text:find("]" .. level .. "]", at + 2 + #level, true)
      if close then
        blank(at + 1 + #level, close)
        after = close + 2 + #level
      end
    elseif ch == "'" then
      local close = text:match("^'\\.()'", at) or text:match("^'[^\\']()'", at)
      if close then
        blank(at, close)
        after = close + 1
      end
    end
    at = text:find(syn.marks, after)
  end
  out[#out + 1] = text:sub(from)
  return table.concat(out)
end

--- The word a line starts with, when it is one: a whole name (the `end`
--- of `end_row` is no word of its own).
local function leading_word(text)
  return text:match("^%s*([%a_][%w_]*)")
end

--- The closing bracket a line starts with, if any, or the closing
--- keyword (`end`, `elseif`) of the filetype's blocks.
local function leading_closer(text, kw)
  local bracket = text:match("^%s*([%)%]}])")
  if bracket or not kw then
    return bracket
  end
  local word = leading_word(text)
  return word and kw.lead[word] and word or nil
end

--- The closing keyword the line starts with in the filetype's blocks
--- (`end`, `fi`, an `elseif`), for the fold line's closer.
function M.closing_keyword(text, filetype)
  local kw = languages.keywords(filetype)
  if not kw then
    return nil
  end
  local word = leading_word(text)
  return word and kw.lead[word] and word or nil
end

--- Whether the line starts with the keyword that ends a statement's head
--- where the head wrapped before it (`then`, `do`), in the filetype's
--- blocks.
function M.ends_head(text, filetype)
  local kw = languages.keywords(filetype)
  local word = kw and leading_word(text)
  return kw ~= nil and word ~= nil and kw.head[word] == true
end

--- Whether the filetype's blocks are delimited by keywords.
function M.keyword_blocks(filetype)
  return languages.keywords(filetype) ~= nil
end

--- The element a line closes, if it starts with a closing tag: the name
--- for `</div>`, "" for a fragment's `</>`. (Not `/>`: that ends a tag
--- which closes itself, and names nothing.)
local function closed_element(text)
  return text:match("^%s*</([%w%.%-_]*)>")
end

--- The tag a line closes or ends, if it starts with one: the name for
--- `</div>`, "" for a fragment's `</>` or a self-closing `/>`.
local function closing_tag(text)
  return closed_element(text) or (text:match("^%s*/>") and "" or nil)
end

--- The preprocessor's conditionals, by the directive a line begins with:
--- those that begin a conditional or one of its branches, and those that
--- end one. (`#elif` and `#else` do both.)
local directive_opens = {
  ["if"] = true,
  ifdef = true,
  ifndef = true,
  elif = true,
  elifdef = true,
  elifndef = true,
  ["else"] = true,
}
local directive_ends = { elif = true, elifdef = true, elifndef = true, ["else"] = true, endif = true }

--- The directive a line begins with, as it is written and its word alone
--- (`#  endif`, `endif`).
local function directive(text)
  return text:match("^%s*(#%s*(%a+))")
end

--- The directive a line ends a conditional or one of its branches with,
--- as it is written, for the fold line's closer.
function M.closing_directive(text)
  local written, word = directive(text)
  return written and directive_ends[word] and written or nil
end

--- Whether a line begins a conditional or one of its branches.
function M.opens_conditional(text)
  local _, word = directive(text)
  return word ~= nil and directive_opens[word] == true
end

--- How many conditionals the lines leave open: those they begin and do
--- not end, and the one a first line of `#elif` or `#else` goes on with.
local function open_conditionals(lines, first, last)
  local count = 0
  for row = first, last do
    local _, word = directive(lines[row + 1] or "")
    if word == "endif" then
      count = count - 1
    elseif word and directive_opens[word] and (row == first or not directive_ends[word]) then
      count = count + 1
    end
  end
  return count
end

--- The tag a line opens, if it starts with one (`<div`, `<Foo.Bar`, `<`).
local function opening_tag(text)
  return text:match("^%s*<([%w%.%-_]*)")
end

--- A line that only ends an opening tag whose attributes wrapped: `>` or
--- `/>` (with whatever follows).
local function tag_end(text)
  return text:match("^%s*/?>") ~= nil
end

--- A line that ends an opening tag whose attributes wrapped: one that
--- begins with its `>` or `/>`, or one that ends with it behind nothing
--- but the closers of the last attribute (`}}>`, `)}>`; not `}> => x}`,
--- where the braces are a type's and the line goes on).
local function ends_tag(text)
  return tag_end(text) or text:match("^%s*[%)%]}]+/?>%s*$") ~= nil
end

M.stripped, M.leading_closer = stripped, leading_closer
M.closed_element, M.closing_tag = closed_element, closing_tag
M.opening_tag, M.tag_end, M.ends_tag = opening_tag, tag_end, ends_tag
M.open_conditionals = open_conditionals

return M
