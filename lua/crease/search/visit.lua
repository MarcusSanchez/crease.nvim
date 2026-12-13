-- A search doesn't unfold what it passes through.
--
-- Vim's 'foldopen' includes "search", so every match a search lands on
-- opens its fold for good; a few `n` presses leave the file unfolded.
-- Here a search motion that lands inside a closed fold opens that fold
-- only while the cursor is in it: step out and it closes again, unless
-- its text was changed meanwhile, or lines came to the file or went from
-- it. Folds the search merely passed over never open at all.
local M = {}

local config = require("crease.config")
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local open_for = require("crease.search.open").open_for
local reader = require("crease.reader")
local jumped, followed, idle, listen = reader.jumped, reader.followed, reader.idle, reader.listen

---@class crease.search.Fold a fold a search has open
---@field start integer
---@field stop integer
---@field first integer? the lines it is kept open for, where they are more than its own: its chain's
---@field last integer?
---@field text string[]? its lines as they read when the visit took it up

---@class crease.search.Visit the folds a search motion opened in a window
---@field buf integer
---@field folds crease.search.Fold[] outermost first, as opened
---@field edited boolean? the text was changed since they were opened: the visit is over
---@field changed true? the buffer's lines have changed since, and whether the folds read as they did is to be looked at (`edited`)
---@field count integer? how many lines the buffer had when the folds were read

local visits = {} ---@type table<integer, crease.search.Visit>

--- The buffers whose lines are listened to, for the visits in them. (A
--- change is not told by the buffer's count of changes: a write raises
--- that too, and a write is no edit.)
local watched = {} ---@type table<integer, true>

--- A buffer's lines have changed (`changed`), or its file was read again
--- or it is gone (`over`): said of every visit in it.
local function told(buf, over)
  for _, v in pairs(visits) do
    if v.buf == buf then
      v.changed, v.edited = true, v.edited or over
    end
  end
end

local function watch(buf)
  if watched[buf] then
    return
  end
  watched[buf] = vim.api.nvim_buf_attach(buf, false, {
    on_lines = guard.wrap("a visit told of a change", function()
      told(buf)
      watched[buf] = nil
      return true -- (listened to again at the next visit, or once a visit is found unchanged)
    end),
    on_reload = guard.wrap("a visit ended by its file read again", function()
      told(buf, true)
    end),
    on_detach = guard.wrap("a visit ended with its buffer", function()
      told(buf, true)
      watched[buf] = nil
    end),
  }) or nil
end

--- The folds of a visit are read: their lines as they are, and how many
--- lines the buffer has (see `edited`).
---@param v crease.search.Visit
local function read(v)
  v.count = vim.api.nvim_buf_line_count(v.buf)
  for _, f in ipairs(v.folds) do
    f.text = f.text or vim.api.nvim_buf_get_lines(v.buf, f.start - 1, f.stop, false)
  end
end

--- Whether the text of a visit was changed since its folds were opened:
--- the visit is over then. A change of the buffer's lines is looked at
--- when this is asked. Where the buffer has as many lines as it had and
--- every fold of the visit reads as it did, nothing of the visit was
--- changed: the buffer was written anew (a filter, a formatter), or the
--- change was elsewhere. The buffer is listened to again then.
---@param v crease.search.Visit
---@return boolean
local function edited(v)
  if v.changed and not v.edited then
    local same = vim.api.nvim_buf_is_valid(v.buf) and vim.api.nvim_buf_line_count(v.buf) == v.count
    for _, f in ipairs(same and v.folds or {}) do
      same = same and vim.deep_equal(f.text, vim.api.nvim_buf_get_lines(v.buf, f.start - 1, f.stop, false))
    end
    if same then
      watch(v.buf)
    else
      v.edited = true
    end
  end
  v.changed = nil
  return v.edited == true
end

--- A visit is taken up for a window: of the folds a search had open
--- there and the cursor is in, when its highlighting ends.
---@param folds crease.search.Fold[] outermost first
local function take(win, buf, folds)
  local v = { buf = buf, folds = folds }
  read(v)
  visits[win] = v
  watch(buf)
end

--- The window a search was just typed in (`/`, `?`), until the fold it
--- lands in has been opened: that is done when the search has jumped,
--- which is after its command line is left. It is done as soon as the
--- cursor is said to have moved: before the screen is drawn, when Vim
--- would stretch a Visual selection that ends in a closed fold to the
--- fold's end.
local awaited ---@type integer?

--- (after `z`: the fold commands that open or close at the cursor, and
--- `zR`. Not `zv`: mappings of `n` end in it.)
local by_hand = { o = true, O = true, R = true, c = true, C = true, a = true, A = true }

--- One of `by_hand` is read in a window: the visit there is over, and
--- what it opened stays as it is put.
---@param key string the key after `z`
local function over_by_hand(win, key)
  if by_hand[key] then
    visits[win] = nil
  end
end

-- (told before the unfolding, which asks after this file is loaded: the
-- visit is over for the window by the time the unfolding looks)
reader.tell("the visit", over_by_hand)

--- The window left last: a window made from it (a split) is given its
--- folds as they are, the ones a visit has open among them.
local from ---@type integer?

--- The folds of a visit that are its own still, of a list outermost
--- first: one found closed was closed by hand, and the visit is over for
--- it and for the folds inside it.
local function own(list)
  for i, f in ipairs(list) do
    if folds.is_closed(f.start, f.stop) then
      return vim.list_slice(list, 1, i - 1)
    end
  end
  return list
end

--- After a search motion: what a match where the cursor landed opens, if
--- it landed in a closed fold, open for the visit. The folds join the
--- visit there is, if the text is as it was: a match in another fold
--- inside one already visited.
local function reveal()
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  if vim.fn.foldclosed(lnum) == -1 then
    return
  end
  local v = visits[win]
  if not (v and v.buf == buf and not edited(v)) then
    v = { buf = buf, folds = {} }
  end
  open_for({ lnum }, function(start, stop, first, last)
    local known = false
    for _, f in ipairs(v.folds) do -- (one of the visit's, closed again with every fold: zM)
      known = known or (f.start == start and f.stop == stop)
    end
    if not known then
      v.folds[#v.folds + 1] = { start = start, stop = stop, first = first, last = last }
    end
  end)
  table.sort(v.folds, function(a, b)
    return a.stop - a.start > b.stop - b.start -- outermost first
  end)
  read(v)
  visits[win] = v
  watch(buf)
end

--- On every cursor move: a visited fold the cursor has left closes again,
--- innermost first, unless the text was edited meanwhile: the visit is
--- over then, and what it opened stays open. (A chain's fold, when the
--- cursor has left the chain: its folds are open together.)
local function leave()
  local win = vim.api.nvim_get_current_win()
  local v = visits[win]
  if not v then
    return
  end
  if vim.api.nvim_get_current_buf() ~= v.buf or edited(v) then
    visits[win] = nil
    return
  end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local kept = {}
  for i = #v.folds, 1, -1 do
    local f = v.folds[i]
    if lnum >= (f.first or f.start) and lnum <= (f.last or f.stop) then
      table.insert(kept, 1, f)
    else
      folds.close_exact(f.start, f.stop)
    end
  end
  v.folds = own(kept)
  if #v.folds == 0 then
    visits[win] = nil
  end
end

--- When the folds were built anew and what counted as closed was closed
--- again, a visited fold with it: the visit's folds are opened again,
--- outermost first, and no other fold. One that is no fold any more, or
--- that the cursor is not in (nor in its chain), is no longer of the
--- visit.
local function settle(win, v)
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local kept = {}
  for _, f in ipairs(v.folds) do
    local inside = lnum >= (f.first or f.start) and lnum <= (f.last or f.stop)
    if inside and folds.open_exact(f.start, f.stop) then
      kept[#kept + 1] = f
    end
  end
  v.folds = kept
  if #kept == 0 then
    visits[win] = nil
  end
end

--- Run a search motion (`n`, `N`, `*`, `#` ...) with the count typed, and
--- reveal where it lands. The key is Vim's own: `n` and `N` go the way of
--- the last search, and a pattern that is not found is Vim's error, said
--- as Vim says its own (raised from a mapping it would come with a
--- traceback). With the visit switched off it is the key and no more.
---@param key string as typed, or by its name
local function motion(key)
  local typed = vim.api.nvim_replace_termcodes(key, true, false, true)
  local ok, err = pcall(vim.cmd, ("normal! %d%s"):format(vim.v.count1, typed))
  if not ok then
    guard.say(err)
    return
  end
  if config.options.search.visit then
    leave() -- the fold the previous match was in, if this one left it
    reveal()
    followed() -- (here: the key was run by this function)
  elseif vim.list_contains(vim.opt.foldopen:get(), "search") then
    -- (the key was not typed here, and 'foldopen' acts on typed keys only)
    vim.cmd("silent! foldopen!")
  end
end

--- The same as a key runs it: a fault of the plugin's own in it is kept
--- and said once, and the key fails as a key of Vim's fails.
---@param key string as typed, or by its name
function M.motion(key)
  guard.key("the search key " .. key, motion, key)
end

--- Whether `search` was taken out of 'foldopen' here, to be given back.
local took_search = false

--- The buffers whose folds are being built anew with what is closed kept:
--- a visited fold is closed in that, and is opened again after it.
local restoring = {} ---@type table<integer, true>

--- A `/` or `?` search was typed and is carried out: its window is
--- awaited (`awaited`) until the search has jumped, which is after this
--- event, and what it has landed in is opened then (`reveal`), unless
--- the cursor's move has seen to it already.
local function await_search()
  -- (given up; or the motion of an operator, which is Vim's own: to
  -- an operator a closed fold is one thing)
  if vim.v.event.abort or vim.fn.state("o") ~= "" then
    return
  end
  local win = vim.api.nvim_get_current_win()
  local before = vim.api.nvim_win_get_cursor(win)
  awaited = win
  vim.schedule(guard.wrap("a typed search's jump followed", function() -- the jump happens after this event
    if awaited ~= win then
      return -- (followed already, when the cursor moved; or another window's search is awaited by now)
    end
    awaited = nil
    -- (a window come to since is not the search's: nothing is opened there)
    if win ~= vim.api.nvim_get_current_win() then
      return
    end
    local after = vim.api.nvim_win_get_cursor(win)
    if after[1] ~= before[1] or after[2] ~= before[2] then
      reveal() -- a search that found nothing moved nothing: no visit
    end
  end))
end

--- The cursor has moved: a visited fold it has left closes (`leave`);
--- and where a search has just jumped in the window, typed (`awaited`)
--- or by a key read (the reader's `jumped`), the jump is followed and
--- what it has landed in is opened (`reveal`).
local function after_move()
  leave()
  local win = vim.api.nvim_get_current_win()
  if awaited == win or jumped(win) then
    awaited = nil
    followed()
    reveal() -- the search has jumped
  end
end

--- A window is made: where the window left last (`from`) has a visit in
--- the buffer the new one shows, and the text is as it was then, the new
--- one has that visit too, with a list of the folds of its own.
local function copy_visit()
  local win, v = vim.api.nvim_get_current_win(), visits[from]
  if v and not edited(v) and vim.api.nvim_win_get_buf(win) == v.buf then
    visits[win] = { buf = v.buf, folds = vim.deepcopy(v.folds), count = v.count }
  end
end

--- A window is closing: the visit's folds in it are closed, innermost
--- first, as when the cursor leaves them, and the visit there is over.
local function close_visit(ev)
  local win = tonumber(ev.match)
  local v = visits[win]
  visits[win] = nil
  if v and not edited(v) and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == v.buf then
    guard.try("a visit's folds closed as their window closes", vim.api.nvim_win_call, win, function()
      for i = #v.folds, 1, -1 do
        folds.close_exact(v.folds[i].start, v.folds[i].stop)
      end
    end)
  end
end

--- The folds are built anew for a server's first answer: what counts as
--- closed is closed again, a visited fold with it, though the cursor is
--- in it. Before: a visited fold found closed was closed by hand, and is
--- the visit's no more (`own`). After: the visit's folds are opened
--- again (`settle`).
local function around_rebuild(ev)
  local buf, before = ev.data.buf, ev.match == "CreaseRebuilding"
  if not before and not restoring[buf] then
    return
  end
  restoring[buf] = before or nil
  for win, v in pairs(visits) do
    if v.buf == buf and not edited(v) and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
      vim.api.nvim_win_call(win, function()
        if before then
          v.folds = own(v.folds)
          if #v.folds == 0 then
            visits[win] = nil
          end
        else
          settle(win, v)
        end
      end)
    end
  end
end

--- The visit's part of the plugin's setup(): after the unfolding's.
---@param group integer the group of the visit's autocommands, cleared
---@param unfolding boolean whether a search's matches are unfolded
function M.setup(group, unfolding)
  if not config.options.search.visit then
    -- switched off: a search opens folds as 'foldopen' says again, and no
    -- fold counts as visited
    folds.visiting, folds.opening = unfolding and M.visiting or nil, nil
    for win in pairs(visits) do
      visits[win] = nil
    end
    awaited, from = nil, nil
    idle()
    -- (the keys are read still where somebody is to be told of a fold
    -- command; a jump read is followed by nobody)
    listen(unfolding or folds.fold_key or folds.fold_read)
    if took_search then
      vim.opt.foldopen:append("search")
      took_search = false
    end
    return
  end
  folds.visiting = M.visiting
  folds.opening = function(win)
    return awaited == win or jumped(win)
  end
  listen(true)
  if vim.list_contains(vim.opt.foldopen:get(), "search") then
    vim.opt.foldopen:remove("search")
    took_search = true
  end
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    pattern = { "/", "\\?" },
    callback = guard.wrap("a typed search's jump awaited", await_search),
  })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = group,
    callback = guard.wrap("a search's visit followed", after_move),
  })
  -- (the reader of keys is told that Vim is idle here and nowhere else:
  -- it forgets the key read before with the jump, crease.reader)
  vim.api.nvim_create_autocmd("SafeState", {
    group = group,
    callback = guard.wrap("the reader of keys told that Vim is idle", function()
      idle() -- (Vim waits for a key: no jump is under way)
    end),
  })
  vim.api.nvim_create_autocmd("WinLeave", {
    group = group,
    callback = guard.wrap("the window left last, noted for a visit", function()
      from = vim.api.nvim_get_current_win()
    end),
  })
  vim.api.nvim_create_autocmd("WinNew", {
    group = group,
    callback = guard.wrap("a visit taken along into a new window", copy_visit),
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = guard.wrap("a closing window's visit ended", close_visit),
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "CreaseRebuilding", "CreaseFolded" },
    callback = guard.wrap("a visit's folds kept over a rebuild", around_rebuild),
  })
end

M.visits, M.edited, M.take = visits, edited, take

return M
