-- The fold commands a key is mapped to (`za`, `zc`, `zA`, `zC`): each
-- chooses a region at the cursor, has its fold made (crease.fold.make)
-- and closes it, or opens the closed fold there. Where the folds are not
-- a server's, or not the plugin's to work out, the key is Vim's own.
local M = {}

local api = vim.api
local expr = require("crease.ranges.expr")
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local making = require("crease.fold.make")
local options = require("crease.window.options")
local state = require("crease.ranges.state")
-- (what a fold command that cannot be carried out says, as Vim says its own)
local say = guard.say
local states = state.states

--- The smallest range holding the row, preferring one that starts on it.
local function range_at(st, row)
  local best
  for _, r in ipairs(st.ranges) do
    if r.s <= row and row <= r.e and not r.joined then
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
    local around = p.s <= r.s and r.e <= p.e and (p.s < r.s or p.e > r.e) and not p.joined
    if around and (not best or p.e - p.s < best.e - best.s) then
      best = p
    end
  end
  return best
end

--- Vim's own fold key with its count: where the folds are not a server's
--- (treesitter's, or by indentation) there is no region to choose, and
--- an expression of a window's own may have folds that are no region's.
local function vims(key, count)
  local ok, err = pcall(vim.cmd, ("normal! %d%s"):format(count, key))
  if not ok then
    say(err)
  end
end

--- Close `count` regions at the line, each around the last: the region
--- the line belongs to first, or the one around the closed fold the line
--- is in. False if the line is in no region and in no closed fold; and
--- whether a fold was closed.
---@return boolean found, boolean closed
local function close(buf, win, st, lnum, count)
  local span ---@type { s: integer, e: integer }? the rows closed last
  local start = vim.fn.foldclosed(lnum)
  if start ~= -1 then
    span = { s = start - 1, e = vim.fn.foldclosedend(lnum) - 1 }
  end
  local found, closed = span ~= nil, false
  while count > 0 do
    local r
    if span then
      r = parent_of(st, span)
    else
      r = range_at(st, lnum - 1)
    end
    if not r then
      break
    end
    local s, e = making.fold(buf, win, r.s, r.e)
    if s and folds.close_exact(s, e) then
      found, closed, count = true, true, count - 1
      span = { s = s - 1, e = e - 1 }
    else
      span = r -- (no fold is to be made of it: the region around it, then)
    end
  end
  return found, closed
end

--- A fold command at the cursor: Vim's own key where the folds are not a
--- server's or not the plugin's to work out, else `act`, with folding
--- switched on first as Vim's own commands switch it on. `act` is told if
--- it was off: Vim takes every fold for open then, and a command that
--- closes or opens closes. In a window whose own expression calls the
--- plugin's, Vim's own key follows where `act` was to close a region and
--- closed none.
local function act_at_cursor(key, count, act)
  -- (from the place the cursor had when a fold closed around it, as
  -- Vim's own act from the cursor's; and that place is kept again)
  local place = folds.acting and folds.acting()
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local lnum = api.nvim_win_get_cursor(win)[1]
  local st = states[buf]
  -- (the regions are of use only where the window's folds are worked
  -- out from them: one that folds another way, by its differences say,
  -- has Vim's own key)
  if not (st and st.levels and expr.folds(win)) then
    vims(key, count)
  else
    local off = not vim.wo.foldenable
    if off then
      vim.cmd("setlocal foldenable")
    end
    local found, closed = act(buf, win, st, lnum, off)
    if options.ours(win) then
      if found == false then
        say("E490: No fold found")
      end
    elseif found == false or closed == false then
      -- (that expression may have a fold there that is no region's: the
      -- key is Vim's own, with folding as it was)
      if off then
        vim.cmd("setlocal nofoldenable")
      end
      vims(key, count)
    end
  end
  if folds.acted then
    folds.acted(place)
  end
  if folds.handled then
    folds.handled(win, key:sub(2))
  end
end

--- A fold command at the cursor (`act_at_cursor`), as a key runs it: a
--- fault of the plugin's own in it is kept and said once, and the key
--- fails as a key of Vim's fails.
local function at_cursor(key, count, act)
  guard.key("the fold command " .. key, act_at_cursor, key, count, act)
end

--- `za`: open the closed fold at the cursor (`count` levels of it), else
--- close the region the line belongs to (`count` of them, each around
--- the last).
---@param count? integer
function M.toggle(count)
  count = count or 1
  at_cursor("za", count, function(buf, win, st, lnum, off)
    if not off and vim.fn.foldclosed(lnum) ~= -1 then
      vim.cmd(("normal! %dzo"):format(count))
      return
    end
    return close(buf, win, st, lnum, count)
  end)
end

--- `zc`: close the region the line belongs to; on a closed fold, the
--- region around it. `count` of them, each around the last.
---@param count? integer
function M.close(count)
  count = count or 1
  at_cursor("zc", count, function(buf, win, st, lnum)
    return close(buf, win, st, lnum, count)
  end)
end

--- `zA`: on a closed fold open every level of it, else close every
--- region around the line.
function M.toggle_all()
  at_cursor("zA", 1, function(buf, win, st, lnum, off)
    if not off and vim.fn.foldclosed(lnum) ~= -1 then
      vim.cmd("normal! zO")
      return
    end
    return close(buf, win, st, lnum, math.huge)
  end)
end

--- `zC`: close every region around the line.
function M.close_all()
  at_cursor("zC", 1, function(buf, win, st, lnum)
    return close(buf, win, st, lnum, math.huge)
  end)
end

return M
