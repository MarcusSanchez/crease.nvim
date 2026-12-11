-- The caret's record: by window, where the caret stands (and the record
-- dropped when a key of Vim's own moved the cursor along its fold line,
-- and the place a fold command is to go back to); whether the caret is
-- at work in a window; the cell the fold line is to draw it on, and the
-- cell it is on now. And `trace`, by which its decisions can be watched.
local M = {}

local api = vim.api
local config = require("crease.config")
local options = require("crease.window.options")
local the_cells = require("crease.caret.cells")
local cells_of = the_cells.cells_of

---@class crease.caret.State the caret in a window
---@field buf integer
---@field start integer first line of the closed fold
---@field stop integer its last line
---@field cell integer index into the fold line's cells
---@field lnum integer buffer position the cell stands for...
---@field col integer ...and the real cursor was placed on
---@field tick integer changedtick then
---@field shift integer? with 'wrap' on: the column the fold line is drawn from

local states = {} ---@type table<integer, crease.caret.State>

--- A record dropped with the cursor still inside its fold: a key of Vim's
--- own moved the cursor along the fold line. Until the caret arrives.
local dropped = {} ---@type table<integer, crease.caret.State>

--- Where the cursor was when a fold command closed a fold around it, by
--- window. Vim keeps the cursor's place inside a closed fold, and its
--- fold commands act from there (`zo` comes back to it, `2zo` opens the
--- levels of that place); the caret takes the real cursor to the cell it
--- stands on. So the place is kept here, and given back just before a fold
--- command acts, as long as the caret has not been moved since. (The
--- caret has moved when it is on another cell: a tab is several cells,
--- all standing for one position of the cursor.) With it: where the
--- caret was left, and the place's line and the buffer's length then (a
--- write changes no text; what changes that line or the count of lines
--- may have moved the place).
---@class crease.caret.Home
---@field win integer
---@field buf integer
---@field place { lnum: integer, col: integer, curswant: integer }
---@field at integer[]
---@field cell integer
---@field lines integer
---@field text string
local homes = {} ---@type table<integer, crease.caret.Home>

--- Set to a function, on this module, to see the caret's decisions (for
--- a test, or to watch it at work).
---@type fun(msg: string)?
M.trace = nil
local function trace(msg)
  if M.trace then
    M.trace(msg)
  end
end

--- Whether the caret is at work in a window: it is switched on, and the
--- fold line there is the plugin's. Elsewhere there is no caret, and the
--- keys are Vim's own.
local function active(win)
  return config.options.caret.enabled and options.draws(win)
end

--- The caret cell to draw in the fold starting at `start` of the window,
--- if the caret is still there: the real cursor still where the caret
--- put it, and that cell still standing for that position. And the
--- column to draw the fold line from, where the caret keeps one.
---@return integer?, integer?
local function cell_at(win, buf, start)
  local st = states[win]
  if not st or st.buf ~= buf or st.start ~= start then
    return
  end
  local cur = api.nvim_win_get_cursor(win)
  if cur[1] ~= st.lnum or cur[2] ~= st.col then
    trace(("cell_at: dropped (cursor %d:%d vs %d:%d)"):format(cur[1], cur[2], st.lnum, st.col))
    dropped[win] = cur[1] >= st.start and cur[1] <= st.stop and st or nil
    states[win] = nil
    return
  end
  local tick = api.nvim_buf_get_changedtick(buf)
  if tick ~= st.tick then
    -- the text changed (or only the tick: a save's pre-save edits): the
    -- caret stays if its cell still stands for the cursor's position
    local stop = api.nvim_win_call(win, function()
      return vim.fn.foldclosedend(st.start)
    end)
    local cell = stop ~= -1 and cells_of(buf, st.start, stop)[st.cell]
    if not (cell and cell.lnum == st.lnum and cell.col == st.col) then
      trace(("cell_at: forgotten (tick %d vs %d, cell moved)"):format(tick, st.tick))
      states[win] = nil
      return
    end
    st.stop, st.tick = stop, tick
  end
  return st.cell, st.shift
end

--- The caret's cell: the one it was left on, else the cell standing for
--- the real cursor's position (or the last one before it on that line),
--- else the first. And whether it is one of the first two: a cursor on a
--- line the fold hides has no cell standing for it.
---@return integer cell, boolean stands
local function current_cell(win, buf, start, cells)
  local known = cell_at(win, buf, start)
  if known then
    return known, true
  end
  local cur = api.nvim_win_get_cursor(win)
  local best
  for i, c in ipairs(cells) do
    if c.lnum == cur[1] and c.col <= cur[2] then
      best = i
    end
  end
  return best or 1, best ~= nil
end

M.states, M.dropped, M.homes = states, dropped, homes
-- (the function that calls `M.trace` where one is set: the name `trace`
-- itself is for whoever watches to set)
M.tracing = trace
M.active, M.cell_at, M.current_cell = active, cell_at, current_cell

return M
