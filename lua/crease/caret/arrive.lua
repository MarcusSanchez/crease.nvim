-- The caret arriving on a closed fold: from another line, with the
-- column the cursor was heading for; and onto the cell that stands for
-- where the cursor is.
local M = {}

local api = vim.api
local folds = require("crease.window.folds")
local placing = require("crease.caret.place")
local record = require("crease.caret.record")
local the_cells = require("crease.caret.cells")
local place = placing.place
local states, dropped, homes = record.states, record.dropped, record.homes
local active, cell_at, current_cell = record.active, record.cell_at, record.current_cell
local cells_of, cell_in = the_cells.cells_of, the_cells.cell_in
local nearest, first_text = the_cells.nearest, the_cells.first_text

--- Arriving on a closed fold from another line (`j`, `k`, a jump): the
--- caret takes the column the cursor was heading for, as on any line,
--- the nearest drawn character to its left if that falls in a ` ... `.
--- Nothing opens.
local function arrive()
  if api.nvim_get_mode().mode ~= "n" then
    return
  end
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if not active(win) then
    states[win] = nil -- (a caret it had when its fold line was the plugin's)
    return
  end
  local cur = api.nvim_win_get_cursor(win)
  local start = vim.fn.foldclosed(cur[1])
  local st = states[win]
  if st and not (st.buf == buf and st.start == start) then
    -- the cursor has left the caret's fold: the record goes with it (no
    -- one draws that fold line again to ask for it), and the line is
    -- drawn without the caret
    states[win] = nil
    homes[win] = nil -- (the place goes with it: come back to, the fold is one the cursor arrived on)
    pcall(api.nvim__redraw, { win = win, range = { st.start - 1, st.stop } })
    st = nil
  end
  -- (the record cell_at() is about to drop, or dropped when the screen
  -- was drawn or the text was said to have changed)
  local was = st or dropped[win]
  dropped[win] = nil
  if start == -1 or cell_at(win, buf, start) then
    return
  end
  -- (a search has brought the cursor into this fold and is about to open
  -- it for its visit: the cursor stays on the match)
  local opening = folds.opening
  if opening and opening(win) then
    return
  end
  local stop = vim.fn.foldclosedend(cur[1])
  local cells = cells_of(buf, start, stop)
  if #cells == 0 then
    return
  end
  -- a key of Vim's own moved the cursor within the caret's fold (f, ;,
  -- or p and ~ which change the text): the cursor is where that key left
  -- it. (The column it is heading for is 0 to Vim, for a cursor in a
  -- closed fold.)
  local within = was ~= nil and was.buf == buf and was.start == start
  local view = vim.fn.winsaveview()
  local want = view.curswant
  -- (A jump that opens no fold has put the cursor on a place of the
  -- fold's first line: a call, a search a script makes, `+`. Vim has such
  -- a cursor heading for the column it draws a cursor in a closed fold
  -- on, the window's first: 0, unless the window is scrolled sideways.
  -- One brought by a line move is on the column it was heading for all
  -- along, and is on column 0 if that is 0.)
  local jumped = want == view.leftcol and cur[2] > 0
  if cur[1] > start or within or jumped then
    -- below the fold's first line only the caret's own placements put the
    -- cursor (Esc moving it back a column after an insert there): the
    -- cell standing for that position, when there is one
    for i, c in ipairs(cells) do
      if c.lnum == cur[1] and c.col == cur[2] then
        place(win, buf, start, stop, cells, i)
        return
      end
    end
  end
  local target = nearest(cells, cell_in(cells, want), -1) or nearest(cells, 1, 1)
  if target then
    place(win, buf, start, stop, cells, target, want)
  end
end

--- The caret onto the cell standing for the real cursor's position (or
--- the last one before it on that line) in the closed fold there. With
--- no cell standing for it (the fold hides the cursor's line), onto the
--- fold line's first character that is no blank, as `_` would put it:
--- not into the indentation.
local function caret_at_cursor(win, buf)
  if not active(win) then
    return
  end
  local lnum = api.nvim_win_get_cursor(win)[1]
  -- (a window's folds are its own: asked of this one, whichever window
  -- is the current one by now)
  local fold = api.nvim_win_call(win, function()
    return { vim.fn.foldclosed(lnum), vim.fn.foldclosedend(lnum) }
  end)
  local start, stop = fold[1], fold[2]
  if start == -1 then
    return
  end
  local cells = cells_of(buf, start, stop)
  if #cells > 0 then
    local at, stands = current_cell(win, buf, start, cells)
    place(win, buf, start, stop, cells, stands and at or first_text(cells) or at)
  end
end

M.arrive, M.caret_at_cursor = arrive, caret_at_cursor

return M
