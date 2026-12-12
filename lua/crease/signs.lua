-- A closed fold hides the signs of its lines: a diagnostic in a folded
-- function shows nothing in the sign column. Here the sign of the worst
-- diagnostic in what a closed fold hides is placed on the fold's first
-- line, as Neovim's diagnostics show it on the diagnostic's own line. It
-- is copied from the sign Neovim placed there, so it is the user's sign
-- and follows the user's settings: no sign where signs are off.
--
-- A fold is closed in a window, and may be open in another on the same
-- file: a window's signs are in a namespace given to that window alone,
-- where Neovim can do that. They are put right when Vim is idle (a fold
-- closed or opened, a scroll: only the folds a window shows have one)
-- and when a diagnostic changes; each fold's by itself, so that a sign
-- which stands is the very mark it was.
local M = {}
local api = vim.api
local diagnostics = require("crease.line.diagnostics")
local expr = require("crease.ranges.expr")
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local sources_of = diagnostics.sources_of

--- Neovim's signs for diagnostics, the worst kind first.
local kinds = { DiagnosticSignError = 1, DiagnosticSignWarn = 2, DiagnosticSignInfo = 3, DiagnosticSignHint = 4 }

--- The namespace of each window that has had a sign, and those of the
--- windows that are no more, for the next one that wants one.
local spaces = {} ---@type table<integer, integer>
local free = {} ---@type integer[]
local made = 0

---@class crease.signs.Sign a sign placed on a closed fold's first line
---@field last integer the fold's last line then
---@field id integer the mark
---@field from { [1]: integer, [2]: integer, [3]: string } Neovim's sign it was copied from: namespace, id, and how it looked

---@class crease.signs.Shown what a window has signs for
---@field buf integer the buffer it shows
---@field of string that buffer, how often its diagnostics have changed, which of its sources are switched on, and of which Neovim shows a sign
---@field signs table<integer, crease.signs.Sign> by the first line of the fold
---@field none table<string, true> the closed folds seen to hide no sign, each "first:last"
---@field tick integer? the buffer's changedtick when those were seen

local shown = {} ---@type table<integer, crease.signs.Shown>

--- The windows whose status column is to be drawn once more shortly.
local again = {} ---@type table<integer, true>

--- A window's signs have changed. A status column of the user's own
--- ('statuscolumn') may keep a buffer's signs for a moment and not ask
--- for them at every draw (some do, for some tens of milliseconds): a
--- draw that comes within that moment has the signs of before, and
--- nothing draws the line again. So such a column is drawn once more
--- when the moment is over. Neovim's own column needs none of it.
local function drawn_late(win)
  if again[win] or vim.wo[win].statuscolumn == "" then
    return
  end
  again[win] = true
  local once_more = guard.wrap("a status column drawn once more for a sign", function()
    again[win] = nil
    if api.nvim_win_is_valid(win) then
      pcall(api.nvim__redraw, { win = win, statuscolumn = true })
    end
  end)
  vim.defer_fn(once_more, 80)
end

--- By buffer: how often its diagnostics have changed. (The sources that
--- have a diagnostic in it are kept by crease.line.diagnostics, for the
--- fold line and for the sign.)
local changes = {} ---@type table<integer, integer>

--- A window is no more: its signs go, and its namespace is for another.
local function release(win)
  local id, was = spaces[win], shown[win]
  if id then
    if was and api.nvim_buf_is_valid(was.buf) then
      api.nvim_buf_clear_namespace(was.buf, id, 0, -1)
    end
    pcall(api.nvim__ns_set, id, { wins = {} })
    free[#free + 1] = id
  end
  spaces[win], shown[win] = nil, nil
end

--- A window's namespace: its own, or one a closed window had, or a new
--- one, given to the window alone. (A Neovim that cannot do that has the
--- sign in every window on the file.)
local function space(win)
  local id = spaces[win]
  if not id then
    -- (a window may have gone with no word of it)
    for other in pairs(spaces) do
      if not api.nvim_win_is_valid(other) then
        release(other)
      end
    end
    id = table.remove(free)
    if not id then
      made = made + 1
      id = api.nvim_create_namespace("crease_signs_" .. made)
    end
    spaces[win] = id
    pcall(api.nvim__ns_set, id, { wins = { win } })
  end
  return id
end

--- The folds a window shows closed, each `{ first, last }`, from its top
--- line to its bottom one.
local function in_sight(win)
  local list = {}
  local function rows()
    local line, bottom = vim.fn.line("w0"), vim.fn.line("w$")
    while line <= bottom do
      local first = vim.fn.foldclosed(line)
      if first == -1 then
        line = line + 1
      else
        local last = vim.fn.foldclosedend(line)
        list[#list + 1] = { first, last }
        line = last + 1
      end
    end
  end
  if win == api.nvim_get_current_win() then
    rows()
  else
    api.nvim_win_call(win, rows)
  end
  return list
end

--- How a sign looks, for telling whether it is the same still: Neovim
--- places its signs anew with no word of it (a setting changed), and the
--- new ones may have the ids of the old.
local function look(details)
  return table.concat({
    tostring(details.sign_text),
    tostring(details.sign_hl_group),
    tostring(details.number_hl_group),
    tostring(details.priority),
  }, " ")
end

--- The sign a closed fold's line is to have: of Neovim's signs in the
--- lines after the fold's first, the worst kind's, unless the first line
--- has one of its own as bad. Returns its details, where it is (namespace
--- and id) with how it looks, and the priority of the first line's own
--- lesser one.
---@param mine integer[] the sources that have a diagnostic in the buffer
local function hidden(buf, mine, first, last)
  local own, found
  for _, source in ipairs(mine) do
    local signed = vim.diagnostic.get_namespace(source).user_data.sign_ns
    local marks = signed
        and api.nvim_buf_get_extmarks(buf, signed, { first - 1, 0 }, { last - 1, -1 }, { details = true })
      or {}
    for _, mark in ipairs(marks) do
      local details = mark[4]
      -- (a kind the user has given no sign draws nothing, here as there)
      if details.sign_text or details.number_hl_group then
        local kind = kinds[details.sign_hl_group] or 5
        if mark[2] == first - 1 then
          if not own or kind < own[1] then
            own = { kind, details.priority or 0 }
          end
        elseif not found or kind < found[1] then
          found = { kind, details, signed, mark[1] }
        end
      end
    end
  end
  if found and not (own and own[1] <= found[1]) then
    return found[2], { found[3], found[4], look(found[2]) }, own and own[2]
  end
end

--- Whether Neovim's sign that one of ours was copied from is there
--- still, in a line the fold hides, looking as it did.
---@param sign crease.signs.Sign
local function stands(buf, first, sign)
  local from = sign.from
  local at = api.nvim_buf_get_extmark_by_id(buf, from[1], from[2], { details = true })
  -- (one whose text was deleted is kept by Neovim and drawn no more)
  return at[1] ~= nil and at[1] >= first and at[1] < sign.last and not at[3].invalid and look(at[3]) == from[3]
end

--- Put a window's signs right: each closed fold it shows has the sign of
--- what it hides, and nothing else has one. A sign that stands is left
--- as it is, and a fold seen to hide none is not asked again, until the
--- buffer's diagnostics change, are switched off or on, or have their
--- signs hidden or shown.
local function refresh(win)
  if not api.nvim_win_is_valid(win) then
    return
  end
  local buf, was = api.nvim_win_get_buf(win), shown[win]
  local mine = sources_of(buf)
  if #mine == 0 and not was then
    return
  end
  local parts = { buf, changes[buf] or 0 }
  for _, source in ipairs(mine) do
    parts[#parts + 1] = tostring(vim.diagnostic.is_enabled({ bufnr = buf, ns_id = source }))
    -- (and whether Neovim shows any sign of it at all: its signs are
    -- hidden and shown again, or switched off and on, with no word of it)
    local signed = vim.diagnostic.get_namespace(source).user_data.sign_ns
    parts[#parts + 1] = tostring(signed ~= nil and #api.nvim_buf_get_extmarks(buf, signed, 0, -1, { limit = 1 }) > 0)
  end
  local of = table.concat(parts, " ")
  local changed = false
  if was and was.of ~= of then
    if spaces[win] and api.nvim_buf_is_valid(was.buf) then
      api.nvim_buf_clear_namespace(was.buf, spaces[win], 0, -1)
    end
    was, changed = nil, next(was.signs) ~= nil
  end
  if #mine == 0 then
    shown[win] = nil
    return changed and drawn_late(win)
  end
  local now = was or { buf = buf, of = of, signs = {}, none = {} }
  shown[win] = now
  -- (the text is another: the lines of a fold seen to hide none may be
  -- another fold's now. A sign is held against Neovim's own each time.)
  local tick = api.nvim_buf_get_changedtick(buf)
  if now.tick ~= tick then
    now.tick, now.none = tick, {}
  end
  local seen = {}
  for _, fold in ipairs(expr.folds(win) and in_sight(win) or {}) do
    local first, last = fold[1], fold[2]
    local sign, key = now.signs[first], folds.key(first, last)
    seen[first] = true
    if sign and not (sign.last == last and stands(buf, first, sign)) then
      api.nvim_buf_del_extmark(buf, spaces[win], sign.id)
      now.signs[first], sign, changed = nil, nil, true
    end
    if not sign and not now.none[key] then
      local details, from, own = hidden(buf, mine, first, last)
      if details then
        local id = api.nvim_buf_set_extmark(buf, space(win), first - 1, 0, {
          sign_text = details.sign_text,
          sign_hl_group = details.sign_hl_group,
          number_hl_group = details.number_hl_group,
          -- (over the first line's own lesser one, where one cell shows one sign)
          priority = math.max(details.priority or 0, own and own + 1 or 0),
        })
        now.signs[first], changed = { last = last, id = id, from = from }, true
      else
        now.none[key] = true
      end
    end
  end
  -- (a fold that is open now, or out of the window's sight)
  for first, sign in pairs(now.signs) do
    if not seen[first] then
      api.nvim_buf_del_extmark(buf, spaces[win], sign.id)
      now.signs[first], changed = nil, true
    end
  end
  if changed then
    drawn_late(win)
  end
end

--- Windows have scrolled: each has its signs put right. (A window that
--- is not the current one scrolls too: the mouse's wheel over it, a
--- window bound to another. WinScrolled is for one window and tells of
--- every one that scrolled. It tells of "all" of them as well, which is
--- no window; and 0 is whichever window is current, not one of its own.)
local function windows_scrolled(ev)
  local scrolled = {}
  local function told(id)
    local win = tonumber(id)
    if win and win > 0 then
      scrolled[win] = true
    end
  end
  told(ev.match)
  for id in pairs(vim.v.event) do
    told(id)
  end
  for win in pairs(scrolled) do
    refresh(win)
  end
end

--- Wire it up: the idle moment, a scroll, a diagnostic changed, folds
--- made anew or closed again, a window closed.
function M.setup()
  local group = api.nvim_create_augroup("crease_signs", { clear = true })
  local function careful(fn)
    return guard.wrap("a fold's sign", fn)
  end
  local function on(events, pattern, fn)
    api.nvim_create_autocmd(events, { group = group, pattern = pattern, callback = careful(fn) })
  end
  local function showing(buf)
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      refresh(win)
    end
  end
  -- (before the draw: a fold closed by a key is drawn with its sign)
  on("SafeState", nil, function()
    refresh(api.nvim_get_current_win())
  end)
  -- (folds closed later in an idle moment than that: those that were
  -- opened for Insert or Visual mode)
  folds.reclosed = careful(refresh)
  -- (a window scrolled, the current one or another)
  on("WinScrolled", nil, windows_scrolled)
  -- (which sources have a diagnostic in the buffer is asked again: they
  -- are forgotten at this event by the fold line's handler, which is set
  -- up before this one and so runs before it)
  on("DiagnosticChanged", nil, function(ev)
    changes[ev.buf] = (changes[ev.buf] or 0) + 1
    showing(ev.buf)
  end)
  -- (diagnostics that came while text was typed are shown now, with no
  -- word of a change: the idle moment that follows finds them)
  on("InsertLeave", nil, function(ev)
    changes[ev.buf] = (changes[ev.buf] or 0) + 1
  end)
  -- (a server's answer makes the buffer's folds anew)
  on("User", "CreaseFolded", function(ev)
    showing(ev.data.buf)
  end)
  on("WinClosed", nil, function(ev)
    release(tonumber(ev.match))
  end)
  on("BufWipeout", nil, function(ev)
    changes[ev.buf] = nil
  end)
end

return M
