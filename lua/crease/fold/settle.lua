-- What is put right after a fold command of Vim's own (`zo`, `zM`, `zx`
-- and their like, which ask no region): a chain a fold level left half
-- closed, the comments a level key is to leave open, and a fold that is
-- what is left of a region whose first line its neighbour has. Read as
-- the command is typed, and settled when Vim is idle after it; and at
-- every idle moment a fold made of a run of branches that has been
-- opened is dropped.
local M = {}

local api = vim.api
local config = require("crease.config")
local expr = require("crease.ranges.expr")
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local making = require("crease.fold.make")
local state = require("crease.ranges.state")
local windows = require("crease.ranges.windows")
local states, state_of, relevel = state.states, state.of, state.relevel
local foldupdate = windows.foldupdate
local prune = making.prune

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
--- line shorter. (Beside a fold made of a run of branches the range is
--- closed as a fold key closes it: one fold with them.)
---@param list crease.Range[]
local function put_right(st, buf, list)
  local again = {} ---@type integer[][] the folds to close once the levels are new
  local beside = {} ---@type crease.Range[] the ranges to close as a fold key does
  for _, r in ipairs(list) do
    local closed = folds.is_closed(r.s + 2, r.e + 1)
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
    local first, last = making.fold(buf, api.nvim_get_current_win(), r.s, r.e)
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

--- The fold level a window that was not the current one had its comments
--- opened at (`comments_elsewhere`), with its buffer: once for a level,
--- until Vim is idle in the window itself, or another such command is
--- read there.
local elsewhere = {} ---@type table<integer, { buf: integer, fl: integer }>

--- Told of such a command as it is read, before it is carried out.
---@param win integer
---@param key? string the key after its `z`
function M.read(win, key)
  stirred = win
  leveled = leveled or by_level[key] == true
  if to_a_level[key] then
    elsewhere[win] = nil
  end
  local buf = api.nvim_win_get_buf(win)
  local st = states[buf]
  -- (only where the buffer's folds are known: a note made before they
  -- are would wait, and open what was closed since)
  if to_a_level[key] and not before[win] and st and st.levels and not config.options.level_comments then
    local closed = {}
    for _, r in ipairs(st.ranges) do
      if r.kind == "comment" then
        for _, f in ipairs(folds.closed(win, true)) do
          closed[folds.key(f.start, f.stop)] = true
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

-- A chain is folds one in another (see crease.ranges.normalise): the chain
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
    and folds.is_closed(first.start, first.stop)
    and folds.is_closed(second.start, c.last)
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
    out[folds.key(f.start, f.stop)] = base + holders(f)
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
      local level = levels[folds.key(s, e)]
      if s ~= f.start or not level or level <= fl then
        break
      end
      vim.cmd(("silent! %dfoldopen"):format(f.start))
      if folds.is_closed(s, e) then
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
      if s ~= f.start or not levels[folds.key(s, e)] then
        break -- (open; or hidden in a closed fold that is not the chain's)
      end
      vim.cmd(("silent! %dfoldopen"):format(f.start))
      if folds.is_closed(s, e) then
        break -- (it would not open)
      end
    end
  end
  local shut = {} ---@type crease.Fold[] a fold before those inside it
  for _, f in ipairs(list) do
    if levels[folds.key(f.start, f.stop)] > fl then
      shut[#shut + 1] = { start = f.start, stop = f.stop }
    end
  end
  table.sort(shut, folds.by_start)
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
    if r.kind == "comment" and not (held and held[folds.key(r.s + 1, r.e + 1)]) then
      open[#open + 1] = { r.s + 1, r.e + 1 }
    end
  end
  if #open > 0 then
    windows.open_fresh(open, 1, api.nvim_buf_line_count(buf))
  end
end

--- Whether the window's 'foldlevel' is another than it was when Vim was
--- last idle there with the same buffer; and it is noted as it is now
--- (`levels`). Where the window is met for the first time, what is
--- noted of windows that are no more is dropped.
---@param fl integer the window's 'foldlevel' now
---@return boolean
local function foldlevel_changed(win, buf, fl)
  local known = levels[win]
  if not known then
    for other in pairs(levels) do -- (a window that is no more)
      if not api.nvim_win_is_valid(other) then
        levels[other], before[other], elsewhere[other] = nil, nil, nil
      end
    end
  end
  levels[win] = { buf = buf, fl = fl }
  local changed = known ~= nil and known.buf == buf and known.fl ~= fl
  return changed
end

--- A command that closes by level, run in a window that is not the
--- current one (`:windo`, a function): its comments are opened when Vim
--- is idle, as the current window's are, and not only once it is
--- entered. What is noted of the window stays as it is: when Vim is
--- idle in it, everything else is put right there, and the comments
--- by the same note once more.
local function comments_elsewhere(win)
  local buf = api.nvim_win_get_buf(win)
  local st, fl = states[buf], vim.wo[win].foldlevel
  local known, noted, seen = levels[win], before[win], elsewhere[win]
  local changed = known ~= nil and known.buf == buf and known.fl ~= fl
  -- (a note of another buffer the window showed is none for this one)
  local held = noted and noted.buf == buf and noted.closed or nil
  if not (st and st.levels and (changed or held)) or (seen and seen.buf == buf and seen.fl == fl) then
    return
  end
  elsewhere[win] = { buf = buf, fl = fl }
  if expr.folds(win) then
    api.nvim_win_call(win, function()
      comments_open(st, buf, held)
    end)
  end
end

--- Each chain that one of the folds dropped stood in is put to the
--- fold level, in the current window (`to_level`).
---@param dropped crease.Range[] the folds made of a run of branches that were dropped
local function chains_to_level(st, dropped, fl)
  for _, c in ipairs(state.chains(st)) do
    for _, j in ipairs(dropped) do
      if c.first <= j.s + 1 and c.last >= j.e + 1 then
        to_level(c, fl)
        break
      end
    end
  end
end

--- Of the closed folds among the lines the current window shows, those
--- that are what is left of a range (`left_of`): the ranges they are
--- left of.
---@param win integer the current window
---@return crease.Range[]
local function leftovers_in_sight(st, win, buf)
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
  return list
end

--- When Vim is idle: a fold made of a run of branches that has been
--- opened is gone, as soon as it is (it would be dropped where a fold is
--- next made; until then the commands that close by level would count it).
---
--- And after a fold command of Vim's own was read in the window: a
--- chain that a fold level left half closed is all open or on its one
--- line (see chains_after), and what the command left of a range, among
--- the lines the window shows, is put right before it is drawn (see
--- M.leftover).
--- (And the comments of the tab page's other windows are opened, after
--- a command there that closes by level: `comments_elsewhere`.)
function M.settle()
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local st = states[buf]
  if not config.options.level_comments and api.nvim_get_mode().mode == "n" then
    for _, other in ipairs(api.nvim_tabpage_list_wins(0)) do
      if other ~= win then
        comments_elsewhere(other)
      end
    end
  end
  -- (the idle moment comes while text is typed too: nothing is done then,
  -- and what was read waits for the one after the typing)
  if not (st and st.levels and api.nvim_get_mode().mode == "n") then
    return
  end
  elsewhere[win] = nil
  local was, level, at_cursor, noted = stirred, leveled, opened, before[win]
  stirred, leveled, opened, before[win] = nil, false, false, nil
  local fl = vim.wo[win].foldlevel
  local changed = foldlevel_changed(win, buf, fl) -- (and it is noted as it is now: `levels`)
  -- (a command that closes or opens by level puts every fold of the
  -- window back to the level: a fold made of a run of branches is closed
  -- there by nobody's doing, and is none unless another window holds it.
  -- The folds that take its place, in that chain, are put to the level.)
  local leveling = expr.folds(win) and (changed or (was == win and level))
  local dropped = st.joins and prune(buf, st, leveling and win or nil) or nil
  if leveling and dropped then
    chains_to_level(st, dropped, fl)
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
    put_right(st, buf, leftovers_in_sight(st, win, buf))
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
    vim.schedule(guard.wrap("what a fold command of Vim's left, put right", function()
      leftovers[win] = nil
      -- (and a server's answer may have come to nothing since: no ranges
      -- then, and nothing to be left of)
      local there = api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == noted.buf
      if there and states[noted.buf] == st and st.levels then
        api.nvim_win_call(win, function()
          put_right(st, noted.buf, noted)
        end)
      end
    end))
  end
  noted[#noted + 1] = of
end

--- Whether the lines first..last (1-based) are what is left of a range
--- whose first line its neighbour holds: the fold a command that closes
--- by level makes of a branch that is not a chain's first, a line short.
---@return boolean
function M.is_leftover(buf, first, last)
  local st = state_of(buf)
  return st ~= nil and st.levels ~= nil and left_of(st, first, last) ~= nil
end

return M
