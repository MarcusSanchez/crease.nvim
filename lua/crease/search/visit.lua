-- A search doesn't unfold what it passes through.
--
-- Vim's 'foldopen' includes "search", so every match a search lands on
-- opens its fold for good; a few `n` presses leave the file unfolded.
-- Here a search motion that lands inside a closed fold opens that fold
-- only while the cursor is in it: step out and it closes again, unless
-- the text inside was edited meanwhile. Folds the search merely passed
-- over never open at all.
local M = {}

local config = require("crease.config")
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local open_for = require("crease.search.open").open_for

---@class crease.search.Fold a fold a search has open
---@field start integer
---@field stop integer
---@field first integer? the lines it is kept open for, where they are more than its own: its chain's
---@field last integer?

---@class crease.search.Visit the folds a search motion opened in a window
---@field buf integer
---@field folds crease.search.Fold[] outermost first, as opened
---@field edited boolean? the text was changed since they were opened: the visit is over

local visits = {} ---@type table<integer, crease.search.Visit>

--- The buffers whose lines are listened to, for the visits in them. (A
--- change is not told by the buffer's count of changes: a write raises
--- that too, and a write is no edit.)
local watched = {} ---@type table<integer, true>

local function edited(buf)
  for _, v in pairs(visits) do
    if v.buf == buf then
      v.edited = true
    end
  end
end

local function watch(buf)
  if watched[buf] then
    return
  end
  watched[buf] = vim.api.nvim_buf_attach(buf, false, {
    on_lines = function()
      edited(buf)
      watched[buf] = nil
      return true -- (listened to again at the next visit)
    end,
    on_reload = function()
      edited(buf)
    end,
    on_detach = function()
      edited(buf)
      watched[buf] = nil
    end,
  }) or nil
end

--- The window a search was just typed in (`/`, `?`), until the fold it
--- lands in has been opened: that is done when the search has jumped,
--- which is after its command line is left. It is done as soon as the
--- cursor is said to have moved: before the screen is drawn, when Vim
--- would stretch a Visual selection that ends in a closed fold to the
--- fold's end.
local awaited ---@type integer?

--- The window a key that jumps by a search was just read in (`n`, `*`,
--- `gd` ...: Vim's own, typed or at the end of somebody's mapping), until
--- its jump is followed: at the cursor's next move, as a typed search's.
--- No key is mapped for it.
local pending ---@type integer?

--- The key read before, where it says what the next one is: `g` and `z`
--- begin a command of two keys, and after `f`, `r`, `m`, `q` and their
--- like the next key is no command but what they act on.
local before ---@type string?

--- Whether a key that jumps by a search was read in the window, and its
--- jump is still to be followed.
local function jumped(win)
  return pending == win
end

--- The jump read is followed, or is not to be.
local function followed()
  pending = nil
end

--- Vim waits for a key: no jump is under way, and no key read says what
--- the next one is.
local function idle()
  pending, before = nil, nil
end

local jumps = { n = true, N = true, ["*"] = true, ["#"] = true }

local after_g = { n = true, N = true, ["*"] = true, ["#"] = true, d = true, D = true }

--- (after `z`: the fold commands that open or close at the cursor, and
--- `zR`. Not `zv`: mappings of `n` end in it.)
local by_hand = { o = true, O = true, R = true, c = true, C = true, a = true, A = true }

local takes = { ["<C-W>"] = true } ---@type table<string, true> keys whose next key is theirs
for key in ("fFtTrmq@'`\"[]"):gmatch(".") do
  takes[key] = true
end

--- Who is told of the keys read, in the order they first asked to be
--- (M.tell): of a fold command read in a window (`fold`: the key after
--- `z`), and of a key read in a window that makes a search of the word
--- under the cursor (`search`: `*`, `#`, `gd` and their like).
local told = {} ---@type { fold: (fun(win: integer, key: string))?, search: (fun(win: integer))? }[]
local askers = {} ---@type table<string, integer> where each asker stands among them, by its name

--- Told by whoever is to hear of the keys read what to tell it of: a
--- fold command read in a window, a search made of the word under the
--- cursor, or both. Whoever asks again under its name is told in place
--- of what it gave before; each is told in the order of its first asking.
---@param who string a name for the asker
---@param of_fold? fun(win: integer, key: string)
---@param of_search? fun(win: integer)
function M.tell(who, of_fold, of_search)
  askers[who] = askers[who] or #told + 1
  told[askers[who]] = { fold = of_fold, search = of_search }
end

--- A fold command is read in a window: a visited fold opened or closed
--- by hand stays as it is put.
---@param key string the key after `z`
local function over_by_hand(win, key)
  if by_hand[key] then
    visits[win] = nil
  end
end

-- (told before the unfolding, which asks after this file is loaded: the
-- visit is over for the window by the time the unfolding looks)
M.tell("the visit", over_by_hand)

--- A search of the word under the cursor is made in a window: whoever
--- asked to be is told.
local function made(win)
  for _, to in ipairs(told) do
    if to.search then
      to.search(win)
    end
  end
end

--- The functions a script calls a function of Vim's by.
local calls = { [vim.call] = true, [vim.api.nvim_call_function] = true }

--- Whether the key being read is one a script has asked for (getchar):
--- Vim carries no command out for it. A plugin that shows what may
--- follow a key takes the `z` for itself, asks for the next key and
--- hands both on to Vim: the two come again then, as Vim's. Told by who
--- reads a key that was typed: where a script asks, its call of a
--- function of Vim's is the next thing up from Neovim's own giving out
--- of keys; where Vim reads there is nothing, and where a script runs a
--- command (`:normal`) that command is, with keys nobody typed.
---@param typed string
local function asked_for(typed)
  if not typed or typed == "" then
    return false
  end
  for level = 3, 6 do
    local info = debug.getinfo(level, "f")
    if not info then
      return false
    elseif info.func == vim._on_key then
      -- (but keys a script has Vim carry out at once, taken as typed:
      -- `vim.fn.feedkeys(keys, "xt")`, by the name it is called by)
      local up = debug.getinfo(level + 1, "fn")
      return up ~= nil and calls[up.func] == true and up.name ~= "feedkeys"
    end
  end
  return false
end

--- Every key as it is read, before it is run.
---@param key string the key as it will be carried out
---@param typed string what was typed for it, where a mapping stands between
local function read(key, typed)
  local mode = vim.api.nvim_get_mode().mode
  local visual = mode:find("^[vV\22]") ~= nil
  if mode ~= "n" and not visual then
    before = nil -- (an operator is pending, or text is being typed: Vim's own)
    return
  end
  local win, k, was = vim.api.nvim_get_current_win(), vim.fn.keytrans(key), before
  before = nil
  if pending and k ~= "z" and was ~= "z" then
    pending = nil -- (the jump was not followed by a move of the cursor: nothing is awaited)
  end
  if asked_for(typed) then
    return -- (it is what a key before it took, or nobody's: it begins no command)
  end
  if was == "g" then
    pending = after_g[k] and win or pending
    if after_g[k] and k ~= "n" and k ~= "N" then
      made(win)
    end
  elseif was == "z" then
    if folds.fold_key and mode == "n" then
      -- (a watcher that raises is taken away by Neovim, for good)
      guard.try("a fold command of Vim's, read", folds.fold_key, win, k)
    end
    if folds.fold_read and mode == "n" then
      guard.try("a fold command of Vim's, read", folds.fold_read, win, k)
    end
    for _, to in ipairs(told) do
      if to.fold then
        to.fold(win, k)
      end
    end
  elseif (was == "[" or was == "]") and (k == "s" or k == "S") then
    pending = win -- (to a misspelled word: Vim opens a fold for it as for a search)
  elseif was then
    return -- (what the key before acts on)
  elseif jumps[k] then
    pending = win
    if k ~= "n" and k ~= "N" then
      made(win)
    end
  elseif k == "g" or k == "z" or takes[k] or (visual and (k == "i" or k == "a")) then
    before = k
  elseif takes[vim.fn.keytrans(typed or "")] then
    -- (the key is somebody's mapping of one that takes the next: what it
    -- reads for itself is its own, as the key's is)
    before = vim.fn.keytrans(typed)
  end
end

local keys = vim.api.nvim_create_namespace("crease_search_keys")

--- Have every key read from here on, or none.
---@param on any
local function listen(on)
  vim.on_key(on and read or nil, keys)
end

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
  if not (v and v.buf == buf and not v.edited) then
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
  if vim.api.nvim_get_current_buf() ~= v.buf or v.edited then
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
function M.motion(key)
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

--- Whether `search` was taken out of 'foldopen' here, to be given back.
local took_search = false

--- The buffers whose folds are being built anew with what is closed kept:
--- a visited fold is closed in that, and is opened again after it.
local restoring = {} ---@type table<integer, true>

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
    callback = function()
      -- (given up; or the motion of an operator, which is Vim's own: to
      -- an operator a closed fold is one thing)
      if vim.v.event.abort or vim.fn.state("o") ~= "" then
        return
      end
      local before = vim.api.nvim_win_get_cursor(0)
      awaited = vim.api.nvim_get_current_win()
      vim.schedule(function() -- the jump happens after this event
        if not awaited then
          return -- (followed already, when the cursor moved)
        end
        awaited = nil
        local after = vim.api.nvim_win_get_cursor(0)
        if after[1] ~= before[1] or after[2] ~= before[2] then
          reveal() -- a search that found nothing moved nothing: no visit
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = group,
    callback = function()
      leave()
      local win = vim.api.nvim_get_current_win()
      if awaited == win or jumped(win) then
        awaited = nil
        followed()
        reveal() -- the search has jumped
      end
    end,
  })
  vim.api.nvim_create_autocmd("SafeState", {
    group = group,
    callback = function()
      idle() -- (Vim waits for a key: no jump is under way)
    end,
  })
  vim.api.nvim_create_autocmd("WinLeave", {
    group = group,
    callback = function()
      from = vim.api.nvim_get_current_win()
    end,
  })
  vim.api.nvim_create_autocmd("WinNew", {
    group = group,
    callback = function()
      local win, v = vim.api.nvim_get_current_win(), visits[from]
      if v and not v.edited and vim.api.nvim_win_get_buf(win) == v.buf then
        visits[win] = { buf = v.buf, folds = vim.deepcopy(v.folds) }
      end
    end,
  })
  -- (the visit's folds as well: closed as their window closes, innermost
  -- first, as when the cursor leaves them)
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      local win = tonumber(ev.match)
      local v = visits[win]
      visits[win] = nil
      if v and not v.edited and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == v.buf then
        guard.try("a visit's folds closed as their window closes", vim.api.nvim_win_call, win, function()
          for i = #v.folds, 1, -1 do
            folds.close_exact(v.folds[i].start, v.folds[i].stop)
          end
        end)
      end
    end,
  })
  -- The folds are built anew for a server's first answer: what counts as
  -- closed is closed again, a visited fold with it, though the cursor is
  -- in it. Before: a visited fold found closed was closed by hand. After:
  -- the visit's folds are opened again.
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "CreaseRebuilding", "CreaseFolded" },
    callback = function(ev)
      local buf, before = ev.data.buf, ev.match == "CreaseRebuilding"
      if not before and not restoring[buf] then
        return
      end
      restoring[buf] = before or nil
      for win, v in pairs(visits) do
        if
          v.buf == buf
          and not v.edited
          and vim.api.nvim_win_is_valid(win)
          and vim.api.nvim_win_get_buf(win) == buf
        then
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
    end,
  })
end

M.visits, M.watch = visits, watch

return M
