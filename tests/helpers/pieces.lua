-- Whether the pieces of a fold line stand for the buffer: the check that
-- every suite which reads fold lines shares. `dofile(here ..
-- "/pieces.lua")` gives a function of the buffer, the fold's first and
-- last lines and the pieces built for them, which returns what is wrong
-- with them, a line of text each.
---@param buf integer
---@param first integer
---@param last integer
---@param built table[] `{ text, group, lnum?, col?, raw?, groups? }` (crease.line.Chunk)
---@return string[]
return function(buf, first, last, built)
  local wrong = {}
  local function fault(index, what, c)
    wrong[#wrong + 1] = ("%d..%d, piece %d %s: %s"):format(first, last, index, what, vim.inspect(c[1]))
  end
  local line, col = first, 0 -- where the next piece with a place may begin
  for index, c in ipairs(built) do
    local text, lnum, at, raw = c[1], c[3], c[4], c[5]
    if lnum then
      local source = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1] or ""
      if lnum < first or lnum > last then
        fault(index, "stands on a line outside the fold", c)
      elseif source:sub(at + 1, at + #raw) ~= raw then
        fault(index, "is not what stands at its place", c)
      elseif not text:match("^" .. vim.pesc(raw):gsub("\t", " +") .. "$") then
        -- (the text drawn is what stands there, each tab one blank or more)
        fault(index, "is not drawn as what it stands for", c)
      elseif lnum < line or (lnum == line and at < col) then
        -- (a fold line reads on: no piece from before the one before it)
        fault(index, "stands before the piece drawn before it", c)
      end
      line, col = lnum, at + #raw
    elseif text == "..." then
      -- (the dots by themselves, their blanks pieces of their own: only
      -- where a diagnostic's underline is under them)
      if not (c[6] or ""):match("^DiagnosticUnderline%a+ CreaseEllipsis$") then
        fault(index, "is the dots apart from their blanks, and nothing is under them", c)
      end
      -- (and then a diagnostic is in the fold's lines, by Neovim's own list of them)
      local any = false
      for _, d in ipairs(vim.diagnostic.get(buf)) do
        any = any or (d.lnum + 1 <= last and (d.end_lnum or d.lnum) + 1 >= first)
      end
      if not any then
        fault(index, "is underlined as for a diagnostic, and the fold has none", c)
      end
    elseif (text == " ... " or text == " ...") and c[6] then
      fault(index, "is the dots with their blanks, and something is laid under them", c)
    elseif not (text == " ... " or text == " ..." or text == " " or text:match("^{ return .* }$")) then
      -- (what has no place is the dots, a blank for a line break, or Go's
      -- error check in one piece)
      fault(index, "has no place", c)
    elseif at or raw then
      fault(index, "has a column and no line", c)
    end
  end
  return wrong
end
