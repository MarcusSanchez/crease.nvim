-- The place a fold command goes back to: where the cursor was when a
-- fold closed around it, kept while the caret stands where it was left,
-- and given back just before a fold command of Vim's own acts.
local M = {}

local api = vim.api
local arriving = require("crease.caret.arrive")
local placing = require("crease.caret.place")
local record = require("crease.caret.record")
local caret_at_cursor = arriving.caret_at_cursor
local head_for = placing.head_for
local states, homes = record.states, record.homes

--- The place just given back, until the command it was given back for is
--- done: if that leaves the cursor in a closed fold still (`zC`, then `zo`
--- opens one level of three), the caret arrives on that fold's line and
--- the place is kept for the next command.
local resting ---@type crease.caret.Home?

--- A place to keep, for the caret as it stands at `at`.
---@return crease.caret.Home
local function keep(win, buf, place, at)
  return {
    win = win,
    buf = buf,
    place = place,
    at = at,
    cell = states[win].cell,
    lines = api.nvim_buf_line_count(buf),
    text = api.nvim_buf_get_lines(buf, place.lnum - 1, place.lnum, false)[1],
  }
end

--- Whether a kept place still stands, for a cursor on line `lnum`: in
--- that buffer, in the closed fold that line is in, on a line that reads
--- as it did.
---@param h crease.caret.Home
local function stands(buf, h, lnum)
  local first, last = vim.fn.foldclosed(lnum), vim.fn.foldclosedend(lnum)
  return h.buf == buf
    and h.place.lnum >= first
    and h.place.lnum <= last
    and h.lines == api.nvim_buf_line_count(buf)
    and h.text == api.nvim_buf_get_lines(buf, h.place.lnum - 1, h.place.lnum, false)[1]
end

--- Put the cursor back at its place, if the caret still stands where the
--- fold command left it: on that cell, on a closed fold the place lies
--- in, the place's line as it was.
function M.home()
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local h = homes[win]
  homes[win] = nil
  local c, st = api.nvim_win_get_cursor(win), states[win]
  if h and st and st.cell == h.cell and c[1] == h.at[1] and c[2] == h.at[2] and stands(buf, h, c[1]) then
    vim.fn.winrestview(h.place)
    resting = h
  end
end

--- After the caret has arrived: the place a fold command has just acted
--- from is its fold's still, if the cursor is in a closed fold that place
--- lies in.
local function rest()
  local h = resting
  resting = nil
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if not (h and h.win == win and states[win]) then
    return
  end
  local at = api.nvim_win_get_cursor(win)
  if stands(buf, h, at[1]) then
    homes[win] = keep(win, buf, h.place, at)
  end
end

--- Vim is idle again: no place is waiting for its command any more.
local function settled()
  resting = nil -- (the command is done, and moved no cursor)
end

--- Every place kept is forgotten: the plugin is set up anew.
local function forget_places()
  for win in pairs(homes) do
    homes[win] = nil
  end
  resting = nil
end

--- The fold commands of Vim's own that open at the cursor, by the key
--- after `z`: before one is carried out the cursor is put back.
local opens = {}
for key in ("oOvRnixXaA"):gmatch(".") do
  opens[key] = true
end

--- The caret for the cursor's position, when it's on a closed fold (after
--- a key closed one around it). `place` is where the cursor was before
--- that key (`lnum`, `col`, `curswant`), to come back to.
---@param place? { lnum: integer, col: integer, curswant: integer }
function M.refresh(place)
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  caret_at_cursor(win, buf)
  local at = api.nvim_win_get_cursor(win)
  if place and states[win] and vim.fn.foldclosed(at[1]) ~= -1 then
    -- (the column a later j or k heads for is the one the cursor was
    -- heading for where the fold closed around it, as Vim keeps it; a
    -- step along the fold line makes it the caret's own)
    head_for(at[1], at[2], 0, place.curswant)
    homes[win] = keep(win, buf, place, at)
  end
end

M.rest, M.settled, M.forget_places, M.opens = rest, settled, forget_places, opens

return M
