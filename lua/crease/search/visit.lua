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
local expr = require("crease.expr")
local folds = require("crease.folds")
local guard = require("crease.guard")
local state = require("crease.state")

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

local jumps = { n = true, N = true, ["*"] = true, ["#"] = true }

local after_g = { n = true, N = true, ["*"] = true, ["#"] = true, d = true, D = true }

--- (after `z`: the fold commands that open or close at the cursor, and
--- `zR`. Not `zv`: mappings of `n` end in it.)
local by_hand = { o = true, O = true, R = true, c = true, C = true, a = true, A = true }

local takes = { ["<C-W>"] = true } ---@type table<string, true> keys whose next key is theirs

for key in ("fFtTrmq@'`\"[]"):gmatch(".") do
  takes[key] = true
end

--- Told of a fold command read in a window (the key after `z`), for the
--- folds a highlighted search has to do with there. Set further down.
local stir ---@type fun(win: integer, key: string)?

--- Told of a key read in a window that makes a search of the word under
--- the cursor (`*`, `#`, `gd` and their like). Set further down.
local made ---@type fun(win: integer)?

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
    if made and after_g[k] and k ~= "n" and k ~= "N" then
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
    if by_hand[k] then
      visits[win] = nil -- (a visited fold opened or closed by hand stays as it is put)
    end
    if stir then
      stir(win, k)
    end
  elseif (was == "[" or was == "]") and (k == "s" or k == "S") then
    pending = win -- (to a misspelled word: Vim opens a fold for it as for a search)
  elseif was then
    return -- (what the key before acts on)
  elseif jumps[k] then
    pending = win
    if made and k ~= "n" and k ~= "N" then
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

--- The window left last: a window made from it (a split) is given its
--- folds as they are, the ones a visit has open among them.
local from ---@type integer?

--- The folds of a visit that are its own still, of a list outermost
--- first: one found closed was closed by hand, and the visit is over for
--- it and for the folds inside it.
local function own(list)
  for i, f in ipairs(list) do
    if vim.fn.foldclosed(f.start) == f.start and vim.fn.foldclosedend(f.start) == f.stop then
      return vim.list_slice(list, 1, i - 1)
    end
  end
  return list
end

--- The chains among the folds of the current window (state.chains), by
--- the lines of each of their folds ("start:stop").
---@return table<string, crease.Chain>
local function linked()
  local st, of = state.states[vim.api.nvim_get_current_buf()], {}
  if st and st.ranges and st.levels and expr.folds(vim.api.nvim_get_current_win()) then
    for _, chain in ipairs(state.chains(st)) do
      for _, f in ipairs(chain.folds) do
        of[f.start .. ":" .. f.stop] = chain
      end
    end
  end
  return of
end

--- Open the folds that matches on the lines open, in the current window:
--- the closed folds each line is in, one level at a time, so each is known
--- and can be put back exactly (opening all at once would leave inner
--- folds open behind a re-closed outer one). And where one of those is of
--- a chain (an if, its else ifs and its else, where a server folds them:
--- folds each of which ends on the line the next begins on), every fold
--- of that chain, whichever branch the match is in. A branch open beside
--- a closed one has the line they share handed to the closed one a
--- moment later, and both folds move; with every one of them open no
--- line changes hands, and closing them again is all it takes to put
--- them back. `each` is told of every fold as it is opened: its lines,
--- and for a chain's the lines of the chain.
--- A fold of `kept` (by its lines, "start:stop") is left closed, with
--- what is in it.
---@param lines integer[]
---@param each fun(start: integer, stop: integer, first: integer?, last: integer?)
---@param kept? table<string, true>
local function open_for(lines, each, kept)
  local of = linked()
  local hit = {} ---@type crease.Chain[] the chains a fold of which was opened
  local met = {} ---@type table<crease.Chain, true>
  --- (with `fold`: the closed folds round it, and it; none inside it)
  local function open(lnum, fold)
    for _ = 1, 20 do -- one nesting level at a time
      local start, stop = vim.fn.foldclosed(lnum), vim.fn.foldclosedend(lnum)
      if start == -1 or (fold and stop < fold.stop) or (kept and kept[start .. ":" .. stop]) then
        return
      end
      local chain = of[start .. ":" .. stop]
      if chain and not met[chain] then
        met[chain], hit[#hit + 1] = true, chain
      end
      each(start, stop, chain and chain.first, chain and chain.last)
      -- (not zo: in Visual mode that ends the selection the search made)
      vim.cmd(("silent! %dfoldopen"):format(lnum))
    end
  end
  for _, lnum in ipairs(lines) do
    open(lnum)
  end
  local n = 1
  while hit[n] do
    for _, fold in ipairs(hit[n].folds) do
      open(fold.start, fold)
    end
    n = n + 1
  end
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
    if inside and folds.close_exact(f.start, f.stop) then
      vim.cmd(("silent! %dfoldopen"):format(f.start))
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
    -- (an error message of Vim's stops what was typed ahead, a macro with
    -- it. vim.notify may have been given to something that does not.)
    vim.api.nvim_echo({ { (tostring(err):gsub("^.-Vim%(normal%):", "")) } }, true, { err = true })
    return
  end
  if config.options.search.visit then
    leave() -- the fold the previous match was in, if this one left it
    reveal()
    pending = nil -- (followed here: the key was run by this function)
  elseif vim.list_contains(vim.opt.foldopen:get(), "search") then
    -- (the key was not typed here, and 'foldopen' acts on typed keys only)
    vim.cmd("silent! foldopen!")
  end
end

--- Whether `search` was taken out of 'foldopen' here, to be given back.
local took_search = false

local keys = vim.api.nvim_create_namespace("crease_search_keys")

--- The buffers whose folds are being built anew with what is closed kept:
--- a visited fold is closed in that, and is opened again after it.
local restoring = {} ---@type table<integer, true>

--- Told by whoever unfolds a search's matches what the reader of keys is
--- to tell it of: a fold command read in a window, and a search made of
--- the word under the cursor.
---@param of_fold fun(win: integer, key: string)
---@param of_search fun(win: integer)
function M.tell(of_fold, of_search)
  stir, made = of_fold, of_search
end

--- The visit's part of the plugin's setup(): after the unfolding's.
---@param group integer the group of the search's autocommands, cleared
---@param unfolding boolean whether a search's matches are unfolded
function M.setup(group, unfolding)
  if not config.options.search.visit then
    -- switched off: a search opens folds as 'foldopen' says again, and no
    -- fold counts as visited
    folds.visiting, folds.opening = unfolding and M.visiting or nil, nil
    for win in pairs(visits) do
      visits[win] = nil
    end
    awaited, from, pending, before = nil, nil, nil, nil
    -- (the keys are read still where somebody is to be told of a fold
    -- command; a jump read is followed by nobody)
    vim.on_key((unfolding or folds.fold_key or folds.fold_read) and read or nil, keys)
    if took_search then
      vim.opt.foldopen:append("search")
      took_search = false
    end
    return
  end
  folds.visiting = M.visiting
  folds.opening = function(win)
    return awaited == win or pending == win
  end
  vim.on_key(read, keys)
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
      if awaited == win or pending == win then
        awaited, pending = nil, nil
        reveal() -- the search has jumped
      end
    end,
  })
  vim.api.nvim_create_autocmd("SafeState", {
    group = group,
    callback = function()
      pending, before = nil, nil -- (Vim waits for a key: no jump is under way)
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

M.visits, M.watch, M.linked, M.open_for = visits, watch, linked, open_for

return M
