-- Making a fold: which of two neighbours has the line they share, when a
-- fold becomes the chain of both, and the toggle a key is mapped to.
local M = {}

local api = vim.api
local folds = require("crease.folds")
local state = require("crease.state")
local windows = require("crease.windows")
local states, state_of, relevel, run = state.states, state.of, state.relevel, state.run
local foldupdate = windows.foldupdate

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

--- Whether a fold made of a run of branches is of use still, in some
--- window: closed, or inside a closed fold, or open for a visit only.
local function held(buf, j)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local used = api.nvim_win_call(win, function()
      local first = vim.fn.foldclosed(j.s + 1)
      return first ~= -1 and first <= j.s + 1 and vim.fn.foldclosedend(j.s + 1) >= j.e + 1
    end)
    for _, v in ipairs(not used and folds.visiting and folds.visiting(win) or {}) do
      used = used or (v.start <= j.s + 1 and v.stop >= j.e + 1)
    end
    if used then
      return true
    end
  end
  return false
end

--- Drop the folds made of a run of branches that no window holds closed
--- any more: the range each stood in the way of is a fold again.
local function prune(buf, st)
  local kept = vim.tbl_filter(function(r)
    return not r.joined or held(buf, r)
  end, st.ranges)
  st.joins = false
  for _, r in ipairs(kept) do
    st.joins = st.joins or r.joined == true
  end
  if #kept < #st.ranges then
    st.ranges = kept
    relevel(st)
    foldupdate(buf)
  end
end

--- When Vim is idle: a fold made of a run of branches that has been
--- opened is gone, as soon as it is (the toggle would drop it at its next
--- call; until then the commands that close by level would count it).
function M.settle()
  local buf = api.nvim_get_current_buf()
  local st = states[buf]
  if st and st.joins and st.levels and api.nvim_get_mode().mode == "n" then
    prune(buf, st)
  end
end

--- The folds that are what is left of a range, noted for a window as
--- their fold lines were asked for: the ranges they are left of.
local leftovers = {} ---@type table<integer, { buf: integer, [integer]: crease.Range }>

--- A fold line is asked for, of the lines first..last (1-based). Where
--- they are what is left of a range whose first line its neighbour holds
--- (the body of an else and its brace, the `} else {` line being the
--- if's), a command of Vim's own has closed them: by line, by level, in
--- any way that asks no region. A moment later the range takes its first
--- line, as it would have for the plugin's key, and reads `} else { ...
--- }`; a neighbour that was closed stays closed, a line shorter. (A
--- moment later: no fold may be changed while a fold line is asked for.
--- And all that were noted in one pass.)
function M.leftover(win, buf, first, last)
  local st = states[buf]
  if not (st and st.levels) or state.typing() then
    return
  end
  local of
  for _, r in ipairs(st.ranges) do
    if r.e == last - 1 and r.s == first - 1 then
      return -- a range's own lines
    elseif r.e == last - 1 and r.s == first - 2 and not r.joined then
      of = r
    end
  end
  if not of then
    return
  end
  local noted = leftovers[win]
  if not noted then
    noted = { buf = buf }
    leftovers[win] = noted
    vim.schedule(function()
      leftovers[win] = nil
      if not (api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == noted.buf and states[noted.buf] == st) then
        return
      end
      api.nvim_win_call(win, function()
        local again = {} ---@type integer[][] the folds to close once the levels are new
        for _, r in ipairs(noted) do
          local closed = vim.fn.foldclosed(r.s + 2) == r.s + 2 and vim.fn.foldclosedend(r.s + 2) == r.e + 1
          if closed and st.owners[r.s] ~= "start" then
            local held = vim.fn.foldclosed(r.s + 1)
            if held ~= -1 and vim.fn.foldclosedend(r.s + 1) == r.s + 1 then
              again[#again + 1] = { held, r.s }
            end
            st.owners[r.s] = "start"
            again[#again + 1] = { r.s + 1, r.e + 1 }
          end
        end
        if #again > 0 then
          relevel(st)
          foldupdate(noted.buf)
          for _, fold in ipairs(again) do
            if fold[2] > fold[1] then
              folds.close_exact(fold[1], fold[2])
            end
          end
        end
      end)
    end)
  end
  noted[#noted + 1] = of
end

--- Make the fold for the range at rows s..e in the window: claim its shared
--- rows (so it reads `if x { ... } else {`, or `} else { ... }`), unless a
--- neighbour holding one is already closed: then the two are one fold,
--- the branch and its closed neighbour and no more of their chain (`if a
--- { ... } else if b { ... } else {`, the else open). Rows that are no
--- range but a run of a chain's branches are made a fold of. Returns the
--- 1-based lines of the fold to close, or nil when the buffer has no
--- server folds or no such range.
---@return integer? start, integer? stop
function M.fold(buf, win, s, e)
  if buf == 0 then
    buf = api.nvim_get_current_buf()
  end
  local st = state_of(buf)
  if not (st and st.levels) then
    return
  end
  prune(buf, st)
  local r
  for _, x in ipairs(st.ranges) do
    if x.s == s and x.e == e then
      r = x
      break
    end
  end
  if not r and run(st.ranges, s, e) then
    r = { s = s, e = e, joined = true }
    st.ranges[#st.ranges + 1], st.joins = r, true
    relevel(st)
    foldupdate(buf)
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
  local blocked, first, last = false, r.s, r.e
  api.nvim_win_call(win, function()
    for row in pairs(shared) do
      local closed = vim.fn.foldclosed(row + 1)
      if closed ~= -1 then
        -- a closed fold that neither contains the range nor lies inside
        -- it (a chain's own first link, closed) is the neighbour holding
        -- that row
        local cs, ce = closed - 1, vim.fn.foldclosedend(row + 1) - 1
        local contains, inside = cs <= r.s and ce >= r.e, cs >= r.s and ce <= r.e
        if not (contains or inside) then
          blocked, first, last = true, math.min(first, cs), math.max(last, ce)
        end
      end
    end
  end)
  if blocked then
    -- the fold of the two: a range where there is one (the chain whole,
    -- a branch with those after it), else one made of the run of them.
    -- (Where neither is to be had there is no fold to make: a fold key
    -- goes on to the region around, as for any region that makes none.)
    return M.fold(buf, win, first, last)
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

--- What Vim says of a fold command that finds no fold, said as Vim says
--- its own: an error message, which stops what was typed ahead.
local function refuse(message)
  api.nvim_echo({ { message } }, true, { err = true })
end

--- Vim's own fold key with its count, where the folds are not a server's
--- (treesitter's, or by indentation): there is no region to choose.
local function vims(key, count)
  local ok, err = pcall(vim.cmd, ("normal! %d%s"):format(count, key))
  if not ok then
    refuse((tostring(err):gsub("^.-Vim%(normal%):", "")))
  end
end

--- Close `count` regions at the line, each around the last: the region
--- the line belongs to first, or the one around the closed fold the line
--- is in. False if the line is in no region and in no closed fold.
local function close(buf, win, st, lnum, count)
  local span ---@type { s: integer, e: integer }? the rows closed last
  local start = vim.fn.foldclosed(lnum)
  if start ~= -1 then
    span = { s = start - 1, e = vim.fn.foldclosedend(lnum) - 1 }
  end
  local found = span ~= nil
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
    local s, e = M.fold(buf, win, r.s, r.e)
    if s and folds.close_exact(s, e) then
      found, count = true, count - 1
      span = { s = s - 1, e = e - 1 }
    else
      span = r -- (no fold is to be made of it: the region around it, then)
    end
  end
  return found
end

--- A fold command at the cursor: Vim's own key where the folds are not a
--- server's, else `act`, with folding switched on first as Vim's own
--- commands switch it on. `act` is told if it was off: Vim takes every
--- fold for open then, and a command that closes or opens closes.
local function at_cursor(key, count, act)
  -- (from the place the cursor had when a fold closed around it, as
  -- Vim's own act from the cursor's; and that place is kept again)
  local place = folds.acting and folds.acting()
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local lnum = api.nvim_win_get_cursor(win)[1]
  local st = states[buf]
  -- (the regions are of use only where the window folds by them: one
  -- that folds another way, by its differences say, has Vim's own key)
  local ours = vim.wo[win].foldmethod == "expr" and vim.wo[win].foldexpr == require("crease.options").foldexpr
  if not (st and st.levels and ours) then
    vims(key, count)
  else
    local off = not vim.wo.foldenable
    if off then
      vim.cmd("setlocal foldenable")
    end
    if act(buf, win, st, lnum, off) == false then
      refuse("E490: No fold found")
    end
  end
  if folds.acted then
    folds.acted(place)
  end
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
