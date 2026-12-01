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

-- A search's matches unfolded. While Vim highlights the matches of the
-- last search ('hlsearch', until `:nohlsearch`), every closed fold that
-- hides one is open, and the folds with none stay closed; when the
-- highlighting ends the window is folded as it was. Whichever way a
-- search begins, goes on or ends (typed, `n`, `*`, `:nohlsearch` typed
-- or in a mapping), Vim is idle after it and then draws: it is done
-- then, in one step, by holding what is highlighted against what the
-- step last did.

local marks = vim.api.nvim_create_namespace("crease_search_unfold")

---@class crease.search.Noted a fold that was closed without the search: the marks on its first and last line
---@field [1] integer
---@field [2] integer
---@field open true? the search has it open
---@field edited true? the text was changed in it while it was: it stays open, and is noted no more
---@field kept true? closed by a fold key while the search had it open, or had nothing to do with it: left closed by this search
---@field visit true? the visit had it open when a search was begun to be typed: it is the visit's again if that search is given up

---@class crease.search.Shown what was done in a window for the search highlighted
---@field buf integer
---@field key string? the pattern and the text it was done for; none: to be done again
---@field note crease.search.Noted[] the folds that were closed without the search
---@field by table<string, crease.search.Noted> those by their lines ("start:stop"), as they were when noted
---@field tick integer? the text they were noted in, by the buffer's count of changes
---@field opened crease.search.Noted[] those the search has open
---@field pat string? the pattern of the search
---@field kept table<string, true> the folds a fold key closed while this search was highlighted, by their lines when last noted
---@field stirred string? a fold command was read in the window (the key after `z`): what it did is to be looked at
---@field given_up true? a search typed in the window was given up: the cursor is back where it was, and no fold is kept open for it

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

--- Note the folds of a list for the window, in place of what was noted:
--- none of them open for the search yet.
local function note(s, list)
  if vim.api.nvim_buf_is_valid(s.buf) then
    for _, n in ipairs(s.note) do
      vim.api.nvim_buf_del_extmark(s.buf, marks, n[1])
      vim.api.nvim_buf_del_extmark(s.buf, marks, n[2])
    end
  end
  s.note, s.by, s.opened = {}, {}, {}
  s.tick = vim.api.nvim_buf_is_valid(s.buf) and vim.api.nvim_buf_get_changedtick(s.buf) or nil
  for _, f in ipairs(list) do
    local n = {
      vim.api.nvim_buf_set_extmark(s.buf, marks, f.start - 1, 0, {}),
      vim.api.nvim_buf_set_extmark(s.buf, marks, f.stop - 1, 0, {}),
    }
    s.note[#s.note + 1], s.by[f.start .. ":" .. f.stop] = n, n
  end
end

--- The buffers whose changes are listened to, for the folds a search has
--- open in them: one the text is changed in stays open (as a visited one
--- does: there the work is).
local heard = {} ---@type table<integer, true>

local function hear(buf)
  if heard[buf] then
    return
  end
  heard[buf] = vim.api.nvim_buf_attach(buf, false, {
    on_lines = function(_, _, _, first, _, last)
      local shown_here = false
      for _, s in pairs(showing) do
        shown_here = shown_here or s.buf == buf
        for _, n in ipairs(s.buf == buf and s.opened or {}) do
          -- (rows first to last - 1 are the changed ones; where lines
          -- went and none came, the row they went from)
          local start, stop = span(buf, n)
          if start and first <= stop - 1 and math.max(last, first + 1) > start - 1 then
            n.edited = true
          end
        end
      end
      if not shown_here then
        heard[buf] = nil
        return true
      end
    end,
    on_detach = function()
      heard[buf] = nil
    end,
  }) or nil
end

--- Note the folds of a list afresh, those kept closed by hand kept so,
--- and those that were the visit's known still.
local function renote(s, list)
  local kept, visit = {}, {}
  for _, n in ipairs(s.note) do
    local start, stop = span(s.buf, n)
    if n.kept and start then
      kept[start .. ":" .. stop] = true
    end
    if n.visit and start then
      visit[start .. ":" .. stop] = true
    end
  end
  note(s, list)
  s.kept = {}
  for lines in pairs(kept) do
    if s.by[lines] then
      s.by[lines].kept, s.kept[lines] = true, true
    end
  end
  for lines in pairs(visit) do
    if s.by[lines] then
      s.by[lines].visit = true
    end
  end
end

--- A noted fold is open for the search from here.
local function opened_for(s, lines)
  local n = s.by[lines]
  if n and not n.open then
    n.open = true
    s.opened[#s.opened + 1] = n
  end
end

--- The window left last: one made from it (a split) on the same buffer
--- has its folds as they are, those a search has open among them.
local left ---@type integer?

--- A window whose buffer the cursor was leaving, put back for it: what
--- the search had open there and was closed, a fold before those in it.
--- Until it is known whether the buffer left the window with the cursor.
local parted ---@type { win: integer, s: crease.search.Shown, was: { start: integer, noted: crease.search.Noted }[], key: string? }?

--- The note of a window for another one made from it: the same folds,
--- with marks of its own; open for the search, edited in and kept closed
--- as there. It is brought to the search at the next idle moment.
---@return crease.search.Shown
local function noted_for(s)
  local copy = { buf = s.buf, note = {}, by = {}, opened = {}, kept = {}, pat = s.pat }
  local list, as = {}, {} ---@type { start: integer, stop: integer }[], table<string, crease.search.Noted>
  for _, n in ipairs(s.note) do
    local start, stop = span(s.buf, n)
    if start then
      list[#list + 1], as[start .. ":" .. stop] = { start = start, stop = stop }, n
    end
  end
  note(copy, list)
  for lines, n in pairs(as) do
    local c = copy.by[lines]
    c.edited = n.edited
    if n.open then
      opened_for(copy, lines)
    end
    if n.kept then
      c.kept, copy.kept[lines] = true, true
    end
  end
  return copy
end

--- The folds that count as closed in the window though they are open:
--- those of the visit, if the text is unchanged since, and those the
--- search highlighted has open (they are kept that way). A noted fold
--- that is closed counts by being closed.
---@return { start: integer, stop: integer }[]
function M.visiting(win)
  local out = {}
  local v = visits[win]
  if v and not v.edited and vim.api.nvim_win_get_buf(win) == v.buf then
    vim.list_extend(out, v.folds)
  end
  local s = showing[win]
  if s and vim.api.nvim_win_get_buf(win) == s.buf then
    for _, n in ipairs(s.opened) do
      local start, stop = span(s.buf, n)
      if start then
        out[#out + 1] = { start = start, stop = stop }
      end
    end
  end
  return out
end

--- The lines the command below is at, one after another.
local lines ---@type { [integer]: integer, over: string? }?

local listed ---@type fun()

--- Called by the command that lists a search's lines, on each of them.
--- (Through the guard: the command says nothing of an error raised at a
--- line.)
function M.matched()
  guard.try("a search's lines listed", listed)
end

listed = function()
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

--- The lines of a pattern by Vim's search() from line to line. For a
--- pattern being typed: a `:global` while a search is typed leaves its
--- matches unlit, and a pattern that is typed has nothing of its own
--- beside the options (a pattern of none is the last one, with what it
--- has). And before the command below, with `whole`: search() gives a
--- pattern up when its time is over, and the command has no time to keep
--- to.
---@param whole? boolean no bound on the time all the lines take together: only on each search
---@return integer[]? none where they are more than `search.limit`, or take too long
local function matches_typed(pat, whole)
  local limit, till = config.options.search.limit, whole and math.huge or vim.uv.hrtime() + 3e8
  local over = pat == "" and vim.fn.getreg("/") or pat
  over = (over:find("\\n") or over:find("\\_")) ~= nil
  local found, view = {}, vim.fn.winsaveview() ---@type integer[]?, table
  local lnum, last = 1, vim.api.nvim_buf_line_count(0)
  while found and lnum <= last do
    vim.api.nvim_win_set_cursor(0, { lnum, 0 })
    local asked = vim.uv.hrtime()
    local ok, at = pcall(vim.fn.search, pat, "cnW", 0, 100)
    if not ok or at == 0 then
      -- (none further on; or Vim gave the search up, its time being over
      -- or the pattern too much for it: the lines so far are not all of
      -- them then)
      if (ok and vim.uv.hrtime() - asked >= 9e7) or (not ok and #found > 0) then
        found = nil
      end
      break
    end
    found[#found + 1] = at
    if over then
      vim.api.nvim_win_set_cursor(0, { at, 0 })
      for l = at + 1, math.min(vim.fn.searchpos(pat, "cenW", 0, 100)[1], at + 200) do
        found[#found + 1] = l
      end
    end
    lnum = at + 1
    if (limit > 0 and #found > limit) or vim.uv.hrtime() > till then
      found = nil
    end
  end
  vim.fn.winrestview(view)
  return found
end

--- The lines of the current window's buffer that hold a match of the
--- pattern highlighted, as Vim's own search finds them: `:global` with
--- no pattern is the last one used, with its case and its magic as Vim
--- has them (after `*` no 'smartcase', after `:s` the substitute's).
---@return integer[]
---@return integer[]? none where they are more than `search.limit`
local function matches(pat)
  local limit = config.options.search.limit
  -- (First by search(), which says in time that a pattern is on more
  -- lines than may be unfolded, or that Vim cannot get through it: a
  -- pattern that takes the engine for ever on one line would hold the
  -- editor in the command below, at every change of the text.)
  if not matches_typed(pat, true) then
    return nil
  end
  local found = { over = (pat:find("\\n") or pat:find("\\_")) and pat or nil }
  lines = found
  local view = vim.fn.winsaveview()
  -- (The command makes a call for every line it finds, and a letter is
  -- on most lines of a long file: so it is given the file a stretch of
  -- lines at a time, and no more of it once the lines are more than may
  -- be unfolded. With folding switched off meanwhile: a stretch that
  -- ends in a closed fold is taken to that fold's end, and one that
  -- begins in it from its beginning. Switched on again, every fold is as
  -- it was.)
  local last = vim.api.nvim_buf_line_count(0)
  local stretch = limit > 0 and limit + 1 or last
  local first = 1
  local folding = vim.wo.foldenable
  if folding then
    vim.cmd("noautocmd setlocal nofoldenable")
  end
  -- (whatever becomes of the command, an interrupt too: folding is on
  -- again after it, and the window where it was)
  local ok, err = pcall(function()
    while first <= last and (limit == 0 or #found <= limit) do
      vim.cmd(
        ("silent! keepjumps keeppatterns %d,%dglobal//lua require('crease.search').matched()"):format(
          first,
          math.min(first + stretch - 1, last)
        )
      )
      first = first + stretch
    end
  end)
  if folding then
    vim.cmd("noautocmd setlocal foldenable")
  end
  vim.fn.winrestview(view)
  lines = nil
  if not ok then
    error(err, 0)
  end
  return (limit == 0 or #found <= limit) and found or nil
end

--- Close again the noted folds the search has open in the current
--- window, the innermost first; not a fold the cursor is in, nor one of a
--- chain the cursor is in (its folds are open together), unless a search
--- being typed was given up: the cursor is back where it was then. Those
--- are returned, outermost first, and are the search's still. (One that is
--- closed already is as it was; one the text was changed in stays open,
--- and is noted no more.) Those closed are put into `shut`, where given,
--- by their lines.
---@param shut? table<string, true>
---@return crease.search.Fold[]
local function put_back(s, shut)
  local cursor, held, kept = vim.api.nvim_win_get_cursor(0)[1], {}, {}
  local list = {} ---@type { start: integer, stop: integer, noted: crease.search.Noted }[]
  for _, n in ipairs(vim.api.nvim_buf_is_valid(s.buf) and s.opened or {}) do
    local start, stop = span(s.buf, n)
    n.open = nil
    if n.edited then
      -- (noted no more: it is open, and nobody's)
      vim.api.nvim_buf_del_extmark(s.buf, marks, n[1])
      vim.api.nvim_buf_del_extmark(s.buf, marks, n[2])
    elseif start then
      list[#list + 1] = { start = start, stop = stop, noted = n }
    end
  end
  table.sort(list, function(a, b)
    if a.start ~= b.start then
      return a.start < b.start
    end
    return a.stop > b.stop
  end)
  local of = (#list > 0 or s.given_up) and linked() or {}
  for i = #list, 1, -1 do
    local f = list[i]
    local chain = of[f.start .. ":" .. f.stop]
    local first, last = chain and chain.first or f.start, chain and chain.last or f.stop
    local at, to = vim.fn.foldclosed(f.start), vim.fn.foldclosedend(f.start)
    if at == f.start and to == f.stop then
      -- (closed by hand since)
    elseif at ~= -1 and (at < f.start or to > f.stop) then
      -- (in a fold closed by hand since: closed inside it, as it was)
      folds.close_all({ { start = f.start, stop = f.stop } })
    elseif cursor >= first and cursor <= last and not s.given_up then
      if folds.close_exact(f.start, f.stop) then
        vim.cmd(("silent! %dfoldopen"):format(f.start))
        table.insert(held, 1, { start = f.start, stop = f.stop, first = first, last = last })
        f.noted.open, kept[#kept + 1] = true, f.noted
      else
        -- (a fold no more, the folds having been built anew: noted no more)
        vim.api.nvim_buf_del_extmark(s.buf, marks, f.noted[1])
        vim.api.nvim_buf_del_extmark(s.buf, marks, f.noted[2])
      end
    elseif folds.close_exact(f.start, f.stop) then
      if shut then
        shut[f.start .. ":" .. f.stop] = true
      end
    else
      -- (a fold no more: noted no more)
      vim.api.nvim_buf_del_extmark(s.buf, marks, f.noted[1])
      vim.api.nvim_buf_del_extmark(s.buf, marks, f.noted[2])
    end
  end
  if s.given_up then
    -- A search typed and given up: the cursor is back where it was, and
    -- the folds the visit had open for it there are the visit's again,
    -- a fold before those in it.
    local back = {} ---@type crease.search.Fold[]
    for _, n in ipairs(s.note) do
      local start, stop = span(s.buf, n)
      local chain = start and of[start .. ":" .. stop]
      local first, last = chain and chain.first or start, chain and chain.last or stop
      if n.visit and start and cursor >= first and cursor <= last then
        back[#back + 1] = { start = start, stop = stop, first = first, last = last, noted = n }
      end
    end
    table.sort(back, function(a, b)
      if a.start ~= b.start then
        return a.start < b.start
      end
      return a.stop > b.stop
    end)
    for _, f in ipairs(back) do
      if vim.fn.foldclosed(f.start) == f.start and vim.fn.foldclosedend(f.start) == f.stop then
        vim.cmd(("silent! %dfoldopen"):format(f.start))
      end
      if vim.fn.foldclosed(f.start) ~= f.start then
        held[#held + 1] = { start = f.start, stop = f.stop, first = f.first, last = f.last }
        f.noted.open, kept[#kept + 1] = true, f.noted
      end
    end
  end
  s.opened, s.given_up = kept, nil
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

--- By window and buffer: where the cursor was when the buffer left the
--- window with a search's folds put back, and in what text. Back in the
--- window with the folds closed, the cursor is found on the first line
--- of the fold round that place; it is put where it was when the fold is
--- open again.
local away = {} ---@type table<integer, table<integer, { tick: integer, at: integer[] }>>

--- The cursor is leaving the buffer of the current window: every fold
--- the search has open there is closed again, the cursor's too, and the
--- window is the search's no more for now.
local function part(win, s)
  if parted then
    note(parted.s, {})
  end
  local had = vim.list_slice(s.opened) ---@type crease.search.Noted[]
  s.given_up = true
  local closed = {} ---@type table<string, true>
  away[win] = away[win] or {}
  away[win][s.buf] = { tick = vim.api.nvim_buf_get_changedtick(s.buf), at = vim.api.nvim_win_get_cursor(win) }
  local key = s.key
  s.key = nil -- (should the closing fail part-way, the next step puts the window right)
  put_back(s, closed)
  showing[win] = nil
  local was = {}
  for _, n in ipairs(had) do
    local start, stop = span(s.buf, n)
    if start and closed[start .. ":" .. stop] then
      was[#was + 1] = { start = start, stop = stop, noted = n }
    end
  end
  table.sort(was, function(a, b)
    if a.start ~= b.start then
      return a.start < b.start
    end
    return a.stop > b.stop
  end)
  parted = { win = win, s = s, was = was, key = key }
end

--- It was the window that was left, with its buffer in it: the folds
--- closed for the leaving are open again, and the search's as they were.
local function stay()
  local p = assert(parted)
  parted = nil
  if away[p.win] then
    away[p.win][p.s.buf] = nil
  end
  -- (the window's again first: whatever goes wrong after, the next step
  -- has a note to put right)
  showing[p.win], p.s.key = p.s, nil
  for _, f in ipairs(p.was) do
    vim.cmd(("silent! %dfoldopen"):format(f.start))
    f.noted.open = true
    p.s.opened[#p.s.opened + 1] = f.noted
  end
  p.s.key = p.key
end

--- By window: the search that unfolds nothing there, its matches being on
--- more lines than `search.limit`. It is the visit's.
local over_limit = {} ---@type table<integer, string>

--- What a window is brought to a pattern for, once: the pattern, the text
--- it is looked for in, and the options that say what matches it.
---@return string
local function keyed(pat)
  return table.concat({
    pat,
    vim.api.nvim_buf_get_changedtick(0),
    tostring(vim.o.ignorecase),
    tostring(vim.o.smartcase),
  }, "\n")
end

--- Bring the current window to a search: the folds that hide a match of
--- it open, the others as they are noted. `key` is what it is done for,
--- and it is done once for a key; `find` gives the lines of the matches,
--- or none where they are too many. With `again`, what is closed is noted
--- afresh: what was closed by hand since is of the note too. Says whether
--- a fold is other than it was.
---@param pat string the pattern: what a fold key closed is left closed where it is that of the search carried out
---@param key string
---@param find fun(): integer[]?
---@param again boolean
---@param holds boolean a search carried out: where it unfolds nothing, the folds the cursor is in are held for the visit. (The cursor of one being typed is only shown there.)
---@return boolean
local function show(pat, key, find, again, holds)
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local s = showing[win]
  if s and s.buf ~= buf then
    showing[win] = nil -- (another buffer in the window: what was open there stays)
    note(s, {})
    s = nil
  end
  if (s and s.key == key) or over_limit[win] == buf .. " " .. key or not vim.wo[win].foldenable then
    return false
  end
  -- (the buffer back in the window it had left: see `away`)
  local was = away[win] and away[win][buf]
  local place ---@type integer[]?
  if was then
    away[win][buf] = nil
    local first = vim.fn.foldclosed(was.at[1])
    if
      was.tick == vim.api.nvim_buf_get_changedtick(buf)
      and first ~= -1
      and first == vim.api.nvim_win_get_cursor(win)[1]
    then
      place = was.at
    end
  end
  local found = find()
  if not found then
    over_limit[win] = buf .. " " .. key
    if s then
      s.given_up = not holds or s.given_up
      over(win, s)
    end
    return s ~= nil
  end
  over_limit[win] = nil
  -- as it was without the search (but for the folds the cursor is in)
  local shut, opened, held = {}, false, {}
  if s then
    held = put_back(s, shut)
  else
    s = { buf = buf, note = {}, by = {}, opened = {}, kept = {} }
    showing[win] = s
    hear(buf)
  end
  -- (a fold the visit has open is noted with the closed ones, as one
  -- that counts as closed, and is the search's from here)
  local visit = visits[win]
  local visited = visit and visit.buf == buf and not visit.edited and visit.folds or {}
  if again or #visited > 0 or s.tick ~= vim.api.nvim_buf_get_changedtick(buf) then
    renote(s, folds.closed(win, true))
    for _, f in ipairs(vim.list_extend(held, visited)) do
      opened_for(s, f.start .. ":" .. f.stop)
    end
    -- (taken over for a search that is only being typed: see `visit`)
    for _, f in ipairs(holds and {} or visited) do
      local n = s.by[f.start .. ":" .. f.stop]
      if n then
        n.visit = true
      end
    end
  end
  visits[win] = nil
  open_for(found, function(start, stop)
    local was = start .. ":" .. stop
    opened_for(s, was)
    opened = opened or not shut[was]
    shut[was] = nil
  end, s.pat == pat and s.kept or nil)
  s.key = key
  if place and vim.fn.foldclosed(place[1]) == -1 then
    vim.api.nvim_win_set_cursor(win, place)
  end
  return opened or next(shut) ~= nil
end

--- After a fold command read in the window, when Vim is idle: what it
--- did to the folds the search has to do with stays as it is put. One
--- the search had open and that is closed now is left closed by this
--- search, and so is one closed that was no fold of the note; one that
--- was noted as closed and is open now is noted no more. (After `zR`
--- nothing is: every fold is open by hand.)
local function by_hand(win, s)
  local key = s.stirred
  s.stirred = nil
  if key == "R" then
    note(s, {})
    s.kept = {}
    return
  end
  local of = linked()
  local was, kept = {}, {} ---@type table<string, true>, table<string, true>
  local open = {} ---@type table<string, crease.search.Fold> what the search has open still
  -- (the folds closed in fact, those hidden in a closed one too: a key
  -- that closes a fold with the one round it leaves the inner one where
  -- Vim does not say it is closed)
  local shut = {} ---@type table<string, true>
  local asked = folds.visiting
  folds.visiting = nil
  local ok, really = pcall(folds.closed, win, true)
  folds.visiting = asked
  for _, f in ipairs(ok and really or {}) do
    shut[f.start .. ":" .. f.stop] = true
  end

  for _, n in ipairs(s.note) do
    local start, stop = span(s.buf, n)
    -- A branch of a chain closed by the plugin's key takes the line it
    -- shares with the branch before it, or gives one back: a fold the
    -- search has open may be a line longer or shorter for it. It is the
    -- fold of the chain a line off, where its own lines are a fold no more.
    for _, by in
      ipairs(start and n.open and not of[start .. ":" .. stop] and { { 0, -1 }, { 1, 0 }, { -1, 0 }, { 0, 1 } } or {})
    do
      local first, last = start + by[1], stop + by[2]
      if of[first .. ":" .. last] then
        if folds.close_exact(start, stop) then
          vim.cmd(("silent! %dfoldopen"):format(start)) -- (a fold still: as it was)
        else
          vim.api.nvim_buf_del_extmark(s.buf, marks, n[1])
          vim.api.nvim_buf_del_extmark(s.buf, marks, n[2])
          n[1] = vim.api.nvim_buf_set_extmark(s.buf, marks, first - 1, 0, {})
          n[2] = vim.api.nvim_buf_set_extmark(s.buf, marks, last - 1, 0, {})
          start, stop = first, last
        end
        break
      end
    end
    if start then
      local lines = start .. ":" .. stop
      was[lines] = true
      if n.open and shut[lines] then
        kept[lines] = true
      elseif n.open then
        open[lines] = { start = start, stop = stop }
      elseif n.kept then
        -- (kept closed, if it is of the folds noted below: closed still,
        -- or open for a visit. One opened by hand is not of them.)
        kept[lines] = true
      end
    end
  end
  local list, listed = folds.closed(win, true), {}
  for _, f in ipairs(list) do
    local lines = f.start .. ":" .. f.stop
    listed[lines] = true
    kept[lines] = kept[lines] or not was[lines] or nil
  end
  -- (one the search has open inside a fold that was closed round it is
  -- not found closed, nor counted: it is noted all the same)
  for lines, f in pairs(open) do
    if not listed[lines] then
      list[#list + 1] = f
    end
  end
  note(s, list)
  s.kept = {}
  for lines in pairs(open) do
    opened_for(s, lines)
  end
  for lines in pairs(kept) do
    if s.by[lines] then
      s.by[lines].kept, s.kept[lines] = true, true
    end
  end
end

--- The keys after `z` that open or close a fold, or make or take away
--- one: the others (`zz`, `zt` ...) leave the folds as they are.
local fold_keys = {} ---@type table<string, true>
for key in ("oOcCaAvxXmMrRnNifFdDE"):gmatch(".") do
  fold_keys[key] = true
end

stir = function(win, key)
  if showing[win] and fold_keys[key] then
    showing[win].stirred = key
  end
end

--- A search is made in the window: it is another search though its
--- pattern reads as the one before it (after `*` Vim does not hold a
--- pattern to 'smartcase', and a typed one it does), and the window is
--- brought to it anew.
made = function(win)
  if showing[win] then
    showing[win].key = nil
  end
end

--- When Vim is idle: the current window brought to what is highlighted.
local function unfold()
  if parted then
    -- (the buffer left its window with the cursor: its note is over)
    note(parted.s, {})
    parted = nil
  end
  local mode = vim.api.nvim_get_mode().mode
  if (mode ~= "n" and not mode:find("^[vV\22]")) or vim.fn.getcmdwintype() ~= "" then
    return -- (text is typed, or a command line: Vim's own until it is done)
  end
  local pat = shown()
  if not pat then
    for win, s in pairs(showing) do
      over(win, s)
    end
    over_limit, away = {}, {}
    return
  end
  local win = vim.api.nvim_get_current_win()
  local s = showing[win]
  if s and s.buf == vim.api.nvim_get_current_buf() then
    if s.pat ~= pat then
      -- (another search carried out: what was closed by hand is as any
      -- closed fold to it. One that is only being typed opens it too,
      -- and given up leaves it to the search there was.)
      for _, n in ipairs(s.note) do
        n.kept = nil
      end
      s.pat, s.kept = pat, {}
    end
    if s.stirred then
      by_hand(win, s)
    end
  end
  show(pat, keyed(pat), function()
    return matches(pat)
  end, true, true)
  -- (given up was for this step: a search given up with nothing typed
  -- left nothing to put back, and the end of the search that is
  -- highlighted still is as any end)
  s = showing[win]
  if s then
    s.given_up = nil
    for _, n in ipairs(s.note) do
      n.visit = nil
    end
  end
end

-- The pattern in a search being typed, as Vim finds it: a line typed
-- after `/` is a pattern as far as the next `/` that is no part of it,
-- and what follows says where the cursor goes. These are Vim's own steps
-- (its skip_regexp), by the byte: none of the bytes looked for is part of
-- a character of several.

local classes = {} ---@type string[] the names a `[:name:]` may have, with what ends one
for name in
  ("alnum alpha backspace blank cntrl digit escape fname graph ident keyword lower print punct return space tab upper xdigit"):gmatch(
    "%a+"
  )
do
  classes[#classes + 1] = name .. ":]"
end

--- Past a `[:name:]`, a `[=x=]` or a `[.x.]` inside a `[]`, from its `[`:
--- the byte after it, or nothing where it is none of them.
---@return integer?
local function past_class(text, p)
  local kind = text:sub(p + 1, p + 1)
  if kind == ":" then
    for _, name in ipairs(classes) do
      if text:sub(p + 2, p + 1 + #name) == name then
        return p + 2 + #name
      end
    end
  elseif (kind == "=" or kind == ".") and p + 2 <= #text then
    -- (one character, with what is composed onto it)
    local len = #vim.fn.strcharpart(text:sub(p + 2), 0, 1, true)
    if text:sub(p + 2 + len, p + 3 + len) == kind .. "]" then
      return p + len + 4
    end
  end
end

--- Past the inside of a `[]`, from the byte after its `[`: to the `]`
--- that ends it, or past the end of the text where none does.
---@return integer
local function past_collection(text, p)
  local function at(i)
    return text:sub(i, i)
  end
  if at(p) == "^" then
    p = p + 1
  end
  if at(p) == "]" or at(p) == "-" then
    p = p + 1
  end
  while p <= #text and at(p) ~= "]" do
    local c, after = at(p), at(p + 1)
    if c == "-" then
      p = p + 1
      if p <= #text and at(p) ~= "]" then
        p = p + 1
      end
    elseif c == "\\" and after ~= "" and ("]^-n\\"):find(after, 1, true) then
      -- (the other characters a backslash goes before end nothing either way)
      p = p + 2
    elseif c == "[" then
      p = past_class(text, p) or p + 1
    else
      p = p + 1
    end
  end
  return p
end

--- The pattern a text begins with, up to the separator: the pattern
--- (in a `?` search a `\?` is a `?`), how magic it is at its end (1 `\V`,
--- 2 `\M`, 3 `\m`, 4 `\v`), and what follows the separator, if there is
--- one.
---@return string pattern, integer level, string? rest
local function cut(text, delim)
  local level, p = vim.o.magic and 3 or 2, 1
  while p <= #text do
    local c, after = text:sub(p, p), text:sub(p + 1, p + 1)
    if c == delim then
      return text:sub(1, p - 1), level, text:sub(p + 1)
    elseif (c == "[" and level >= 3) or (c == "\\" and after == "[" and level <= 2) then
      p = past_collection(text, p + 1)
    elseif c == "\\" and after ~= "" then
      if delim == "?" and after == "?" then
        text = text:sub(1, p - 1) .. text:sub(p + 1)
      else
        p = p + 1
      end
      local now = text:sub(p, p)
      level = now == "v" and 4 or now == "V" and 1 or level
    end
    p = p + 1
  end
  return text, level, nil
end

--- The pattern Vim searches for as a line typed after `/` or `?` stands,
--- and lights the matches of: the line up to the separator that ends the
--- pattern. "" is the last pattern (the line begins with the separator).
--- Nothing where Vim lights nothing: no line yet, or a pattern that ends
--- in a bar that is a bar, which matches everywhere.
---@param line string
---@param delim "/"|"?"
---@param from? integer[] where the search begins, line and column as a cursor's: where the cursor is, if not given
---@return string?
function M.pattern(line, delim, from)
  local pat, level, rest = cut(line, delim)
  local len = #line
  while len >= 2 and line:sub(len - 1, len - 1) == "\\" and ("mMvVcCZ"):find(line:sub(len, len), 1, true) do
    len = len - 2
  end
  local bar = len > 1 and line:sub(len, len) == "|" and (line:sub(len - 1, len - 1) == "\\") == (level == 3)
  if len == 0 or (bar and level >= 3) then
    return nil
  end
  -- After the separator comes where the cursor is to go, and after that
  -- a `;` and another search may: it is made from where this one was
  -- found, and its pattern is the one lit then. So this one is looked
  -- for as Vim looks for it: from where the search began, its own way
  -- (`?` is backwards), a match the search begins on not being the next,
  -- and round the end of the file only with 'wrapscan'.
  local view ---@type table? the window as it was, where the cursor was moved to look
  while rest do
    local offset = rest:match("^[esb]?[%+%-]?%d*")
    local again = rest:sub(#offset + 2, #offset + 2)
    if rest:sub(#offset + 1, #offset + 1) ~= ";" or (again ~= "/" and again ~= "?") then
      break
    end
    if not view then
      view = vim.fn.winsaveview()
      if from then
        -- (lines may have gone since: then from where the cursor is)
        pcall(vim.api.nvim_win_set_cursor, 0, from)
      end
    end
    local flags = (delim == "?" and "b" or "") .. (vim.o.wrapscan and "w" or "W")
    local ok, at = pcall(vim.fn.search, pat, flags, 0, 100)
    if not ok or at == 0 then
      break -- (not found: Vim goes no further)
    end
    local after
    after, level, rest = cut(rest:sub(#offset + 3), again)
    pat, delim = after ~= "" and after or pat, again
  end
  if view then
    vim.fn.winrestview(view)
  end
  return pat
end

--- Whether a `/` or `?` command line was begun and nothing typed into it
--- yet: at its first key what is closed is noted afresh, as for a search
--- carried out (a fold may have been closed since the last one).
local begun = false

--- Where the cursor was when that command line was begun: the search is
--- made from there, whatever match the cursor is shown at meanwhile.
local began ---@type integer[]?

--- A moment after a `/` or `?` command line has changed: the current
--- window brought to what Vim lights for it as it stands, and drawn. (With
--- 'incsearch' and 'hlsearch' Vim lights every match of what is typed so
--- far. Not for a search an operator waits for: to an operator a closed
--- fold is one thing.)
local function typed()
  local kind = vim.fn.getcmdtype()
  if vim.api.nvim_get_mode().mode ~= "c" or (kind ~= "/" and kind ~= "?") then
    return -- (left meanwhile)
  elseif not (vim.o.incsearch and vim.o.hlsearch) or vim.fn.state("o") ~= "" then
    return
  end
  local pat = M.pattern(vim.fn.getcmdline(), kind, began)
  local last = pat == "" and vim.fn.getreg("/") or pat
  local changed
  if not last or last == "" then
    -- nothing is lit: what a search had open is put back
    changed = showing[vim.api.nvim_get_current_win()] ~= nil
      and show("", "", function()
        return {}
      end, false, false)
  else
    changed = show(last, keyed(last), function()
      return matches_typed(pat)
    end, begun, false)
    begun = false
  end
  if changed then
    vim.cmd("redraw") -- (Vim lights the matches again after it)
  end
end

--- Whether the step above is due: asked for, and not yet taken.
local due = false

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
  folds.handled = unfolding and stir or nil
  -- (the limit may be another now: every window is brought to its search
  -- again)
  over_limit = {}
  for _, s in pairs(showing) do
    s.key = nil
  end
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
    -- (a window made from another on the buffer has its folds, open as
    -- they are: the note of that one is its own too)
    vim.api.nvim_create_autocmd("WinLeave", {
      group = shows,
      callback = function()
        left = vim.api.nvim_get_current_win()
        if parted and parted.win == left then
          if vim.api.nvim_win_get_buf(left) == parted.s.buf then
            guard.try("a search's folds opened again in a window that is left", stay)
          else
            -- (the buffer left the window first, in the same command: no
            -- idle moment came between, and its note is over)
            note(parted.s, {})
            parted = nil
          end
        end
      end,
    })
    vim.api.nvim_create_autocmd("WinNew", {
      group = shows,
      callback = function()
        -- (the window it is made from: the one before it, or the one left
        -- last, or, a call having made it and said so before either, any
        -- on its buffer that has a note)
        local win = vim.api.nvim_get_current_win()
        local buf = vim.api.nvim_win_get_buf(win)
        local s ---@type crease.search.Shown?
        for _, from in ipairs({ vim.fn.win_getid(vim.fn.winnr("#")), left or 0 }) do
          s = s or (from ~= win and showing[from] and showing[from].buf == buf and showing[from] or nil)
        end
        for from, other in pairs(s and {} or showing) do
          s = s or (from ~= win and other.buf == buf and other or nil)
        end
        if s and not showing[win] then
          guard.try("a search's matches unfolded, in a window split off", function()
            showing[win] = noted_for(s)
          end)
        end
      end,
    })
    -- (The cursor is about to leave a buffer. Where the buffer leaves its
    -- window with it, Vim keeps the folds as they are now and brings
    -- them back with the buffer: so they are put back first, all of
    -- them. Where it is only the window that is left, which is said next,
    -- they are opened again as they were.)
    vim.api.nvim_create_autocmd("BufLeave", {
      group = shows,
      callback = function(ev)
        local win = vim.api.nvim_get_current_win()
        local s = showing[win]
        if s and s.buf == ev.buf and vim.api.nvim_win_get_buf(win) == ev.buf then
          guard.try("a search's folds put back as the cursor leaves their buffer", part, win, s)
        end
      end,
    })
    -- (A window is closing. Vim keeps its folds for its buffer as they are
    -- at this moment, and brings them back with the buffer wherever it is
    -- next shown; what is closed in it is also what is kept of the file. So
    -- the search's folds are put back first, the cursor's too.)
    vim.api.nvim_create_autocmd("WinClosed", {
      group = shows,
      callback = function(ev)
        local win = tonumber(ev.match)
        local s = showing[win]
        over_limit[win], away[win] = nil, nil
        if s then
          showing[win] = nil
          if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == s.buf then
            guard.try("a search's folds put back as their window closes", vim.api.nvim_win_call, win, function()
              local held = put_back(s)
              for i = #held, 1, -1 do
                folds.close_exact(held[i].start, held[i].stop)
              end
            end)
          end
          note(s, {})
        end
      end,
    })
    vim.api.nvim_create_autocmd("CmdlineEnter", {
      group = shows,
      pattern = { "/", "\\?" },
      callback = function()
        begun, began = true, vim.api.nvim_win_get_cursor(0)
      end,
    })
    -- (a search given up: the window is to be as it was, the fold the
    -- cursor is back on with it)
    vim.api.nvim_create_autocmd("CmdlineLeave", {
      group = shows,
      pattern = { "/", "\\?" },
      callback = function()
        local s = showing[vim.api.nvim_get_current_win()]
        if s and vim.v.event.abort then
          s.given_up = true
        elseif s then
          made(vim.api.nvim_get_current_win())
        end
      end,
    })
    -- (a moment after the change: when Vim has searched for what is
    -- typed and drawn it. In the event itself, before or after Vim's own
    -- draw as the Neovim has it, a fold changed is drawn a key late, or
    -- the draw asked for leaves the matches unlit)
    vim.api.nvim_create_autocmd("CmdlineChanged", {
      group = shows,
      pattern = { "/", "\\?" },
      callback = function()
        if not due then
          due = true
          vim.schedule(function()
            due = false
            guard.try("a search's matches unfolded as it is typed", typed)
          end)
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

return M
