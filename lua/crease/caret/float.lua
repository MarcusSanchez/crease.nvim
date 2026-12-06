-- Windows that float at the cursor (a hover, a diagnostic's): how far
-- from Vim's cursor the caret is drawn, and a window made at the one
-- moved to the other.
local M = {}

local api = vim.api
local record = require("crease.caret.record")
local the_cells = require("crease.caret.cells")
local states, cell_at = record.states, record.cell_at
local cells_of, column_of = the_cells.cells_of, the_cells.column_of

--- How many columns right of where Vim has the cursor of a window the
--- caret is drawn; 0 where the window has no caret.
---@return integer
local function ahead(win)
  if not states[win] then
    return 0
  end
  return api.nvim_win_call(win, function()
    local buf = api.nvim_win_get_buf(win)
    local start = vim.fn.foldclosed(api.nvim_win_get_cursor(win)[1])
    local at, from = cell_at(win, buf, start)
    local cells = at and cells_of(buf, start, vim.fn.foldclosedend(start))
    if not (cells and cells[at]) then
      return 0
    end
    -- (the fold line is drawn from a column the caret keeps with 'wrap'
    -- on, and scrolls with the window with it off)
    from = vim.wo[win].wrap and (from or 0) or vim.fn.winsaveview().leftcol
    local drawn = vim.fn.getwininfo(win)[1].textoff + column_of(cells, at) - from
    return drawn - (vim.fn.wincol() - 1)
  end)
end

--- How many columns right of Vim's own cursor the caret is drawn, in the
--- current window: what a window that is to float at the caret is given
--- as its distance from the cursor (`offset_x`, of Neovim's hover). 0
--- where there is no caret.
---@return integer
function M.offset()
  return ahead(api.nvim_get_current_win())
end

--- A window has been made, and is the current one for this moment: if it
--- floats at the cursor of a window whose caret stands elsewhere on its
--- fold line, it is moved along the line by the caret's distance. Neovim
--- keeps no word of a window having been asked for at the cursor: it is
--- told by its place, which is where a hover and a diagnostic's window
--- are put: one that opens downwards in the row under the cursor, one
--- that opens upwards in the cursor's row; one that opens rightwards in
--- the cursor's column, one that opens leftwards in the column after it.
--- A window given the caret's distance by its maker is in none of those
--- places, and one placed by a position of the text is not touched.
local function float_made()
  local float = api.nvim_get_current_win()
  local made = api.nvim_win_get_config(float)
  local win = made.relative == "win" and not made.bufpos and made.win
  if not win or win == float or not api.nvim_win_is_valid(win) then
    return
  end
  local by = ahead(win)
  if by == 0 then
    return
  end
  local row, col = unpack(api.nvim_win_call(win, function()
    return { vim.fn.winline() - 1, vim.fn.wincol() - 1 }
  end))
  local anchor = made.anchor or "NW"
  local under, after = anchor:find("S") and 0 or 1, anchor:find("E") and 1 or 0
  if made.row - row == under and made.col - col == after then
    -- (a window that cannot be moved stays where it was made)
    pcall(api.nvim_win_set_config, float, { relative = "win", win = win, row = made.row, col = made.col + by })
  end
end

M.float_made = float_made

return M
