-- Making a fold: which of two neighbours has the line they share, when a
-- fold becomes the chain of both, and the toggle a key is mapped to.
local M = {}

local api = vim.api
local folds = require("crease.folds")
local state = require("crease.state")
local windows = require("crease.windows")
local states, state_of, relevel = state.states, state.of, state.relevel
local foldupdate = windows.foldupdate

--- The smallest range holding the row, preferring one that starts on it.
local function range_at(st, row)
  local best
  for _, r in ipairs(st.ranges) do
    if r.s <= row and row <= r.e then
      local starts = r.s == row
      if not best or (starts and best.s ~= row) or (starts == (best.s == row) and r.e - r.s < best.e - best.s) then
        best = r
      end
    end
  end
  return best
end

--- The smallest range strictly containing r.
local function parent_of(st, r)
  local best
  for _, p in ipairs(st.ranges) do
    if p.s <= r.s and r.e <= p.e and (p.s < r.s or p.e > r.e) and (not best or p.e - p.s < best.e - best.s) then
      best = p
    end
  end
  return best
end

--- Make the fold for the range at rows s..e in the window: claim its shared
--- rows (so it reads `if x { ... } else {`, or `} else { ... }`), unless a
--- neighbour holding one is already closed: then the chain they both
--- belong to is the fold. Returns the 1-based lines of the fold to close,
--- or nil when the buffer has no server folds or no such range.
---@return integer? start, integer? stop
function M.fold(buf, win, s, e)
  if buf == 0 then
    buf = api.nvim_get_current_buf()
  end
  local st = state_of(buf)
  if not (st and st.levels) then
    return
  end
  local r
  for _, x in ipairs(st.ranges) do
    if x.s == s and x.e == e then
      r = x
      break
    end
  end
  if not r then
    return
  end
  local shared = {} ---@type table<integer, "start"|"end"> row -> what r is there
  for _, o in ipairs(st.ranges) do
    if o ~= r and o.s ~= r.s and o.e == r.s then
      shared[r.s] = "start"
    end
    if o ~= r and o.e ~= r.e and o.s == r.e then
      shared[r.e] = "end"
    end
  end
  local blocked = false
  api.nvim_win_call(win, function()
    for row in pairs(shared) do
      local closed = vim.fn.foldclosed(row + 1)
      if closed ~= -1 then
        -- a closed fold that neither contains the range nor lies inside
        -- it (a chain's own first link, closed) is the neighbour holding
        -- that row
        local cs, ce = closed - 1, vim.fn.foldclosedend(row + 1) - 1
        local contains, inside = cs <= r.s and ce >= r.e, cs >= r.s and ce <= r.e
        blocked = blocked or not (contains or inside)
      end
    end
  end)
  if blocked then
    local p = parent_of(st, r)
    if not p then
      return
    end
    return M.fold(buf, win, p.s, p.e)
  end
  local changed = false
  for row, who in pairs(shared) do
    if st.owners[row] ~= who then
      st.owners[row] = who
      changed = true
    end
  end
  if changed then
    relevel(st)
    foldupdate(buf)
  end
  return r.s + 1, r.e + 1
end

--- Open the closed fold at the cursor, else fold the region there.
function M.toggle()
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local lnum = api.nvim_win_get_cursor(win)[1]
  local st = states[buf]
  if not (st and st.levels) then
    -- treesitter's or indent folds: Vim's toggle. Where there is no fold
    -- Vim has an error for it, and the plugin says what it says elsewhere
    if not pcall(vim.cmd, "normal! za") then
      vim.notify("Nothing to fold here", vim.log.levels.INFO, { title = "Fold" })
    end
    return
  end
  -- as Vim's own `za` and `zc` do, folding a region switches folding on
  local off = not vim.wo.foldenable
  if off then
    vim.cmd("setlocal foldenable")
  end
  if vim.fn.foldclosed(lnum) ~= -1 then
    if not off then -- (switched on just now, the fold the cursor is in was closed all along)
      vim.cmd("normal! zo")
    end
    return
  end
  local r = range_at(st, lnum - 1)
  local s, e
  if r then
    s, e = M.fold(buf, win, r.s, r.e)
  end
  if not s then
    vim.notify("Nothing to fold here", vim.log.levels.INFO, { title = "Fold" })
    return
  end
  folds.close_exact(s, e)
end

return M
