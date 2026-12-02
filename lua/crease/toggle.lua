-- Making a fold: which of two neighbours has the line they share, when a
-- fold becomes the chain of both, and the toggle a key is mapped to.
local M = {}

local api = vim.api
local config = require("crease.config")
local folds = require("crease.folds")
local expr = require("crease.expr")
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

--- The range the lines first..last (1-based) are what is left of: they
--- are no range's own, and begin one line under a range that ends with
--- them (the body of an else and its brace, the `} else {` line being
--- the if's).
local function left_of(st, first, last)
  local of
  for _, r in ipairs(st.ranges) do
    if r.e == last - 1 and r.s == first - 1 then
      return nil -- a range's own lines
    elseif r.e == last - 1 and r.s == first - 2 and not r.joined then
      of = r
    end
  end
  return of
end

--- Give each range of a list its first line, where what is left of it is
--- closed in the current window, and close it whole; with it the
--- neighbour that had the line, if it was closed: it stays closed, a
--- line shorter. (Beside a fold the toggle made of a run of branches the
--- range is closed as by the toggle: one fold with them.)
---@param list crease.Range[]
local function put_right(st, buf, list)
  local again = {} ---@type integer[][] the folds to close once the levels are new
  local beside = {} ---@type crease.Range[] the ranges to close as the toggle does
  for _, r in ipairs(list) do
    local closed = vim.fn.foldclosed(r.s + 2) == r.s + 2 and vim.fn.foldclosedend(r.s + 2) == r.e + 1
    if closed and st.owners[r.s] ~= "start" then
      local held = vim.fn.foldclosed(r.s + 1)
      held = held ~= -1 and vim.fn.foldclosedend(r.s + 1) == r.s + 1 and held
      local made = false
      for _, j in ipairs(held and st.ranges or {}) do
        made = made or (j.joined == true and j.s == held - 1 and j.e == r.s)
      end
      if made then
        beside[#beside + 1] = r
      else
        if held then
          again[#again + 1] = { held, r.s }
        end
        st.owners[r.s] = "start"
        again[#again + 1] = { r.s + 1, r.e + 1 }
      end
    end
  end
  if #again > 0 then
    relevel(st)
    foldupdate(buf)
    for _, fold in ipairs(again) do
      if fold[2] > fold[1] then
        folds.close_exact(fold[1], fold[2])
      end
    end
  end
  for _, r in ipairs(beside) do
    local first, last = M.fold(buf, api.nvim_get_current_win(), r.s, r.e)
    if first then
      folds.close_exact(first, last)
    end
  end
end

--- The window a fold command of Vim's own was read in (`zc`, `zo`, `zM`
--- and their like, typed or run), until Vim is idle after it.
local stirred ---@type integer?

--- Whether one of them applied 'foldlevel' anew (`zx`, `zX`). One that
--- changes it is told by the change, see `levels`.
local leveled = false

--- 'foldlevel' as it was when Vim was last idle, by window, with the
--- buffer the window showed. A change of it is how a command that closes
--- or opens by level is told: by a key (`zm`, `zr`, `zM`, `zR`), which
--- another plugin may have read before Vim did, by an option's command,
--- or by a function.
local levels = {} ---@type table<integer, { buf: integer, fl: integer }>

--- Whether the last of them opens a fold at the cursor (`zo`, `za`).
local opened = false

--- The keys after `z` that apply 'foldlevel' anew and leave it as it is.
local by_level = { x = true, X = true }

--- The keys after `z` that close or open by level, those two among them.
local to_a_level = { m = true, M = true, r = true, R = true, x = true, X = true }

--- The folds that were closed in a window as one of those was read there,
--- each as "first:last", with the buffer they are of: a comment among
--- them was closed before the command, by a key pressed on it. Kept
--- until Vim is idle in that window (the keys may go on to another), and
--- of the first such command where several are read before that.
local before = {} ---@type table<integer, { buf: integer, closed: table<string, true> }>

--- Told of such a command as it is read, before it is carried out.
---@param win integer
---@param key? string the key after its `z`
function M.read(win, key)
  stirred = win
  leveled = leveled or by_level[key] == true
  local buf = api.nvim_win_get_buf(win)
  local st = states[buf]
  -- (only where the buffer's folds are known: a note made before they
  -- are would wait, and open what was closed since)
  if to_a_level[key] and not before[win] and st and st.levels and not config.options.level_comments then
    local closed = {}
    for _, r in ipairs(st.ranges) do
      if r.kind == "comment" then
        for _, f in ipairs(folds.closed(win, true)) do
          closed[f.start .. ":" .. f.stop] = true
        end
        break
      end
    end
    before[win] = { buf = buf, closed = closed }
  end
  -- (one fold opened at the cursor: by `zo`, and by `za` on a closed fold)
  opened = key == "o"
  if key == "a" then
    opened = api.nvim_win_call(win, function()
      return vim.fn.foldclosed(api.nvim_win_get_cursor(win)[1]) ~= -1
    end)
  end
end

-- A chain is folds one in another (see crease.normalise): the chain
-- whole; in it the first branch, and the rest; in the rest the second
-- branch, and the rest of that. So a fold level closes its branches at
-- two or three depths, and Vim's commands that close or open by level
-- leave it in states no fold key makes: the last branch closed alone,
-- or the first beside the rest. After such a command a chain is all
-- open or on its one line: on its one line from the level that closes
-- its first branch.

--- A chain's branches as Vim holds them, in the order of their lines.
---@param c crease.Chain
local function branches(c)
  local list = vim.list_slice(c.folds)
  table.sort(list, function(a, b)
    return a.start < b.start or (a.start == b.start and a.stop < b.stop)
  end)
  return list
end

--- Whether the chain's first branch is closed and, beside it, the rest of
--- the chain as one fold: what a fold level leaves of a chain whose own
--- fold it does not close, and what is found inside one it closed.
local function apart(c, list)
  local first, second = list[1], list[2]
  return second ~= nil
    and first.start == c.first
    and vim.fn.foldclosed(first.start) == first.start
    and vim.fn.foldclosedend(first.start) == first.stop
    and vim.fn.foldclosed(second.start) == second.start
    and vim.fn.foldclosedend(second.start) == c.last
end

--- The fold level of each of a chain's folds, by its lines
--- ("first:last"). The first branch has the level of its first line,
--- which no deeper fold begins on; any other lies one level deeper for
--- every fold of the chain that holds it (a branch in the rest it
--- belongs to).
---@return table<string, integer>
local function levels_of(c, list)
  local function holders(f)
    local n = 0
    for _, other in ipairs(list) do
      n = n + ((other.start <= f.start and other.stop >= f.stop) and 1 or 0)
    end
    return n
  end
  local base = vim.fn.foldlevel(c.first) - holders(list[1])
  local out = {}
  for _, f in ipairs(list) do
    out[f.start .. ":" .. f.stop] = base + holders(f)
  end
  return out
end

--- Open the folds of a chain that are closed in plain sight by the fold
--- level `fl`: a branch, or a branch with those after it. Not a fold
--- inside a branch, and not one closed that the level would have open.
local function open_branches(c, list, fl)
  local levels = levels_of(c, list)
  for _, f in ipairs(list) do
    for _ = 1, #list do
      local s, e = vim.fn.foldclosed(f.start), vim.fn.foldclosedend(f.start)
      local level = levels[s .. ":" .. e]
      if s ~= f.start or not level or level <= fl then
        break
      end
      vim.cmd(("silent! %dfoldopen"):format(f.start))
      if vim.fn.foldclosed(f.start) == s and vim.fn.foldclosedend(f.start) == e then
        break -- (it would not open)
      end
    end
  end
end

--- Put the folds of one chain to the fold level, in the current window:
--- closed where the level closes them, open where it does not. For a
--- chain whose folds have just changed (a fold made of a run of its
--- branches is no more): the folds in its place are as Vim made them,
--- which is not as the level has them. No other fold is touched.
local function to_level(c, fl)
  local list = branches(c)
  local levels = levels_of(c, list)
  for _, f in ipairs(list) do
    for _ = 1, #list do
      local s, e = vim.fn.foldclosed(f.start), vim.fn.foldclosedend(f.start)
      if s ~= f.start or not levels[s .. ":" .. e] then
        break -- (open; or hidden in a closed fold that is not the chain's)
      end
      vim.cmd(("silent! %dfoldopen"):format(f.start))
      if vim.fn.foldclosed(f.start) == s and vim.fn.foldclosedend(f.start) == e then
        break -- (it would not open)
      end
    end
  end
  local shut = {} ---@type crease.Fold[] a fold before those inside it
  for _, f in ipairs(list) do
    if levels[f.start .. ":" .. f.stop] > fl then
      shut[#shut + 1] = { start = f.start, stop = f.stop }
    end
  end
  table.sort(shut, function(a, b)
    return a.start < b.start or (a.start == b.start and a.stop > b.stop)
  end)
  folds.close_all(shut)
end

--- After a command that closed or opened by level, in the current
--- window: every chain whose first branch the level leaves open has all
--- its branches open, and one whose first branch it closes, with the rest
--- beside it, is closed whole. And after a command that opened a fold at
--- the cursor (`at_cursor`): the chain the cursor is in, left with its
--- first branch and the rest closed by the level, has all its branches
--- opened. (It was on its one line, and that is what was opened: no
--- other fold of a chain opens to leave those two closed.)
---@param st crease.State
---@param level boolean
---@param at_cursor boolean
local function chains_after(st, level, at_cursor)
  local fl, lnum = vim.wo.foldlevel, api.nvim_win_get_cursor(0)[1]
  for _, c in ipairs(state.chains(st)) do
    local list = branches(c)
    local deepest = vim.fn.foldlevel(c.first)
    if at_cursor and lnum >= c.first and lnum <= c.last then
      if apart(c, list) then
        open_branches(c, list, fl)
      end
    elseif level and deepest <= fl then
      open_branches(c, list, fl)
    elseif level and apart(c, list) then
      folds.close_exact(c.first, c.last)
    end
  end
end

--- After a command that closed or opened by level, in the current
--- window: every comment is open, in a closed fold too (that one is
--- opened for it, and closed as it was), but those of `held`. A comment
--- is closed by a key pressed on it, and by no level: what it hides
--- reads as the comment's first line does, and nothing says it is more.
---@param st crease.State
---@param held? table<string, true> the folds closed before the command
local function comments_open(st, buf, held)
  local open = {} ---@type { [1]: integer, [2]: integer }[]
  for _, r in ipairs(st.ranges) do
    if r.kind == "comment" and not (held and held[(r.s + 1) .. ":" .. (r.e + 1)]) then
      open[#open + 1] = { r.s + 1, r.e + 1 }
    end
  end
  if #open > 0 then
    windows.open_fresh(open, 1, api.nvim_buf_line_count(buf))
  end
end

--- When Vim is idle: a fold made of a run of branches that has been
--- opened is gone, as soon as it is (the toggle would drop it at its next
--- call; until then the commands that close by level would count it).
---
--- And after a fold command of Vim's own was read in the window: a
--- chain that a fold level left half closed is all open or on its one
--- line (see chains_after), and what the command left of a range, among
--- the lines the window shows, is put right before it is drawn (see
--- M.leftover).
function M.settle()
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local st = states[buf]
  -- (the idle moment comes while text is typed too: nothing is done then,
  -- and what was read waits for the one after the typing)
  if not (st and st.levels and api.nvim_get_mode().mode == "n") then
    return
  end
  local was, level, at_cursor, noted = stirred, leveled, opened, before[win]
  stirred, leveled, opened, before[win] = nil, false, false, nil
  local known, fl = levels[win], vim.wo[win].foldlevel
  if not known then
    for other in pairs(levels) do -- (a window that is no more)
      if not api.nvim_win_is_valid(other) then
        levels[other], before[other] = nil, nil
      end
    end
  end
  levels[win] = { buf = buf, fl = fl }
  local changed = known ~= nil and known.buf == buf and known.fl ~= fl
  -- (a command that closes or opens by level puts every fold of the
  -- window back to the level: a fold made of a run of branches is closed
  -- there by nobody's doing, and is none unless another window holds it.
  -- The folds that take its place, in that chain, are put to the level.)
  local leveling = expr.folds(win) and (changed or (was == win and level))
  local dropped = st.joins and prune(buf, st, leveling and win or nil) or nil
  if leveling and dropped then
    for _, c in ipairs(state.chains(st)) do
      for _, j in ipairs(dropped) do
        if c.first <= j.s + 1 and c.last >= j.e + 1 then
          to_level(c, fl)
          break
        end
      end
    end
  end
  if expr.folds(win) and (changed or (was == win and (level or at_cursor))) then
    chains_after(st, changed or (was == win and level), was == win and at_cursor)
  end
  -- (a level key counts by itself: `zM` closes every fold where the
  -- level is 0 already. A level changed with no key read, by an option's
  -- command, leaves nothing to tell what was closed before it.)
  noted = noted and noted.buf == buf and noted.closed or nil
  if not config.options.level_comments and expr.folds(win) and (changed or noted) then
    comments_open(st, buf, noted)
  end
  if was == win and expr.folds(win) then
    local list, l, lines = {}, vim.fn.line("w0"), api.nvim_buf_line_count(buf)
    for _ = 1, api.nvim_win_get_height(win) do
      if l > lines then
        break
      end
      local last = vim.fn.foldclosedend(l)
      if last == -1 then
        l = l + 1
      else
        list[#list + 1] = left_of(st, vim.fn.foldclosed(l), last)
        l = last + 1
      end
    end
    put_right(st, buf, list)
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
  if not (st and st.levels and expr.folds(win)) then
    return
  end
  local of = left_of(st, first, last)
  if not of then
    return
  elseif state.typing() then
    -- (no fold is changed while text is typed, and this line may not be
    -- drawn again when the typing ends: looked at when Vim is next idle)
    stirred = win
    return
  end
  local noted = leftovers[win]
  if not noted then
    noted = { buf = buf }
    leftovers[win] = noted
    vim.schedule(function()
      leftovers[win] = nil
      if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == noted.buf and states[noted.buf] == st then
        api.nvim_win_call(win, function()
          put_right(st, noted.buf, noted)
        end)
      end
    end)
  end
  noted[#noted + 1] = of
end

--- Whether the lines first..last (1-based) are what is left of a range
--- whose first line its neighbour holds: the fold a command that closes
--- by level makes of a branch that is not a chain's first, a line short.
---@return boolean
function M.left(buf, first, last)
  local st = state_of(buf)
  return st ~= nil and st.levels ~= nil and left_of(st, first, last) ~= nil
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
  if folds.handled then
    folds.handled(win, key:sub(2))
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
