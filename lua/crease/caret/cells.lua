-- What the caret asks of a fold line's cells (crease.line): which of them
-- stand for a place in the buffer and which are only drawn, where a cell
-- is on the screen, the nearest one a caret can stand on, and the runs of
-- drawn cells that hide lines. Cells in, an answer out: no window, no
-- cursor, nothing kept. (`cells_of` has the fold line built for them
-- first.)
local M = {}

local line = require("crease.line")

--- The fold line's cells (crease.line) for the closed fold.
local function cells_of(buf, start, stop)
  return line.cells(line.build(buf, start, stop))
end

local function visible(c)
  return c.lnum ~= nil
end

--- A cell drawn as part of the hidden text: the ` ... ` itself, or the
--- closer behind it: one drawn dim (the `}` of `func main() { ... }`),
--- or one in a colour of its own (the `end` of `function f() ... end`).
local function dim(c)
  return not visible(c) or c.hl == "CreaseEllipsis" or c.closes == true
end

--- Whether the drawn cell at index i hides nothing: it is in a run of
--- blanks, with no dots. The fold line draws one where the line it goes
--- on with is the very next: it stands for the line break.
local function hides_nothing(cells, i)
  local from, to = i, i
  while cells[from - 1] and not visible(cells[from - 1]) do
    from = from - 1
  end
  while cells[to + 1] and not visible(cells[to + 1]) do
    to = to + 1
  end
  for k = from, to do
    if not cells[k].ch:match("^%s$") then
      return false
    end
  end
  return true
end

--- The screen column the cell at index i starts in, from 0. A cell is a
--- character, and a character may be two columns wide.
local function column_of(cells, i)
  local col = 0
  for k = 1, i - 1 do
    col = col + (#cells[k].ch == 1 and 1 or vim.fn.strdisplaywidth(cells[k].ch))
  end
  return col
end

--- The index of the cell that holds a screen column (from 0): the last
--- one for a column past the end.
local function cell_in(cells, col)
  local at = 0
  for i, c in ipairs(cells) do
    at = at + (#c.ch == 1 and 1 or vim.fn.strdisplaywidth(c.ch))
    if col < at then
      return i
    end
  end
  return #cells
end

--- Nearest visible cell at or after/before index i, stepping by dir.
local function nearest(cells, i, dir)
  while cells[i] and not visible(cells[i]) do
    i = i + dir
  end
  return cells[i] and i or nil
end

--- The first drawn cell of a fold line that is no blank: where `^` and
--- `_` go, and a caret with no character of its own to stand on.
local function first_text(cells)
  local i = 1
  while cells[i] and cells[i].ch:match("^%s$") do
    i = i + 1
  end
  return nearest(cells, i, 1)
end

---@class crease.caret.Segment a ` ... ` of the fold line and what it hides
---@field from integer first cell of the drawn run
---@field to integer last cell of it
---@field first integer first hidden buffer line
---@field last integer last hidden buffer line
---@field fold_s integer the fold hiding them runs from this line...
---@field fold_e integer ...to this one (the visible lines either side)

--- The fold line's hidden runs, each with the lines it stands for: the
--- lines between the visible cells either side of it (the fold's edges
--- when there's none).
---@return crease.caret.Segment[]
local function segments(cells, start, stop)
  local out, i = {}, 1
  while i <= #cells do
    if visible(cells[i]) then
      i = i + 1
    else
      local j = i
      while cells[j + 1] and not visible(cells[j + 1]) do
        j = j + 1
      end
      local before, after = cells[i - 1], cells[j + 1]
      if not hides_nothing(cells, i) then
        out[#out + 1] = {
          from = i,
          to = j,
          first = before and before.lnum + 1 or start,
          last = after and after.lnum - 1 or stop,
          fold_s = before and before.lnum or start,
          fold_e = after and after.lnum or stop,
        }
      end
      i = j + 1
    end
  end
  return out
end

M.cells_of, M.visible, M.dim, M.hides_nothing = cells_of, visible, dim, hides_nothing
M.column_of, M.cell_in, M.nearest = column_of, cell_in, nearest
M.first_text, M.segments = first_text, segments

return M
