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
  if was == "g" then
    pending = after_g[k] and win or pending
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
  elseif (was == "[" or was == "]") and (k == "s" or k == "S") then
    pending = win -- (to a misspelled word: Vim opens a fold for it as for a search)
  elseif was then
    return -- (what the key before acts on)
  elseif jumps[k] then
    pending = win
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
---@param lines integer[]
---@param each fun(start: integer, stop: integer, first: integer?, last: integer?)
local function open_for(lines, each)
  local of = linked()
  local hit = {} ---@type crease.Chain[] the chains a fold of which was opened
  local met = {} ---@type table<crease.Chain, true>
  --- (with `fold`: the closed folds round it, and it; none inside it)
  local function open(lnum, fold)
    for _ = 1, 20 do -- one nesting level at a time
      local start, stop = vim.fn.foldclosed(lnum), vim.fn.foldclosedend(lnum)
      if start == -1 or (fold and stop < fold.stop) then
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

-- A search's matches unfolded. While Vim highlights the matches of the
-- last search ('hlsearch', until `:nohlsearch`), every closed fold that
-- hides one is open, and the folds with none stay closed; when the
-- highlighting ends the window is folded as it was. Whichever way a
-- search begins, goes on or ends (typed, `n`, `*`, `:nohlsearch` typed
-- or in a mapping), Vim is idle after it and then draws: it is done
-- then, in one step, by holding what is highlighted against what the
-- step last did.

local marks = vim.api.nvim_create_namespace("crease_search_unfold")

---@class crease.search.Shown what was done in a window for the search highlighted
---@field buf integer
---@field key string? the pattern and the text it was done for; none: to be done again
---@field note integer[][] the folds that were closed without the search, each by the marks on its first and last line

local showing = {} ---@type table<integer, crease.search.Shown>

--- The pattern whose matches Vim highlights, if it highlights any.
---@return string?
local function shown()
  -- (`v:hlsearch` is 0 with 'hlsearch' off too)
  if vim.v.hlsearch == 1 then
    local pat = vim.fn.getreg("/")
    return pat ~= "" and pat or nil
  end
end

--- The lines of a noted fold as they are now, where both its marks stand.
---@return integer?, integer?
local function span(buf, noted)
  local first = vim.api.nvim_buf_get_extmark_by_id(buf, marks, noted[1], {})
  local last = vim.api.nvim_buf_get_extmark_by_id(buf, marks, noted[2], {})
  if first[1] and last[1] and last[1] > first[1] then
    return first[1] + 1, last[1] + 1
  end
end

--- The noted folds of a window as lines, a fold before those inside it.
---@return { start: integer, stop: integer }[]
local function noted(s)
  local out = {}
  for _, n in ipairs(vim.api.nvim_buf_is_valid(s.buf) and s.note or {}) do
    local start, stop = span(s.buf, n)
    if start then
      out[#out + 1] = { start = start, stop = stop }
    end
  end
  table.sort(out, function(a, b)
    if a.start ~= b.start then
      return a.start < b.start
    end
    return a.stop > b.stop
  end)
  return out
end

--- Note the folds of a list for the window, in place of what was noted.
local function note(s, list)
  if vim.api.nvim_buf_is_valid(s.buf) then
    for _, n in ipairs(s.note) do
      vim.api.nvim_buf_del_extmark(s.buf, marks, n[1])
      vim.api.nvim_buf_del_extmark(s.buf, marks, n[2])
    end
  end
  s.note = {}
  for _, f in ipairs(list) do
    s.note[#s.note + 1] = {
      vim.api.nvim_buf_set_extmark(s.buf, marks, f.start - 1, 0, {}),
      vim.api.nvim_buf_set_extmark(s.buf, marks, f.stop - 1, 0, {}),
    }
  end
end

--- The folds that count as closed in the window though they are open:
--- those of the visit, if the text is unchanged since, and those noted
--- for the search highlighted (they are kept that way).
---@return { start: integer, stop: integer }[]
function M.visiting(win)
  local out = {}
  local v = visits[win]
  if v and not v.edited and vim.api.nvim_win_get_buf(win) == v.buf then
    vim.list_extend(out, v.folds)
  end
  local s = showing[win]
  if s and vim.api.nvim_win_get_buf(win) == s.buf then
    vim.list_extend(out, noted(s))
  end
  return out
end

--- The lines the command below is at, one after another.
local lines ---@type { [integer]: integer, over: string? }?

--- Called by the command that lists a search's lines, on each of them.
function M.matched()
  if not lines then
    return
  end
  local lnum = vim.fn.line(".")
  lines[#lines + 1] = lnum
  if lines.over then
    -- (a match that goes on over lines: to its last line)
    local last = vim.fn.searchpos(lines.over, "cenW")[1]
    for l = lnum + 1, math.min(last, lnum + 200) do
      lines[#lines + 1] = l
    end
  end
end

--- The lines of the current window's buffer that hold a match of the
--- pattern highlighted, as Vim's own search finds them: `:global` with
--- no pattern is the last one used, with its case and its magic as Vim
--- has them (after `*` no 'smartcase', after `:s` the substitute's).
---@return integer[]
local function matches(pat)
  local found = { over = (pat:find("\\n") or pat:find("\\_")) and pat or nil }
  lines = found
  local view = vim.fn.winsaveview()
  vim.cmd("silent! keepjumps keeppatterns global//lua require('crease.search').matched()")
  vim.fn.winrestview(view)
  lines = nil
  return found
end

--- Close again what is noted for the current window, the innermost
--- first; not a fold the cursor is in, nor one of a chain the cursor is
--- in (its folds are open together). Those are returned, outermost
--- first. (A noted fold that is closed is as it was.)
---@return crease.search.Fold[]
local function put_back(s)
  local cursor, held = vim.api.nvim_win_get_cursor(0)[1], {}
  local of = linked()
  local list = noted(s)
  for i = #list, 1, -1 do
    local f = list[i]
    local chain = of[f.start .. ":" .. f.stop]
    local first, last = chain and chain.first or f.start, chain and chain.last or f.stop
    -- (never opened, or closed by hand since)
    local closed = vim.fn.foldclosed(f.start) == f.start and vim.fn.foldclosedend(f.start) == f.stop
    if not closed and cursor >= first and cursor <= last then
      table.insert(held, 1, { start = f.start, stop = f.stop, first = first, last = last })
    elseif not closed then
      folds.close_exact(f.start, f.stop)
    end
  end
  return held
end

--- The search is over for a window: it is folded as it was. The folds
--- the cursor is in are the visit's from here: closed as it leaves them.
local function over(win, s)
  showing[win] = nil
  if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == s.buf then
    vim.api.nvim_win_call(win, function()
      local held = put_back(s)
      if #held > 0 and config.options.search.visit then
        visits[win] = { buf = s.buf, folds = held }
        watch(s.buf)
      end
    end)
  end
  note(s, {})
end

--- When Vim is idle: the current window brought to what is highlighted.
local function unfold()
  local mode = vim.api.nvim_get_mode().mode
  if (mode ~= "n" and not mode:find("^[vV\22]")) or vim.fn.getcmdwintype() ~= "" then
    return -- (text is typed, or a command line: Vim's own until it is done)
  end
  local pat = shown()
  if not pat then
    for win, s in pairs(showing) do
      over(win, s)
    end
    return
  end
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local s = showing[win]
  if s and s.buf ~= buf then
    showing[win] = nil -- (another buffer in the window: what was open there stays)
    note(s, {})
    s = nil
  end
  local key = pat .. "\n" .. vim.api.nvim_buf_get_changedtick(buf)
  if s and s.key == key then
    return
  end
  if not vim.wo[win].foldenable then
    return
  end
  -- as it was without the search (but for the folds the cursor is in),
  -- noted afresh: what was closed by hand since is of the note too
  if s then
    put_back(s)
  else
    s = { buf = buf, note = {} }
    showing[win] = s
  end
  note(s, folds.closed(win, true))
  -- (a fold the visit had open is noted, and the search's from here)
  visits[win] = nil
  open_for(matches(pat), function() end)
  s.key = key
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

function M.setup()
  local group = vim.api.nvim_create_augroup("crease_search", { clear = true })
  -- a search's matches unfolded, by its own switch
  local unfolding = config.options.search.unfold
  local shows = vim.api.nvim_create_augroup("crease_search_unfold", { clear = true })
  if unfolding then
    vim.api.nvim_create_autocmd("SafeState", {
      group = shows,
      callback = function()
        guard.try("a search's matches unfolded", unfold)
      end,
    })
    -- (the folds built anew, what counted as closed closed again: the
    -- matches are looked for again)
    vim.api.nvim_create_autocmd("User", {
      group = shows,
      pattern = "CreaseFolded",
      callback = function(ev)
        for _, s in pairs(showing) do
          if s.buf == ev.data.buf then
            s.key = nil
          end
        end
      end,
    })
    vim.api.nvim_create_autocmd("WinClosed", {
      group = shows,
      callback = function(ev)
        local s = showing[tonumber(ev.match)]
        if s then
          showing[tonumber(ev.match)] = nil
          note(s, {})
        end
      end,
    })
  else
    -- switched off: every window as it was
    for win, s in pairs(showing) do
      over(win, s)
    end
  end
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
    vim.on_key((folds.fold_key or folds.fold_read) and read or nil, keys)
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
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      visits[tonumber(ev.match)] = nil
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

return M
