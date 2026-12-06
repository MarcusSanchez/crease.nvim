-- Placing the caret on a cell of its fold line: the real cursor on the
-- position the cell stands for, the fold line kept in view sideways, and
-- Vim's own cursor hidden while the caret shows.
local M = {}

local api = vim.api
local config = require("crease.config")
local record = require("crease.caret.record")
local the_cells = require("crease.caret.cells")
local states, trace, cell_at = record.states, record.tracing, record.cell_at
local column_of = the_cells.column_of

-- Vim's own cursor sits in the fold line's first column whatever the
-- caret does; while the caret is drawn it's a beam in the line's colour.
local shown_as ---@type string? 'guicursor' before the cursor was hidden

local function hide_cursor(win)
  local function bg(group)
    local ok, hl = pcall(api.nvim_get_hl, 0, { name = group, link = false })
    return ok and hl.bg or nil
  end
  local color = (vim.wo[win].cursorline and bg("CursorLine")) or bg("Folded") or bg("Normal")
  if not color or (not shown_as and vim.o.guicursor == "") then
    return -- (no colour to hide it in; or no 'guicursor', and so no cursor of Vim's shaping to hide)
  end
  -- (defined only when its colour is to be another: Vim draws every
  -- window again when a group is defined, every fold line with it)
  local now = api.nvim_get_hl(0, { name = "CreaseHiddenCursor" })
  if now.fg ~= color or now.bg ~= color then
    api.nvim_set_hl(0, "CreaseHiddenCursor", { fg = color, bg = color })
  end
  if not shown_as then
    shown_as = vim.o.guicursor
    vim.o.guicursor = shown_as .. ",n:ver1-CreaseHiddenCursor"
  end
end

local function show_cursor()
  if shown_as then
    vim.o.guicursor = shown_as
    shown_as = nil
  end
end

--- The hidden-cursor state, for tests: the 'guicursor' value it will go
--- back to, nil while shown.
function M.hidden()
  return shown_as
end

--- Whether the current window's cursor is on a caret it drew.
local function on_caret()
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local start = vim.fn.foldclosed(api.nvim_win_get_cursor(win)[1])
  return start ~= -1 and cell_at(win, buf, start) ~= nil
end

--- Vim's cursor after an event: back as soon as the caret is gone (moved
--- off, the text under it edited, the window or the buffer left), and
--- hidden again in a window come back to whose caret is still there.
---@param ev { event: string } the event, as an autocommand has it
local function show_or_hide_cursor(ev)
  if shown_as and (ev.event == "WinLeave" or ev.event == "BufLeave" or not on_caret()) then
    show_cursor()
  elseif not shown_as and ev.event == "WinEnter" and config.options.caret.hide_cursor and on_caret() then
    hide_cursor(api.nvim_get_current_win())
  end
end

--- The cursor to a position, with the column a later `j` or `k` heads
--- for (`curswant`, from 0, as winsaveview() has it). After `$` that is
--- Vim's largest number, which says the line's end however long the
--- line. cursor() counts its columns from 1 and takes no number one
--- larger: it would drop it, and work the column out from the position.
--- That one is said by winrestview(), which has every line of the
--- window drawn again.
local function head_for(lnum, col, coladd, curswant)
  if curswant >= vim.v.maxcol - 1 then
    vim.fn.cursor({ lnum, col + 1, coladd })
    vim.fn.winrestview({ curswant = vim.v.maxcol })
  else
    vim.fn.cursor({ lnum, col + 1, coladd, curswant + 1 })
  end
end

--- The caret onto cell `target`: the real cursor goes to the position it
--- stands for, keeping `curswant` (the column a later `j`/`k` heads for)
--- at the drawn column rather than that position's.
local function place(win, buf, start, stop, cells, target, curswant)
  local cell = cells[target]
  trace(("place: cell %d at %d:%d"):format(target, cell.lnum, cell.col))
  api.nvim_win_set_cursor(win, { cell.lnum, cell.col })
  local shift ---@type integer?
  api.nvim_win_call(win, function()
    -- the drawn column is the caret's: keep it in view sideways the way
    -- Vim keeps a cursor on a long line (Vim doesn't scroll for a cursor
    -- in a closed fold, and the fold line scrolls with the window). With
    -- 'wrap' on Vim scrolls no line sideways, and cuts a fold's line off
    -- at the window's edge: the fold line is then drawn from a column
    -- the caret keeps for it, by the same rule.
    local view = vim.fn.winsaveview()
    local wraps = vim.wo[win].wrap
    local was = states[win]
    local col = column_of(cells, target)
    local from = view.leftcol
    if wraps then
      from = was and was.buf == buf and was.start == start and was.shift or 0
    end
    local width = api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
    local margin = math.min(vim.wo[win].sidescrolloff, math.floor((width - 1) / 2))
    if col < from + margin then
      from = math.max(0, col - margin)
    elseif col >= from + width - margin then
      from = col - width + margin + 1
    end
    local left = wraps and view.leftcol or from
    if left ~= view.leftcol then
      -- (the window scrolls sideways: all of it is to be drawn again)
      vim.fn.winrestview({ curswant = curswant or col, leftcol = left })
    else
      -- (the column a later j or k heads for, and nothing else:
      -- winrestview() has Vim draw every line of the window again,
      -- whatever it is given)
      head_for(cell.lnum, cell.col, 0, curswant or col)
    end
    shift = wraps and from or nil
  end)
  states[win] = {
    buf = buf,
    start = start,
    stop = stop,
    cell = target,
    lnum = cell.lnum,
    col = cell.col,
    tick = api.nvim_buf_get_changedtick(buf),
    shift = shift,
  }
  if config.options.caret.hide_cursor then
    hide_cursor(win)
  end
  -- (the fold's own lines: with `valid = false` beside them the whole
  -- window is drawn again. Below a fold line it draws, Vim draws every
  -- closed fold that follows with no open line between, whatever lines
  -- it is given.)
  pcall(api.nvim__redraw, { win = win, range = { start - 1, stop } })
end

M.show_cursor, M.show_or_hide_cursor = show_cursor, show_or_hide_cursor
M.head_for, M.place = head_for, place

return M
