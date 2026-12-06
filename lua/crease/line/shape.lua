-- What the text of a line says about its shape: the brackets it leaves
-- open, the closers it starts with, whether it begins by closing or
-- opening something. Text alone: no buffer, no tree.
local M = {}

local languages = require("crease.languages")
local normalise = require("crease.ranges.normalise")

-- closer -> opener; quotes close themselves (multi-line strings fold too)
local pairs_of = { [")"] = "(", ["]"] = "[", ["}"] = "{", ['"'] = '"', ["'"] = "'", ["`"] = "`" }

local OPENERS = "[%({%[\"'`]"

--- Columns of the first line's openers still unmatched at its end, bottom
--- to top. The fold's closers on the last line pop these in order. Asked
--- of the line's code: a comment on it and the text of a string open
--- nothing, whatever they hold, and what those are is the filetype's.
local function unmatched_openers(line, filetype)
  -- (a quote mark opens a string only where it is one of the language's:
  -- an apostrophe in prose, a lifetime's quote, is none)
  local strings = languages.syntax(filetype).quote
  line = normalise.code(line, filetype) -- (column for column)
  local stack = {}
  for col = 1, #line do
    local ch = line:sub(col, col)
    local top = stack[#stack] and line:sub(stack[#stack], stack[#stack])
    if (ch == '"' or ch == "'" or ch == "`") and not strings[ch] then
      -- no string's
    elseif pairs_of[ch] and top == pairs_of[ch] then
      stack[#stack] = nil -- closes the innermost opener (a quote closes itself)
    elseif ch:match(OPENERS) then
      stack[#stack + 1] = col
    end
  end
  return stack
end

--- The fold's last line split into its leading closers (`}`, `)`, `]`, a
--- string's closing quote, rust's `"#`, with a trailing `,`/`;`) and the
--- rest: `) -> Result<(), Error> {` is closers `)` plus the rest. Nil
--- closers when the line doesn't start with one.
local function closer(last, filetype)
  -- a closing tag closes an element the way `}` closes a block (a `>>`
  -- closes a bit array, not a tag)
  local tag = last:match("^%s*(</[%w%.%-_]*>)") or (not last:match("^%s*>>") and last:match("^%s*(/?>)"))
  if tag then
    return tag, last:sub(#last:match("^%s*") + #tag + 1)
  end
  -- so does a closing keyword (`end`, `fi`, an `elseif`) in the languages
  -- that have them
  local word = normalise.closing_keyword(last, filetype)
  if word then
    return word, last:sub(#last:match("^%s*") + #word + 1)
  end
  -- and a directive that ends a conditional of the preprocessor's or one
  -- of its branches, the word whole (`#endif`, `#  else`, `#elif`)
  local directive = normalise.closing_directive(last)
  if directive then
    return directive, last:sub(#last:match("^%s*") + #directive + 1)
  end
  -- and a line of tildes, which ends a fenced block as backticks do
  local fence = last:match("^%s*(~~~+)%s*$")
  if fence then
    return fence, ""
  end
  local closers, rest = last:match("^%s*([%)%]}>\"'`#]+[,;]?)(.*)$")
  if not closers then
    return nil, nil
  end
  if rest:match("^[,;]?%s*$") then
    return closers .. rest:gsub("%s+$", ""), ""
  end
  return closers, rest
end

--- A line without the comment it ends in: its code, where it has some
--- before the comment. (A line that is a comment whole is left as it is,
--- and so is one that ends in no comment, or inside a string. What a
--- comment is, is the language's: one that runs to its line's end.)
local function before_comment(line, filetype)
  local kept = #normalise.code(line, filetype):gsub("%s+$", "")
  if kept == 0 or kept >= #line:gsub("%s+$", "") then
    return line
  end
  -- (a string still open where the code ends goes on past the line: what
  -- looked like a comment after it is the string's own text)
  local open = unmatched_openers(line, filetype)
  local innermost = open[#open] and line:sub(open[#open], open[#open])
  if innermost == '"' or innermost == "'" or innermost == "`" then
    return line
  end
  return line:sub(1, kept)
end

--- Columns of the trailing opening brackets on a line (`func h(`, `x := {`).
local function trailing_openers(line, filetype)
  local cols, from = {}, line:find(OPENERS .. "+%s*$")
  if from then
    for col = from, #line do
      if line:sub(col, col):match(OPENERS) then
        cols[col] = true
      end
    end
    -- a quote that ends a string on this line opens nothing (`from 'a'`)
    local open = false
    for _, col in ipairs(unmatched_openers(line, filetype)) do
      open = open or cols[col] == true
    end
    if not open then
      return {}, nil
    end
  end
  return cols, from
end

--- Columns of a line drawn dim: the brackets among its trailing openers
--- (the bracket the fold hides behind) and, when asked, among its leading
--- closers (`) -> R {` after a hidden parameter list). Brackets only: a
--- quote that opens or closes a string is part of the string, and reads
--- as the string does.
local function hidden_brackets(raw, with_leading, filetype)
  local dim = {}
  for col in pairs((trailing_openers(raw, filetype))) do
    dim[col] = raw:sub(col, col):match("[%({%[]") and true or nil
  end
  if with_leading then
    local indent = #raw:match("^%s*")
    local lead = #(raw:sub(indent + 1):match("^[%)%]}]*") or "")
    for col = indent + 1, indent + lead do
      dim[col] = true
    end
  end
  return dim
end

--- Whether a line begins by closing or opening something. A fold line
--- goes on with such a line (`) -> R {`, `} else {`, `{`, `elseif x then`),
--- not with one that begins a statement of its own. (The same question
--- decides where a statement's head ends.) And it goes on with the
--- directive that ends one branch of a conditional and begins the next
--- (`#elif B`, `#else`).
local function continues(text, filetype)
  return normalise.continues(text, filetype) or normalise.closing_directive(text) ~= nil
end

--- Whether what the last line starts with closes anything the line before
--- the dots left open. A quote closes a quote of its kind (and two quote
--- marks the two that opened a string of several lines), a fence of
--- backticks or tildes a fence of the same, and `>` a `<`;
--- a `#` closes nothing, unless it is the directive that ends a
--- conditional the preprocessor opened or one of its branches (`#endif`
--- after `#if`, `#elif` after `#ifdef`, `#endif` after `#else`). Without this a
--- section of prose that ends in a quotation, a code fence or a `>` reads
--- as if it were closed by it. (A bracket is taken at its word: what it
--- closes may have been opened on a line in between.)
local function closes(line, closers, filetype)
  local first = closers:sub(1, 1)
  if first == "#" then
    return normalise.closing_directive(closers) ~= nil and normalise.opens_conditional(line)
  elseif first == "~" then
    return line:match("^%s*~~~") ~= nil -- (a fence closes a fence)
  elseif first == ">" or closers:sub(1, 2) == "/>" then
    return line:find("<", 1, true) ~= nil
  elseif first == '"' or first == "'" or first == "`" then
    -- (two quote marks open a string of several lines in Nix, and two
    -- close it: an odd number of such pairs on the line leaves one open,
    -- though every quote mark on it has a partner)
    if closers:sub(1, 2) == "''" and closers:sub(3, 3) ~= "'" and select(2, line:gsub("''", "")) % 2 == 1 then
      return true
    end
    -- (and a fence of backticks closes a fence of them, however many each
    -- is of: four on a line leave none open by the count below)
    if closers:match("^```+$") and line:match("^%s*```") then
      return true
    end
    for _, col in ipairs(unmatched_openers(line, filetype)) do
      if line:sub(col, col) == first then
        return true
      end
    end
    return false
  end
  return true
end

M.pairs_of, M.unmatched_openers, M.closer = pairs_of, unmatched_openers, closer
M.trailing_openers, M.hidden_brackets = trailing_openers, hidden_brackets
M.continues, M.closes, M.before_comment = continues, closes, before_comment

return M
