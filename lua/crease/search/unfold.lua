-- A search's matches unfolded. While Vim highlights the matches of the
-- last search ('hlsearch', until `:nohlsearch`), every closed fold that
-- hides one is open, and the folds with none stay closed; when the
-- highlighting ends the window is folded as it was. Whichever way a
-- search begins, goes on or ends (typed, `n`, `*`, `:nohlsearch` typed
-- or in a mapping), Vim is idle after it and then draws: it is done
-- then, in one step, by holding what is highlighted against what the
-- step last did. A search that is still being typed is followed as well,
-- a moment after each key of it. And here is said which folds count as
-- closed though a search has them open, the visit's among them.
local M = {}

local config = require("crease.config")
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local finding = require("crease.search.matches")
local opening = require("crease.search.open")
local pattern = require("crease.search.pattern")
local reader = require("crease.reader")
local the_visit = require("crease.search.visit")
local matches, matches_typed = finding.matches, finding.matches_typed
local linked, open_for = opening.linked, opening.open_for
local visits, visit_edited, take_visit = the_visit.visits, the_visit.edited, the_visit.take

local marks = vim.api.nvim_create_namespace("crease_search_unfold")

---@class crease.search.Noted a fold that was closed without the search: the marks on its first and last line
---@field [1] integer
---@field [2] integer
---@field open true? the search has it open
---@field edited true? the text was changed in it while it was: it stays open, and is noted no more
---@field kept true? closed by a fold key while the search had it open, or had nothing to do with it: left closed by this search
---@field visit true? the visit had it open when a search was begun to be typed: it is the visit's again if that search is given up
---@field text string[]? its lines as they read when the fold was read (`read_folds`)
---@field first integer? the line it began on then
---@field last integer? the line it ended on then
---@field count integer? how many lines the buffer had then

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
    s.note[#s.note + 1], s.by[folds.key(f.start, f.stop)] = n, n
  end
end

--- The folds the search answers for are read: those it has open, and
--- those a fold key closed while it is highlighted. Of each its lines as
--- they are, with where they are and how many the buffer has (see
--- `marked_again`).
local function read_folds(s)
  local function read(n)
    if not n.text then
      local start, stop = span(s.buf, n)
      if start then
        n.first, n.last, n.count = start, stop, vim.api.nvim_buf_line_count(s.buf)
        n.text = vim.api.nvim_buf_get_lines(s.buf, start - 1, stop, false)
      end
    end
  end
  for _, n in ipairs(s.opened) do
    read(n)
  end
  for lines in pairs(s.kept) do
    if s.by[lines] then
      read(s.by[lines])
    end
  end
end

--- A fold the search answers for has lost its marks. Where its lines were
--- written anew (by a filter, by every line of the buffer set at once,
--- by one edit of the whole text: a formatter's ways) and read as they
--- did when the fold was read, that is no edit of the fold: its
--- marks are set again, and it is the search's still. Told by the
--- buffer having as many lines as it had then, and those lines reading
--- the same: lines that went are not lines written anew. (One edit of
--- the whole text has the buffer a line longer for a moment: the fold
--- is looked at again at the change after.) Where they read otherwise
--- the fold is given up.
---@param n crease.search.Noted
local function marked_again(buf, n)
  local text = n.text
  if not text or vim.api.nvim_buf_line_count(buf) ~= n.count then
    return
  end
  local now = vim.api.nvim_buf_get_lines(buf, n.first - 1, n.last, false)
  for i = 1, #text do
    if now[i] ~= text[i] then
      n.text = nil
      return
    end
  end
  vim.api.nvim_buf_del_extmark(buf, marks, n[1])
  vim.api.nvim_buf_del_extmark(buf, marks, n[2])
  n[1] = vim.api.nvim_buf_set_extmark(buf, marks, n.first - 1, 0, {})
  n[2] = vim.api.nvim_buf_set_extmark(buf, marks, n.last - 1, 0, {})
end

--- The buffers whose changes are listened to, for the folds a search has
--- open in them: one the text is changed in stays open (as a visited one
--- does: there the work is). Not one whose lines are written anew and
--- read as they did (`marked_again`).
local heard = {} ---@type table<integer, true>

local function hear(buf)
  if heard[buf] then
    return
  end
  heard[buf] = vim.api.nvim_buf_attach(buf, false, {
    on_lines = guard.wrap("a search's folds followed through a change", function(_, _, _, first, _, last)
      local shown_here = false
      for _, s in pairs(showing) do
        shown_here = shown_here or s.buf == buf
        for _, n in ipairs(s.buf == buf and s.opened or {}) do
          -- (rows first to last - 1 are the changed ones; where lines
          -- went and none came, the row they went from)
          local start, stop = span(buf, n)
          if not start then
            marked_again(buf, n)
          elseif first <= stop - 1 and math.max(last, first + 1) > start - 1 then
            n.edited = true
          end
        end
        -- (and those a fold key closed: kept closed by their marks)
        for lines in pairs(s.buf == buf and s.kept or {}) do
          local n = s.by[lines]
          if n and not span(buf, n) then
            marked_again(buf, n)
          end
        end
      end
      if not shown_here then
        heard[buf] = nil
        return true
      end
    end),
    on_detach = guard.wrap("a search's listener let go with its buffer", function()
      heard[buf] = nil
    end),
  }) or nil
end

--- Note the folds of a list afresh, those kept closed by hand kept so,
--- and those that were the visit's known still.
local function renote(s, list)
  local kept, visit = {}, {}
  for _, n in ipairs(s.note) do
    local start, stop = span(s.buf, n)
    if n.kept and start then
      kept[folds.key(start, stop)] = true
    end
    if n.visit and start then
      visit[folds.key(start, stop)] = true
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
      list[#list + 1], as[folds.key(start, stop)] = { start = start, stop = stop }, n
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
  if v and not visit_edited(v) and vim.api.nvim_win_get_buf(win) == v.buf then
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

--- A search typed and given up: the cursor is back where it was, and
--- the folds the visit had open for it there are the visit's again, a
--- fold before those in it. Each is opened where it is closed; and one
--- on whose first line no closed fold begins then is added to those
--- held open (`held`) and to those the search has open still (`kept`).
---@param of table<string, crease.Chain> the chains, by the lines of each of their folds
---@param cursor integer the cursor's line
local function back_to_the_visit(s, of, cursor, held, kept)
  local back = {} ---@type crease.search.Fold[]
  for _, n in ipairs(s.note) do
    local start, stop = span(s.buf, n)
    local chain = start and of[folds.key(start, stop)]
    local first, last = chain and chain.first or start, chain and chain.last or stop
    if n.visit and start and cursor >= first and cursor <= last then
      back[#back + 1] = { start = start, stop = stop, first = first, last = last, noted = n }
    end
  end
  table.sort(back, folds.by_start)
  for _, f in ipairs(back) do
    if folds.is_closed(f.start, f.stop) then
      vim.cmd(("silent! %dfoldopen"):format(f.start))
    end
    if vim.fn.foldclosed(f.start) ~= f.start then
      held[#held + 1] = { start = f.start, stop = f.stop, first = f.first, last = f.last }
      f.noted.open, kept[#kept + 1] = true, f.noted
    end
  end
end

--- Close again the noted folds the search has open in the current
--- window, the innermost first; not a fold the cursor is in, nor one of a
--- chain the cursor is in (its folds are open together), unless a search
--- being typed was given up: the cursor is back where it was then. Those
--- are returned, outermost first, and are the search's still; where the
--- search was given up, the folds the visit had open at the cursor are
--- opened again and returned in their place (`back_to_the_visit`). (One
--- that is closed already is as it was; one the text was changed in
--- stays open, and is noted no more.) Those closed are put into `shut`,
--- where given, by their lines.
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
  table.sort(list, folds.by_start)
  local of = (#list > 0 or s.given_up) and linked() or {}
  for i = #list, 1, -1 do
    local f = list[i]
    local chain = of[folds.key(f.start, f.stop)]
    local first, last = chain and chain.first or f.start, chain and chain.last or f.stop
    local at, to = vim.fn.foldclosed(f.start), vim.fn.foldclosedend(f.start)
    if at == f.start and to == f.stop then
      -- (closed by hand since)
    elseif at ~= -1 and (at < f.start or to > f.stop) then
      -- (in a fold closed by hand since: closed inside it, as it was)
      folds.close_all({ { start = f.start, stop = f.stop } })
    elseif cursor >= first and cursor <= last and not s.given_up then
      if folds.open_exact(f.start, f.stop) then
        table.insert(held, 1, { start = f.start, stop = f.stop, first = first, last = last })
        f.noted.open, kept[#kept + 1] = true, f.noted
      else
        -- (a fold no more, the folds having been built anew: noted no more)
        vim.api.nvim_buf_del_extmark(s.buf, marks, f.noted[1])
        vim.api.nvim_buf_del_extmark(s.buf, marks, f.noted[2])
      end
    elseif folds.close_exact(f.start, f.stop) then
      if shut then
        shut[folds.key(f.start, f.stop)] = true
      end
    else
      -- (a fold no more: noted no more)
      vim.api.nvim_buf_del_extmark(s.buf, marks, f.noted[1])
      vim.api.nvim_buf_del_extmark(s.buf, marks, f.noted[2])
    end
  end
  if s.given_up then
    back_to_the_visit(s, of, cursor, held, kept)
  end
  s.opened, s.given_up = kept, nil
  return held
end

--- The search is over for a window: it is folded as it was. With the
--- visit on, the folds the cursor is in are its from here: closed as it
--- leaves them.
local function over(win, s)
  showing[win] = nil
  if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == s.buf then
    vim.api.nvim_win_call(win, function()
      local held = put_back(s)
      if #held > 0 and config.options.search.visit then
        take_visit(win, s.buf, held)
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
    if start and closed[folds.key(start, stop)] then
      was[#was + 1] = { start = start, stop = stop, noted = n }
    end
  end
  table.sort(was, folds.by_start)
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

--- The buffer is back in the window it had left with a search's folds
--- put back (see `away`): the place the cursor had then, where the text
--- is as it was and the cursor is on the first line of the closed fold
--- round that place; none otherwise. What was kept of the leaving is
--- forgotten.
---@return integer[]?
local function place_away(win, buf)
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
  return place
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
  local place = place_away(win, buf)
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
  local visited = visit and visit.buf == buf and not visit_edited(visit) and visit.folds or {}
  if again or #visited > 0 or s.tick ~= vim.api.nvim_buf_get_changedtick(buf) then
    renote(s, folds.closed(win, true))
    for _, f in ipairs(vim.list_extend(held, visited)) do
      opened_for(s, folds.key(f.start, f.stop))
    end
    -- (taken over for a search that is only being typed: see `visit`)
    for _, f in ipairs(holds and {} or visited) do
      local n = s.by[folds.key(f.start, f.stop)]
      if n then
        n.visit = true
      end
    end
  end
  visits[win] = nil
  open_for(found, function(start, stop)
    local was = folds.key(start, stop)
    opened_for(s, was)
    opened = opened or not shut[was]
    shut[was] = nil
  end, s.pat == pat and s.kept or nil)
  s.key = key
  read_folds(s)
  if place and vim.fn.foldclosed(place[1]) == -1 then
    vim.api.nvim_win_set_cursor(win, place)
  end
  return opened or next(shut) ~= nil
end

--- The folds closed in fact in a window, by their lines, those hidden
--- in a closed one too: a key that closes a fold with the one round it
--- leaves the inner one where Vim does not say it is closed. (A fold
--- that only counts as closed is none of them: `folds.visiting` is put
--- aside while they are asked for.) None where they cannot be asked for.
---@return table<string, true>
local function closed_in_fact(win)
  local shut = {} ---@type table<string, true>
  local asked = folds.visiting
  folds.visiting = nil
  local ok, really = pcall(folds.closed, win, true)
  folds.visiting = asked
  for _, f in ipairs(ok and really or {}) do
    shut[folds.key(f.start, f.stop)] = true
  end
  return shut
end

--- A branch of a chain closed by the plugin's key takes the line it
--- shares with the branch before it, or gives one back: a fold the
--- search has open may be a line longer or shorter for it. It is the
--- fold of the chain a line off, where its own lines are a fold no
--- more (asked by opening them exactly: where they are a fold still, it
--- is left open): its marks are set on that fold's lines, and those are
--- handed back (its own lines, where it is as it was noted).
---@param n crease.search.Noted
---@param of table<string, crease.Chain> the chains, by the lines of each of their folds
---@return integer? start, integer? stop
local function a_line_off(s, n, of, start, stop)
  for _, by in
    ipairs(start and n.open and not of[folds.key(start, stop)] and { { 0, -1 }, { 1, 0 }, { -1, 0 }, { 0, 1 } } or {})
  do
    local first, last = start + by[1], stop + by[2]
    if of[folds.key(first, last)] then
      -- (its own lines are a fold no more: noted by the chain's from here)
      if not folds.open_exact(start, stop) then
        vim.api.nvim_buf_del_extmark(s.buf, marks, n[1])
        vim.api.nvim_buf_del_extmark(s.buf, marks, n[2])
        n[1] = vim.api.nvim_buf_set_extmark(s.buf, marks, first - 1, 0, {})
        n[2] = vim.api.nvim_buf_set_extmark(s.buf, marks, last - 1, 0, {})
        start, stop = first, last
      end
      break
    end
  end
  return start, stop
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
  local shut = closed_in_fact(win)
  for _, n in ipairs(s.note) do
    local start, stop = span(s.buf, n)
    start, stop = a_line_off(s, n, of, start, stop)
    if start then
      local lines = folds.key(start, stop)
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
    local lines = folds.key(f.start, f.stop)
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
  read_folds(s)
end

--- The keys after `z` that open or close a fold, or make or take away
--- one: the others (`zz`, `zt` ...) leave the folds as they are.
local fold_keys = {} ---@type table<string, true>
for key in ("oOcCaAvxXmMrRnNifFdDE"):gmatch(".") do
  fold_keys[key] = true
end

--- What the reader of keys is told of: a fold command read in a window,
--- and a search made there. Given their functions here, and handed below
--- to the reader of keys (crease.reader, by its `tell`).
local stir, made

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

reader.tell("the unfolding", stir, made)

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
  local pat = pattern.pattern(vim.fn.getcmdline(), kind, began)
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

--- A buffer's folds were built anew, what counted as closed closed
--- again: in every window that shows it the matches are looked for
--- again.
local function refolded(ev)
  for _, s in pairs(showing) do
    if s.buf == ev.data.buf then
      s.key = nil
    end
  end
end

--- A window is being left: it is the window left last (`left`). Where the
--- cursor was leaving its buffer a moment ago and the folds were put
--- back for it (`parted`): it was the window that was left, with its
--- buffer in it, and they are opened again (`stay`); or the buffer left
--- the window first, and its note is over.
local function window_leaving()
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
end

--- A window is made, split off another or made by a call: where the
--- window it is made from has a note for the buffer the new one shows,
--- the new one is given a note of its own like it (`noted_for`).
local function split_off()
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
end

--- The cursor is about to leave a buffer. Where the buffer leaves its
--- window with it, Vim keeps the folds as they are now and brings
--- them back with the buffer: so they are put back first, all of
--- them (`part`). Where it is only the window that is left, which is
--- said next, they are opened again as they were (`window_leaving`).
local function buffer_leaving(ev)
  local win = vim.api.nvim_get_current_win()
  local s = showing[win]
  if s and s.buf == ev.buf and vim.api.nvim_win_get_buf(win) == ev.buf then
    guard.try("a search's folds put back as the cursor leaves their buffer", part, win, s)
  end
end

--- A window is closing. Vim keeps its folds for its buffer as they are
--- at this moment, and brings them back with the buffer wherever it is
--- next shown; what is closed in it is also what is kept of the file. So
--- the search's folds are put back first, the cursor's too.
local function window_closing(ev)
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
end

--- A `/` or `?` command line is left. A search given up: the window is
--- to be as it was, the fold the cursor is back on with it (it is
--- noted, and put right at the next step). One carried out: it is a
--- search made (`made`).
local function typing_ended()
  local s = showing[vim.api.nvim_get_current_win()]
  if s and vim.v.event.abort then
    s.given_up = true
  elseif s then
    made(vim.api.nvim_get_current_win())
  end
end

--- A `/` or `?` command line has changed: the window is brought to
--- what is typed (`typed`), once for however many changes, a moment
--- after the change: when Vim has searched for what is typed and drawn
--- it. In the event itself, before or after Vim's own draw as the
--- Neovim has it, a fold changed is drawn a key late, or the draw asked
--- for leaves the matches unlit.
local function typing_changed()
  if not due then
    due = true
    vim.schedule(function()
      due = false
      guard.try("a search's matches unfolded as it is typed", typed)
    end)
  end
end

--- The unfolding's part of the plugin's setup(): before the visit's.
---@return boolean unfolding whether a search's matches are unfolded
function M.setup()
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
      callback = guard.wrap("a search's matches unfolded", unfold),
    })
    vim.api.nvim_create_autocmd("User", {
      group = shows,
      pattern = "CreaseFolded",
      callback = guard.wrap("a search's matches to be looked for again after a rebuild", refolded),
    })
    vim.api.nvim_create_autocmd("WinLeave", {
      group = shows,
      callback = guard.wrap("a search's folds as their window is left", window_leaving),
    })
    -- (a window made from another on the buffer has its folds, open as
    -- they are: the note of that one is its own too)
    vim.api.nvim_create_autocmd("WinNew", {
      group = shows,
      callback = guard.wrap("a search's folds as a window is split off", split_off),
    })
    -- (the search's folds put back before Vim keeps a window's folds as
    -- they are: as the cursor leaves a buffer, and as a window closes)
    vim.api.nvim_create_autocmd("BufLeave", {
      group = shows,
      callback = guard.wrap("a search's folds as the cursor leaves their buffer", buffer_leaving),
    })
    vim.api.nvim_create_autocmd("WinClosed", {
      group = shows,
      callback = guard.wrap("a search's folds as their window closes", window_closing),
    })
    -- (a search being typed: begun, left, changed)
    vim.api.nvim_create_autocmd("CmdlineEnter", {
      group = shows,
      pattern = { "/", "\\?" },
      callback = guard.wrap("a search begun to be typed", function()
        begun, began = true, vim.api.nvim_win_get_cursor(0)
      end),
    })
    vim.api.nvim_create_autocmd("CmdlineLeave", {
      group = shows,
      pattern = { "/", "\\?" },
      callback = guard.wrap("a typed search carried out or given up", typing_ended),
    })
    vim.api.nvim_create_autocmd("CmdlineChanged", {
      group = shows,
      pattern = { "/", "\\?" },
      callback = guard.wrap("a search being typed, to be followed in a moment", typing_changed),
    })
  else
    -- switched off: every window as it was
    for win, s in pairs(showing) do
      over(win, s)
    end
  end
  return unfolding
end

return M
