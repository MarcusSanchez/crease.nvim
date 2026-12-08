-- Making a fold of a region: which of two neighbours has the line they
-- share, when a fold becomes the chain of both, and the folds made of a
-- run of a chain's branches, kept only for as long as a window holds one
-- closed.
local M = {}

local api = vim.api
local folds = require("crease.window.folds")
local state = require("crease.ranges.state")
local windows = require("crease.ranges.windows")
local state_of, relevel, run = state.of, state.relevel, state.run
local foldupdate = windows.foldupdate

--- Whether a fold made of a run of branches is of use still, in some
--- window: closed, or inside a closed fold, or open for a visit only.
---@param but? integer a window that does not count
local function held(buf, j, but)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local used = win ~= but
      and api.nvim_win_call(win, function()
        local first = vim.fn.foldclosed(j.s + 1)
        return first ~= -1 and first <= j.s + 1 and vim.fn.foldclosedend(j.s + 1) >= j.e + 1
      end)
    for _, v in ipairs(not used and win ~= but and folds.visiting and folds.visiting(win) or {}) do
      used = used or (v.start <= j.s + 1 and v.stop >= j.e + 1)
    end
    if used then
      return true
    end
  end
  return false
end

--- Drop the folds made of a run of branches that no window holds closed
--- any more: the range each stood in the way of is a fold again. The
--- ones dropped, if any were.
---@param but? integer a window that does not count
---@return crease.Range[]?
local function prune(buf, st, but)
  local dropped = {} ---@type crease.Range[]
  local kept = vim.tbl_filter(function(r)
    local stays = not r.joined or held(buf, r, but)
    dropped[#dropped + 1] = not stays and r or nil
    return stays
  end, st.ranges)
  st.joins = false
  for _, r in ipairs(kept) do
    st.joins = st.joins or r.joined == true
  end
  if #kept < #st.ranges then
    st.ranges = kept
    relevel(st)
    foldupdate(buf)
    return dropped
  end
  return nil
end

--- The range at exactly the rows s..e; or, where they are no range but
--- a run of a chain's branches, the fold made of them, which is made
--- here (the levels are worked out again for it). None where they are
--- neither.
---@return crease.Range?
local function range_for(buf, st, s, e)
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
  return r
end

--- The rows a range shares with a neighbour, each with what the range
--- is there: its first row where another range ends on it, its last
--- where another begins on it.
---@return table<integer, "start"|"end">
local function shared_rows(st, r)
  local shared = {} ---@type table<integer, "start"|"end"> row -> what r is there
  for _, o in ipairs(st.ranges) do
    if o ~= r and o.s ~= r.s and o.e == r.s then
      shared[r.s] = "start"
    end
    if o ~= r and o.e ~= r.e and o.s == r.e then
      shared[r.e] = "end"
    end
  end
  return shared
end

--- Whether a neighbour that holds one of the range's shared rows is
--- closed in the window; and the rows the range and every such
--- neighbour span together.
---@return boolean blocked, integer first, integer last
local function neighbour_closed(win, r, shared)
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
  return blocked, first, last
end

--- The range claims its shared rows: each is its own from here, and
--- where one changed hands the levels are worked out again.
local function claim_rows(buf, st, shared)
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
  local r = range_for(buf, st, s, e)
  if not r then
    return
  end
  local shared = shared_rows(st, r)
  local blocked, first, last = neighbour_closed(win, r, shared)
  if blocked then
    -- the fold of the two: a range where there is one (the chain whole,
    -- a branch with those after it), else one made of the run of them.
    -- (Where neither is to be had there is no fold to make: a fold key
    -- goes on to the region around, as for any region that makes none.)
    return M.fold(buf, win, first, last)
  end
  claim_rows(buf, st, shared)
  return r.s + 1, r.e + 1
end

M.prune = prune

return M
