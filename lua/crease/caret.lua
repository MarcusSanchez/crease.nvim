-- A caret on a closed fold, the way JetBrains has one.
--
-- Vim draws the cursor at the first column of a closed fold and gives
-- `h`/`l`/`w`/`b`/`e` the hidden first line to move over. Here, on a closed
-- fold, those motions (and `^` `_` `$`) walk the fold line as it's drawn,
-- `fn send( ... ) -> Result<(), Error> {`, one character at a time, and
-- the real cursor is placed on the buffer position that character stands
-- for (the fold's last line for `Result`), so hover, diagnostics and
-- go-to-definition act on what the caret is on. Stepping onto the ` ... `
-- opens the fold where the hidden text begins; Vim's own word motions
-- across it open the fold and go on into the text, as JetBrains' do,
-- while a motion that says so skips over it. The caret is drawn by the
-- fold line (crease.line); Vim's own cursor stays in the first column.
local M = {}
local api = vim.api
local config = require("crease.config")

---@class crease.caret.State the caret in a window
---@field buf integer
---@field start integer first line of the closed fold
---@field stop integer its last line
---@field cell integer index into the fold line's cells
---@field lnum integer buffer position the cell stands for...
---@field col integer ...and the real cursor was placed on
---@field tick integer changedtick then
---@field shift integer? with 'wrap' on: the column the fold line is drawn from

local states = {} ---@type table<integer, crease.caret.State>

--- A record dropped with the cursor still inside its fold: a key of Vim's
--- own moved the cursor along the fold line. Until the caret arrives.
local left = {} ---@type table<integer, crease.caret.State>

--- Where the cursor was when a fold command closed a fold around it, by
--- window. Vim keeps the cursor's place inside a closed fold, and its
--- fold commands act from there (`zo` comes back to it, `2zo` opens the
--- levels of that place); the caret takes the real cursor to the cell it
--- stands on. So the place is kept here, and given back just before a fold
--- command acts, as long as the caret has not been moved since. (The
--- caret has moved when it is on another cell: a tab is several cells,
--- all standing for one position of the cursor.) With it: where the
--- caret was left, and the place's line and the buffer's length then (a
--- write changes no text; what changes that line or the count of lines
--- may have moved the place).
---@class crease.caret.Home
---@field win integer
---@field buf integer
---@field place { lnum: integer, col: integer, curswant: integer }
---@field at integer[]
---@field cell integer
---@field lines integer
---@field text string
local homes = {} ---@type table<integer, crease.caret.Home>

--- The place just given back, until the command it was given back for is
--- done: if that leaves the cursor in a closed fold still (`zC`, then `zo`
--- opens one level of three), the caret arrives on that fold's line and
--- the place is kept for the next command.
local resting ---@type crease.caret.Home?

--- A place to keep, for the caret as it stands at `at`.
---@return crease.caret.Home
local function keep(win, buf, place, at)
  return {
    win = win,
    buf = buf,
    place = place,
    at = at,
    cell = states[win].cell,
    lines = api.nvim_buf_line_count(buf),
    text = api.nvim_buf_get_lines(buf, place.lnum - 1, place.lnum, false)[1],
  }
end

--- Whether a kept place still stands, for a cursor on line `lnum`: in
--- that buffer, in the closed fold that line is in, on a line that reads
--- as it did.
---@param h crease.caret.Home
local function stands(buf, h, lnum)
  local first, last = vim.fn.foldclosed(lnum), vim.fn.foldclosedend(lnum)
  return h.buf == buf
    and h.place.lnum >= first
    and h.place.lnum <= last
    and h.lines == api.nvim_buf_line_count(buf)
    and h.text == api.nvim_buf_get_lines(buf, h.place.lnum - 1, h.place.lnum, false)[1]
end

--- Set to a function to see the caret's decisions (tests/probing).
---@type fun(msg: string)?
M.trace = nil
local function trace(msg)
  if M.trace then
    M.trace(msg)
  end
end

-- the caret ----------------------------------------------------------------------

local line = require("crease.line")
local ranges = require("crease.ranges")

--- Whether the caret is at work in a window: it is switched on, and the
--- fold line there is the plugin's. Elsewhere there is no caret, and the
--- keys are Vim's own.
local function active(win)
  return config.options.caret.enabled and vim.wo[win].foldtext == require("crease.options").foldtext
end

--- The fold line's cells (crease.line) for the closed fold.
local function cells_of(buf, start, stop)
  return line.cells(line.build(buf, start, stop))
end

--- The caret cell to draw in the fold starting at `start` of the window,
--- if the caret is still there: the real cursor still where the caret
--- put it, and that cell still standing for that position. And the
--- column to draw the fold line from, where the caret keeps one.
---@return integer?, integer?
function M.cell_at(win, buf, start)
  local st = states[win]
  if not st or st.buf ~= buf or st.start ~= start then
    return
  end
  local cur = api.nvim_win_get_cursor(win)
  if cur[1] ~= st.lnum or cur[2] ~= st.col then
    trace(("cell_at: dropped (cursor %d:%d vs %d:%d)"):format(cur[1], cur[2], st.lnum, st.col))
    left[win] = cur[1] >= st.start and cur[1] <= st.stop and st or nil
    states[win] = nil
    return
  end
  local tick = api.nvim_buf_get_changedtick(buf)
  if tick ~= st.tick then
    -- the text changed (or only the tick: a save's pre-save edits): the
    -- caret stays if its cell still stands for the cursor's position
    local stop = api.nvim_win_call(win, function()
      return vim.fn.foldclosedend(st.start)
    end)
    local cell = stop ~= -1 and cells_of(buf, st.start, stop)[st.cell]
    if not (cell and cell.lnum == st.lnum and cell.col == st.col) then
      trace(("cell_at: dropped (tick %d vs %d, cell moved)"):format(tick, st.tick))
      states[win] = nil
      return
    end
    st.stop, st.tick = stop, tick
  end
  return st.cell, st.shift
end

--- The caret's cell: the one it was left on, else the cell standing for
--- the real cursor's position (or the last one before it on that line),
--- else the first. And whether it is one of the first two: a cursor on a
--- line the fold hides has no cell standing for it.
---@return integer cell, boolean stands
local function current_cell(win, buf, start, cells)
  local known = M.cell_at(win, buf, start)
  if known then
    return known, true
  end
  local cur = api.nvim_win_get_cursor(win)
  local best
  for i, c in ipairs(cells) do
    if c.lnum == cur[1] and c.col <= cur[2] then
      best = i
    end
  end
  return best or 1, best ~= nil
end

local function visible(c)
  return c.lnum ~= nil
end

--- A cell drawn as part of the hidden text: the ` ... ` itself, or the
--- closer behind it: one drawn dim (the `}` of `func main() { ... }`),
--- or one in a colour of its own (the `end` of `function f() ... end`).
local function dim(c)
  return not visible(c) or c.hl == "CreaseEllipsis" or c.closes == true
end

--- Whether the drawn cell at index i hides nothing: it is in a run of
--- blanks, with no dots. The fold line draws one where the line it goes
--- on with is the very next: it stands for the line break.
local function hides_nothing(cells, i)
  local from, to = i, i
  while cells[from - 1] and not visible(cells[from - 1]) do
    from = from - 1
  end
  while cells[to + 1] and not visible(cells[to + 1]) do
    to = to + 1
  end
  for k = from, to do
    if not cells[k].ch:match("^%s$") then
      return false
    end
  end
  return true
end

--- The screen column the cell at index i starts in, from 0. A cell is a
--- character, and a character may be two columns wide.
local function column_of(cells, i)
  local col = 0
  for k = 1, i - 1 do
    col = col + (#cells[k].ch == 1 and 1 or vim.fn.strdisplaywidth(cells[k].ch))
  end
  return col
end

--- The index of the cell that holds a screen column (from 0): the last
--- one for a column past the end.
local function cell_in(cells, col)
  local at = 0
  for i, c in ipairs(cells) do
    at = at + (#c.ch == 1 and 1 or vim.fn.strdisplaywidth(c.ch))
    if col < at then
      return i
    end
  end
  return #cells
end

--- Nearest visible cell at or after/before index i, stepping by dir.
local function nearest(cells, i, dir)
  while cells[i] and not visible(cells[i]) do
    i = i + dir
  end
  return cells[i] and i or nil
end

--- The first drawn cell of a fold line that is no blank: where `^` and
--- `_` go, and a caret with no character of its own to stand on.
local function first_text(cells)
  local i = 1
  while cells[i] and cells[i].ch:match("^%s$") do
    i = i + 1
  end
  return nearest(cells, i, 1)
end

-- the drawn line and what it hides ---------------------------------------------------

local scratch ---@type integer? a buffer the word motions run in

---@class crease.caret.Drawn a closed fold as the word motions see it
---@field start integer
---@field stop integer
---@field text string the fold line
---@field cells crease.line.Cell[]

--- The buffer with each of the closed folds replaced by its drawn line,
--- and the line mappings both ways (`to_copy` gives the copy's line for
--- a buffer line, `from_copy` a buffer line or the fold drawn there).
---@param folds crease.caret.Drawn[] sorted by start
local function copy_with(buf, folds)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local copy, at = {}, 1
  for _, f in ipairs(folds) do
    vim.list_extend(copy, lines, at, f.start - 1)
    copy[#copy + 1] = f.text
    at = f.stop + 1
  end
  vim.list_extend(copy, lines, at, #lines)
  local function to_copy(lnum)
    local off = 0
    for _, f in ipairs(folds) do
      if lnum > f.stop then
        off = off + f.stop - f.start
      elseif lnum >= f.start then
        return f.start - off
      end
    end
    return lnum - off
  end
  local function from_copy(lnum)
    local off = 0
    for _, f in ipairs(folds) do
      if lnum == f.start - off then
        return nil, f
      elseif lnum > f.start - off then
        off = off + f.stop - f.start
      end
    end
    return lnum + off
  end
  return copy, to_copy, from_copy
end

--- Run a word motion (`run`, acting on the current window) in the copy,
--- from buffer position (lnum, col), or the fold line's byte `col` when
--- lnum is a drawn fold's, and return where it lands, in the copy's
--- lines.
local function run_in_copy(buf, run, copy, lnum, col)
  if not (scratch and api.nvim_buf_is_valid(scratch)) then
    scratch = api.nvim_create_buf(false, true)
    vim.bo[scratch].bufhidden = "hide"
  end
  api.nvim_buf_set_lines(scratch, 0, -1, false, copy)
  vim.bo[scratch].iskeyword = vim.bo[buf].iskeyword
  local c = api.nvim_buf_call(scratch, function()
    -- (the copy is plain text. Its window may fold all the same, by the
    -- options of the window it was made from, and a motion goes over a
    -- closed fold as over one line.)
    vim.cmd("noautocmd setlocal nofoldenable")
    api.nvim_win_set_cursor(0, { lnum, col })
    run()
    return api.nvim_win_get_cursor(0)
  end)
  return c[1], c[2]
end

--- A closed fold as the word motions see it (cells computed unless given).
--- Where a motion is not to open what it meets (`opens` false: it crosses
--- over) the dots are blanks to it: no word to land on, and it passes
--- them by.
---@return crease.caret.Drawn
local function drawn(buf, start, stop, cells, opens)
  cells = cells or cells_of(buf, start, stop)
  local chars = {}
  for i, c in ipairs(cells) do
    chars[i] = (opens == false and not visible(c)) and (" "):rep(#c.ch) or c.ch
  end
  return { start = start, stop = stop, text = table.concat(chars), cells = cells }
end

local place ---@type fun(win: integer, buf: integer, start: integer, stop: integer, cells: crease.line.Cell[], target: integer, curswant?: integer) defined below

---@class crease.caret.Segment a ` ... ` of the fold line and what it hides
---@field from integer first cell of the drawn run
---@field to integer last cell of it
---@field first integer first hidden buffer line
---@field last integer last hidden buffer line
---@field fold_s integer the fold hiding them runs from this line...
---@field fold_e integer ...to this one (the visible lines either side)

--- The fold line's hidden runs, each with the lines it stands for: the
--- lines between the visible cells either side of it (the fold's edges
--- when there's none).
---@return crease.caret.Segment[]
local function segments(cells, start, stop)
  local out, i = {}, 1
  while i <= #cells do
    if visible(cells[i]) then
      i = i + 1
    else
      local j = i
      while cells[j + 1] and not visible(cells[j + 1]) do
        j = j + 1
      end
      local before, after = cells[i - 1], cells[j + 1]
      if not hides_nothing(cells, i) then
        out[#out + 1] = {
          from = i,
          to = j,
          first = before and before.lnum + 1 or start,
          last = after and after.lnum - 1 or stop,
          fold_s = before and before.lnum or start,
          fold_e = after and after.lnum or stop,
        }
      end
      i = j + 1
    end
  end
  return out
end

--- Stepping onto a ` ... `: open what it hides and nothing else. The
--- closed fold opens; of the line's other hidden runs each gets its own
--- fold closed again (`fn f( ... ) -> R { ... }` onto the first dots
--- shows the parameters with the body still folded); folds inside the
--- revealed lines stay as they were. The cursor lands where the hidden
--- text begins (`dir` 1) or ends (`dir` -1).
local function open_segment(win, buf, start, stop, cells, target, dir)
  local segs = segments(cells, start, stop)
  local mine
  for _, seg in ipairs(segs) do
    if target >= seg.from and target <= seg.to then
      mine = seg
    end
  end
  if not mine then
    return
  end
  -- (a step into the dots moves the caret: the place a fold key kept is
  -- no more, and the fold is opened where the caret is)
  homes[win] = nil
  api.nvim_win_call(win, function()
    vim.cmd("normal! zo")
    -- the folds hiding this run, if still closed inside, and no deeper
    -- ones. A fold that begins with the run's first line is one inside
    -- it, unless it is what is left of a range whose first line the fold
    -- before it has: the run's own fold a line short, as a command that
    -- closes by level makes it
    for _ = 1, 10 do
      local closed = vim.fn.foldclosed(mine.first)
      local short = closed ~= -1 and ranges.left(buf, closed, vim.fn.foldclosedend(mine.first))
      if closed == -1 or (closed > mine.fold_s and not short) then
        break
      end
      vim.cmd(("silent! %dfoldopen"):format(mine.first))
    end
    local folds = require("crease.folds")
    for _, seg in ipairs(segs) do
      local closed = vim.fn.foldclosed(seg.first)
      if seg ~= mine and (closed == -1 or closed > seg.fold_s) then
        local s, e = ranges.fold(buf, win, seg.fold_s - 1, seg.fold_e - 1)
        if s then
          folds.close_exact(s, e)
        end
      end
    end
    local lnum = dir > 0 and mine.first or mine.last
    local line = vim.fn.getline(lnum)
    local col = dir > 0 and #line:match("^%s*") or math.max(#line - 1, 0)
    api.nvim_win_set_cursor(win, { lnum, col })
    -- the line landed on is a closed fold itself: the caret, on its first
    -- drawn non-blank (going in) or its last drawn character (coming back)
    local fs = vim.fn.foldclosed(lnum)
    if fs ~= -1 then
      local fe = vim.fn.foldclosedend(lnum)
      local inner = cells_of(buf, fs, fe)
      local target
      if dir > 0 then
        target = first_text(inner)
      else
        target = nearest(inner, #inner, -1)
      end
      if target then
        place(win, buf, fs, fe, inner, target)
      end
    end
  end)
end

--- The fold line ends in hidden text (` ... `, or a dim closer): going
--- to its end opens that last run. `$` lands where its content begins
--- (`dir` 1: the end of the line was the way in); `h` wrapping up from
--- below lands at the end of the fold's last line (`dir` -1: stepping
--- back into it).
local function open_end(win, buf, start, stop, cells, dir)
  local last = #cells
  while last > 1 and visible(cells[last]) do
    last = last - 1 -- back from a dim closer onto the dots
  end
  api.nvim_win_set_cursor(win, { start, 0 })
  open_segment(win, buf, start, stop, cells, last, dir)
  if dir < 0 then
    local line = vim.fn.getline(stop)
    api.nvim_win_set_cursor(win, { stop, math.max(#line - 1, 0) })
  end
end

-- placing the caret ---------------------------------------------------------------

-- Vim's own cursor sits in the fold line's first column whatever the
-- caret does; while the caret is drawn it's a beam in the line's colour.
local shown_as ---@type string? 'guicursor' before the cursor was hidden

local function hide_cursor(win)
  local function bg(group)
    local ok, hl = pcall(api.nvim_get_hl, 0, { name = group, link = false })
    return ok and hl.bg or nil
  end
  local color = (vim.wo[win].cursorline and bg("CursorLine")) or bg("Folded") or bg("Normal")
  if not color or (not shown_as and vim.o.guicursor == "") then
    return -- (no colour to hide it in; or no 'guicursor', and so no cursor of Vim's shaping to hide)
  end
  -- (defined only when its colour is to be another: Vim draws every
  -- window again when a group is defined, every fold line with it)
  local now = api.nvim_get_hl(0, { name = "CreaseHiddenCursor" })
  if now.fg ~= color or now.bg ~= color then
    api.nvim_set_hl(0, "CreaseHiddenCursor", { fg = color, bg = color })
  end
  if not shown_as then
    shown_as = vim.o.guicursor
    vim.o.guicursor = shown_as .. ",n:ver1-CreaseHiddenCursor"
  end
end

local function show_cursor()
  if shown_as then
    vim.o.guicursor = shown_as
    shown_as = nil
  end
end

--- Whether the current window's cursor is on a caret it drew.
local function on_caret()
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local start = vim.fn.foldclosed(api.nvim_win_get_cursor(win)[1])
  return start ~= -1 and M.cell_at(win, buf, start) ~= nil
end

--- The cursor to a position, with the column a later `j` or `k` heads
--- for (`curswant`, from 0, as winsaveview() has it). After `$` that is
--- Vim's largest number, which says the line's end however long the
--- line. cursor() counts its columns from 1 and takes no number one
--- larger: it would drop it, and work the column out from the position.
--- That one is said by winrestview(), which has every line of the
--- window drawn again.
local function head_for(lnum, col, coladd, curswant)
  if curswant >= vim.v.maxcol - 1 then
    vim.fn.cursor({ lnum, col + 1, coladd })
    vim.fn.winrestview({ curswant = vim.v.maxcol })
  else
    vim.fn.cursor({ lnum, col + 1, coladd, curswant + 1 })
  end
end

--- The caret onto cell `target`: the real cursor goes to the position it
--- stands for, keeping `curswant` (the column a later `j`/`k` heads for)
--- at the drawn column rather than that position's.
function place(win, buf, start, stop, cells, target, curswant)
  local cell = cells[target]
  trace(("place: cell %d at %d:%d"):format(target, cell.lnum, cell.col))
  api.nvim_win_set_cursor(win, { cell.lnum, cell.col })
  local shift ---@type integer?
  api.nvim_win_call(win, function()
    -- the drawn column is the caret's: keep it in view sideways the way
    -- Vim keeps a cursor on a long line (Vim doesn't scroll for a cursor
    -- in a closed fold, and the fold line scrolls with the window). With
    -- 'wrap' on Vim scrolls no line sideways, and cuts a fold's line off
    -- at the window's edge: the fold line is then drawn from a column
    -- the caret keeps for it, by the same rule.
    local view = vim.fn.winsaveview()
    local wraps = vim.wo[win].wrap
    local was = states[win]
    local col = column_of(cells, target)
    local from = view.leftcol
    if wraps then
      from = was and was.buf == buf and was.start == start and was.shift or 0
    end
    local width = api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
    local margin = math.min(vim.wo[win].sidescrolloff, math.floor((width - 1) / 2))
    if col < from + margin then
      from = math.max(0, col - margin)
    elseif col >= from + width - margin then
      from = col - width + margin + 1
    end
    local left = wraps and view.leftcol or from
    if left ~= view.leftcol then
      -- (the window scrolls sideways: all of it is to be drawn again)
      vim.fn.winrestview({ curswant = curswant or col, leftcol = left })
    else
      -- (the column a later j or k heads for, and nothing else:
      -- winrestview() has Vim draw every line of the window again,
      -- whatever it is given)
      head_for(cell.lnum, cell.col, 0, curswant or col)
    end
    shift = wraps and from or nil
  end)
  states[win] = {
    buf = buf,
    start = start,
    stop = stop,
    cell = target,
    lnum = cell.lnum,
    col = cell.col,
    tick = api.nvim_buf_get_changedtick(buf),
    shift = shift,
  }
  if config.options.caret.hide_cursor then
    hide_cursor(win)
  end
  -- (the fold's own lines: with `valid = false` beside them the whole
  -- window is drawn again. Below a fold line it draws, Vim draws every
  -- closed fold that follows with no open line between, whatever lines
  -- it is given.)
  pcall(api.nvim__redraw, { win = win, range = { start - 1, stop } })
end

-- motions -------------------------------------------------------------------------

--- Whether 'whichwrap' lets the key cross a line boundary.
local function wraps(key)
  return vim.o.whichwrap:find(key, 1, true) ~= nil
end

--- The keys that step a character at a time, by the name Neovim gives
--- each: which way, and the letter 'whichwrap' has for it.
local steps = {
  h = { -1, "h" },
  ["<Left>"] = { -1, "<" },
  ["<BS>"] = { -1, "b" },
  l = { 1, "l" },
  ["<Right>"] = { 1, ">" },
  ["<Space>"] = { 1, "s" },
}

--- The keys that go to a place of the line, and never by way of a word.
local places =
  { ["$"] = true, ["<End>"] = true, ["^"] = true, ["_"] = true, ["0"] = true, ["<Home>"] = true, ["|"] = true }

--- `h`/`l` wrapping onto buffer line `lnum` ('whichwrap'): onto a closed
--- fold, the caret on its last (`edge` -1) or first (1) drawn character;
--- onto an open line, its last or first character.
local function land(win, buf, lnum, edge)
  local fs = vim.fn.foldclosed(lnum)
  if fs ~= -1 then
    local fe = vim.fn.foldclosedend(lnum)
    local cells = cells_of(buf, fs, fe)
    if edge < 0 and #cells > 0 and dim(cells[#cells]) then
      -- the line ends in hidden text (`import ...`, `{ ... }`): stepping
      -- back onto it is stepping into the fold, which opens at its end
      open_end(win, buf, fs, fe, cells, -1)
      return
    end
    local target = edge < 0 and nearest(cells, #cells, -1) or nearest(cells, 1, 1)
    if target then
      place(win, buf, fs, fe, cells, target)
    end
    return
  end
  local line = vim.fn.getline(lnum)
  api.nvim_win_set_cursor(win, { lnum, edge < 0 and math.max(#line - 1, 0) or 0 })
end

--- A word motion, from a fold line (`start`...: its cells and the caret's
--- cell `at`) or from an open line (none of those): run over the buffer
--- as drawn: every closed fold it lands in is its one drawn line, so a
--- motion from below a folded function onto it lands on the fold line's
--- last word, with the caret. With `opens`, a ` ... ` on the way (landed
--- on or passed) opens what it hides, and the motion runs again from
--- where it started, into the revealed text; without, the motion
--- crosses over: the dots are blanks to it and nothing opens. `depth`
--- counts the reruns.
local function word(win, buf, start, stop, cells, at, run, opens, depth)
  local folds = {} ---@type crease.caret.Drawn[]
  local real = api.nvim_win_get_cursor(win) -- the buffer position it starts from
  local origin = real -- ...in the drawn buffer
  if start then
    folds[1] = drawn(buf, start, stop, cells, opens)
    local col = 0
    for i = 1, at - 1 do
      col = col + #cells[i].ch
    end
    real = { cells[at].lnum, cells[at].col }
    origin = { start, col }
  end
  for _ = 1, 8 do
    local line, col
    local landed ---@type crease.caret.Drawn?
    if #folds == 0 then
      run()
      line, col = unpack(api.nvim_win_get_cursor(win))
    else
      table.sort(folds, function(x, y)
        return x.start < y.start
      end)
      local copy, to_copy, from_copy = copy_with(buf, folds)
      local from = to_copy(origin[1])
      local cl, cc = run_in_copy(buf, run, copy, from, origin[2])
      line, landed = from_copy(cl)
      col = cc
    end
    if landed then
      local target = vim.fn.charidx(landed.text, col) + 1
      -- the motion's path over the drawn line: from the caret's cell when
      -- it started on this fold line, else from beyond the end it came in
      -- by; the first hidden cell on the way to the target (the target
      -- itself included) is a ` ... ` crossed
      local from = 0
      if start == landed.start then
        from = at
      elseif real[1] > landed.stop then
        from = #landed.cells + 1
      end
      local dir = target >= from and 1 or -1
      local crossed
      if opens then
        for i = from + dir, target, dir do
          if landed.cells[i] and not visible(landed.cells[i]) and not hides_nothing(landed.cells, i) then
            crossed = i
            break
          end
        end
      end
      api.nvim_win_set_cursor(win, { landed.start, 0 })
      if not crossed then
        -- (where nothing is drawn, uncrossed: a blank, or the dots under
        -- a motion of the user's own that is not to open them. The
        -- nearest character drawn, and nothing opens.)
        local near = visible(landed.cells[target]) and target
          or nearest(landed.cells, target, dir)
          or nearest(landed.cells, target, -dir)
        if near then
          place(win, buf, landed.start, landed.stop, landed.cells, near)
        end
        return
      end
      open_segment(win, buf, landed.start, landed.stop, landed.cells, crossed, dir)
      if (depth or 0) >= 4 then
        return
      end
      -- again from where it started, which may now be on another closed
      -- fold's line (a sibling run closed back up); a fresh caret there
      states[win] = nil
      api.nvim_win_set_cursor(win, real)
      local fs = vim.fn.foldclosed(real[1])
      if fs == -1 then
        return word(win, buf, nil, nil, nil, nil, run, opens, (depth or 0) + 1)
      end
      local fe = vim.fn.foldclosedend(real[1])
      local cs = cells_of(buf, fs, fe)
      return word(win, buf, fs, fe, cs, current_cell(win, buf, fs, cs), run, opens, (depth or 0) + 1)
    end
    local closed = vim.fn.foldclosed(line)
    if closed == -1 then
      api.nvim_win_set_cursor(win, { line, col })
      return
    end
    folds[#folds + 1] = drawn(buf, closed, vim.fn.foldclosedend(line), nil, opens) -- redo, with it drawn
  end
end

--- What Vim does when a key cannot be carried out: nothing is said, and
--- what was typed ahead is dropped (a macro that goes on until `l` fails
--- at a line's end stops there, and so does a `:normal`). A key run for
--- the user is run by an Ex command, which keeps its failing to itself:
--- so a key no command answers to is handed to Vim next, and fails there
--- as any key does. (CTRL-_ is no command in Normal mode. In another
--- mode it would be text: after the one command of Insert mode's CTRL-O
--- nothing is handed on.)
local function fail()
  if api.nvim_get_mode().mode == "n" then
    api.nvim_feedkeys("\31", "ni", false)
  end
end

--- Whether Vim's own key, run for the user, was carried out. Vim drops
--- what follows a key that fails, so a command put after the key in the
--- same run is reached only if it did not.
local carried = true
local reached = api.nvim_replace_termcodes("<Cmd>lua require('crease.caret').reached()<CR>", true, false, true)
function M.reached()
  carried = true
end

--- Whether `hor` was taken out of 'foldopen' here, to be given back.
local took_hor = false

--- Whether Vim opens the closed fold the cursor is in for the key, typed,
--- where 'foldopen' holds `hor`: for a step that moved the cursor, and for
--- `$`, End, `^` and `0` (not for `_`, Home, `|` or a word motion). Where
--- there is no caret the key is run for the user, and a key that is run
--- is not a key typed: 'foldopen' does not act on it.
local opening = { ["$"] = true, ["<End>"] = true, ["^"] = true, ["0"] = true }
local function unfolds(name, was, win)
  -- (the user's own 'foldopen': `hor` taken out of it for the caret is
  -- theirs still. With `all` in it Vim opens the fold at the cursor by
  -- itself, after every command.)
  local hor = took_hor or vim.list_contains(vim.opt.foldopen:get(), "hor")
  if vim.fn.state("o") ~= "" or not hor then
    return false
  end
  local now = api.nvim_win_get_cursor(win)
  return opening[name] or (steps[name] ~= nil and (now[1] ~= was[1] or now[2] ~= was[2]))
end

--- Run a motion with the pending count: as it is unless the cursor is on
--- a closed fold, where it walks the fold line. `h` `l`, the arrows,
--- Backspace and Space step the line's cells; `^` `_` `0` `|` `$`, Home
--- and End go to a place of it; any other key is a word motion, run by
--- `run` (Vim's own `normal!` motion without one) over the drawn line:
--- meeting a ` ... ` opens the fold and goes on inside, or with `cross`
--- crosses over it and leaves it closed.
---@param key string as typed, or by its name (`"<Left>"`)
---@param run? fun() performs the motion in the current window
---@param cross? boolean a word motion crosses over a fold whose dots it meets, and leaves it closed
function M.motion(key, run, cross)
  if cross == nil then
    cross = config.options.caret.cross
  end
  local opens = not cross
  local count = vim.v.count
  local typed = api.nvim_replace_termcodes(key, true, false, true)
  local name = vim.fn.keytrans(typed)
  if name == "<Bar>" then
    name = "|" -- (one name for the bar on every Neovim: a later one spells it out)
  end
  carried = true -- (a motion of the user's own is taken to have been)
  run = run
    or function()
      carried = false
      -- (Space gets its count of one said: an Ex command drops a blank
      -- that leads its argument)
      vim.cmd("normal! " .. (count > 0 and count or typed == " " and 1 or "") .. typed .. reached)
    end
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if not active(win) then
    local was = api.nvim_win_get_cursor(win)
    run()
    if not carried then
      fail()
    elseif unfolds(name, was, win) then
      vim.cmd("silent! foldopen!")
    end
    return
  end
  local lnum = api.nvim_win_get_cursor(win)[1]
  local start = vim.fn.foldclosed(lnum)
  local step = steps[name]
  if start == -1 then
    if step or places[name] then
      run()
      -- a step wrapped onto a closed fold ('whichwrap'): its last or first
      -- drawn character, not a hidden line
      local c = api.nvim_win_get_cursor(win)
      if step and vim.fn.foldclosed(c[1]) ~= -1 then
        land(win, buf, c[1], step[1])
      end
    else
      word(win, buf, nil, nil, nil, nil, run, opens)
    end
    if not carried then
      fail()
    end
    return
  end
  if count > 1 and (name == "$" or name == "<End>" or name == "_") then
    -- (with a count these go to a line below: Vim's own, to which the
    -- closed fold is one line; the caret arrives where it lands)
    run()
    if not carried then
      fail()
    end
    return
  end
  count = math.max(count, 1)
  local stop = vim.fn.foldclosedend(lnum)
  local cells = cells_of(buf, start, stop)
  if #cells == 0 then
    return
  end
  local at = current_cell(win, buf, start, cells)
  local target ---@type integer? cell to land on
  if step and step[1] > 0 then
    if at + count > #cells and wraps(step[2]) and stop < vim.fn.line("$") then
      return land(win, buf, stop + 1, 1) -- off the end: the line below
    end
    target = math.min(at + count, #cells)
  elseif step then
    if at - count < 1 and wraps(step[2]) and start > 1 then
      return land(win, buf, start - 1, -1) -- off the start: the line above
    end
    target = math.max(at - count, 1)
  elseif name == "$" or name == "<End>" then
    if dim(cells[#cells]) then
      return open_end(win, buf, start, stop, cells, 1) -- the end is in the fold: into its content
    end
    target = #cells
  elseif name == "^" or name == "_" then
    target = first_text(cells)
  elseif name == "0" or name == "<Home>" then
    target = nearest(cells, 1, 1)
  elseif name == "|" then
    target = cell_in(cells, count - 1) -- (the column counted on the fold line as drawn)
  else
    word(win, buf, start, stop, cells, at, run, opens)
    if not carried then
      fail()
    end
    return
  end
  if not target then
    return
  elseif step and target == at then
    -- (a step with nowhere to go: h in the first cell, l on the last. It
    -- fails as the key does at a line's end)
    fail()
    return
  end
  local cell = cells[target]
  if not visible(cell) then
    local dir = target >= at and 1 or -1
    -- (a blank that hides nothing is stepped over, onto what is beyond it)
    local beyond = hides_nothing(cells, target) and nearest(cells, target, dir)
    if beyond then
      place(win, buf, start, stop, cells, beyond)
    else
      open_segment(win, buf, start, stop, cells, target, dir)
    end
    return
  end
  place(win, buf, start, stop, cells, target)
end

--- Arriving on a closed fold from another line (`j`, `k`, a jump): the
--- caret takes the column the cursor was heading for, as on any line,
--- the nearest drawn character to its left if that falls in a ` ... `.
--- Nothing opens.
local function arrive()
  if api.nvim_get_mode().mode ~= "n" then
    return
  end
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if not active(win) then
    states[win] = nil -- (a caret it had when its fold line was the plugin's)
    return
  end
  local cur = api.nvim_win_get_cursor(win)
  local start = vim.fn.foldclosed(cur[1])
  local st = states[win]
  if st and not (st.buf == buf and st.start == start) then
    -- the cursor has left the caret's fold: the record goes with it (no
    -- one draws that fold line again to ask for it), and the line is
    -- drawn without the caret
    states[win] = nil
    homes[win] = nil -- (the place goes with it: come back to, the fold is one the cursor arrived on)
    pcall(api.nvim__redraw, { win = win, range = { st.start - 1, st.stop } })
    st = nil
  end
  -- (the record cell_at() is about to drop, or dropped when the screen
  -- was drawn or the text was said to have changed)
  local was = st or left[win]
  left[win] = nil
  if start == -1 or M.cell_at(win, buf, start) then
    return
  end
  -- (a search has brought the cursor into this fold and is about to open
  -- it for its visit: the cursor stays on the match)
  local opening = require("crease.folds").opening
  if opening and opening(win) then
    return
  end
  local stop = vim.fn.foldclosedend(cur[1])
  local cells = cells_of(buf, start, stop)
  if #cells == 0 then
    return
  end
  -- a key of Vim's own moved the cursor within the caret's fold (f, ;,
  -- or p and ~ which change the text): the cursor is where that key left
  -- it. (The column it is heading for is 0 to Vim, for a cursor in a
  -- closed fold.)
  local within = was ~= nil and was.buf == buf and was.start == start
  local view = vim.fn.winsaveview()
  local want = view.curswant
  -- (A jump that opens no fold has put the cursor on a place of the
  -- fold's first line: a call, a search a script makes, `+`. Vim has such
  -- a cursor heading for the column it draws a cursor in a closed fold
  -- on, the window's first: 0, unless the window is scrolled sideways.
  -- One brought by a line move is on the column it was heading for all
  -- along, and is on column 0 if that is 0.)
  local jumped = want == view.leftcol and cur[2] > 0
  if cur[1] > start or within or jumped then
    -- below the fold's first line only the caret's own placements put the
    -- cursor (Esc moving it back a column after an insert there): the
    -- cell standing for that position, when there is one
    for i, c in ipairs(cells) do
      if c.lnum == cur[1] and c.col == cur[2] then
        place(win, buf, start, stop, cells, i)
        return
      end
    end
  end
  local target = nearest(cells, cell_in(cells, want), -1) or nearest(cells, 1, 1)
  if target then
    place(win, buf, start, stop, cells, target, want)
  end
end

--- The caret onto the cell standing for the real cursor's position (or
--- the last one before it on that line) in the closed fold there. With
--- no cell standing for it (the fold hides the cursor's line), onto the
--- fold line's first character that is no blank, as `_` would put it:
--- not into the indentation.
local function caret_at_cursor(win, buf)
  local lnum = api.nvim_win_get_cursor(win)[1]
  local start = vim.fn.foldclosed(lnum)
  if start == -1 or not active(win) then
    return
  end
  local stop = vim.fn.foldclosedend(lnum)
  local cells = cells_of(buf, start, stop)
  if #cells > 0 then
    local at, stands = current_cell(win, buf, start, cells)
    place(win, buf, start, stop, cells, stands and at or first_text(cells) or at)
  end
end

-- opening the folds over a place, and closing them again ---------------------------

---@class crease.caret.Reclose folds opened at the cursor, to close again after
---@field buf integer
---@field folds integer[][] outermost first, as opened: each its first and last line, and a mark on each
---@field lines integer the buffer's line count then
---@field tick integer its changedtick then

local marks = api.nvim_create_namespace("crease_caret")

--- Open the closed folds at the cursor level by level; the folds opened,
--- outermost first, or nil when the line wasn't folded. Each has its
--- first and last line marked: the marks move with the text.
---@return crease.caret.Reclose?
local function reveal(win, buf)
  local lnum = api.nvim_win_get_cursor(win)[1]
  if vim.fn.foldclosed(lnum) == -1 then
    return
  end
  local r = { buf = buf, folds = {}, lines = api.nvim_buf_line_count(buf), tick = api.nvim_buf_get_changedtick(buf) }
  api.nvim_win_call(win, function()
    for _ = 1, 20 do
      local start = vim.fn.foldclosed(lnum)
      if start == -1 then
        break
      end
      local stop = vim.fn.foldclosedend(lnum)
      r.folds[#r.folds + 1] = {
        start,
        stop,
        api.nvim_buf_set_extmark(buf, marks, start - 1, 0, {}),
        api.nvim_buf_set_extmark(buf, marks, stop - 1, 0, {}),
      }
      vim.cmd(("silent! %dfoldopen"):format(lnum))
    end
  end)
  return r
end

--- Close again the folds reveal() opened, innermost first: closing the
--- outer one alone can't be done while its inner folds are open. Each is
--- looked for where its marked lines are now; then, a line having joined
--- it at its end (which carries no mark), by the change in the line
--- count. The plugin's own fold for those lines where it has one, else
--- the fold Vim has there. The marks go, unless they are to be used
--- `again`.
---@param r crease.caret.Reclose
---@param again? boolean
local function close_again(win, buf, r, again)
  local delta = api.nvim_buf_line_count(buf) - r.lines
  local folds = require("crease.folds")
  local function now(mark)
    local row = api.nvim_buf_get_extmark_by_id(buf, marks, mark, {})[1]
    if not again then
      api.nvim_buf_del_extmark(buf, marks, mark)
    end
    return row and row + 1
  end
  api.nvim_win_call(win, function()
    for i = #r.folds, 1, -1 do
      local f = r.folds[i]
      for _, at in ipairs({ { now(f[3]), now(f[4]) }, { f[1], f[2] + delta } }) do
        local s, e = at[1], at[2]
        if s and e and e > s then
          local mine_s, mine_e = ranges.fold(buf, win, s - 1, e - 1)
          local closed = mine_s and folds.close_exact(mine_s, mine_e) or folds.close_exact(s, e)
          trace(("re-close: %d..%d as %d..%d -> %s"):format(f[1], f[2], s, e, tostring(closed)))
          if closed then
            break
          end
        end
      end
    end
  end)
  if folds.reclosed then
    folds.reclosed(win)
  end
end

--- The row of the current window the cursor's line begins on: the
--- cursor's own row, less the rows of the line above the cursor where
--- the line wraps.
---@return integer
local function line_row()
  local lnum = vim.fn.line(".")
  local at, first = vim.fn.screenpos(0, lnum, vim.fn.col(".")), vim.fn.screenpos(0, lnum, 1)
  return vim.fn.winline() - ((at.row > 0 and first.row > 0) and at.row - first.row or 0)
end

--- That row, for a window.
---@return integer
local function row_of(win)
  return api.nvim_win_call(win, line_row)
end

--- Scroll the window, the cursor where it is, until the cursor's line
--- begins on `row` of it: folds opened over the cursor bring lines into view
--- above it, and closed again they take them out. Or on the nearest row
--- to it that can be had: the file's first line is the highest the
--- window starts at, 'scrolloff' keeps its lines above the cursor, and a
--- wrapped line goes out of view whole.
---@param row integer
local function to_row(win, row)
  api.nvim_win_call(win, function()
    for _ = 1, vim.fn.winheight(0) do
      local at, top = line_row(), vim.fn.line("w0")
      if at == row then
        return
      end
      local down = at > row
      -- (a closed fold at the top goes out of view as its one row)
      local to = down and math.max(top, vim.fn.foldclosedend(top)) + 1 or top - 1
      if to < 1 or to > vim.fn.line("$") then
        return
      end
      vim.fn.winrestview({ topline = to })
      if vim.fn.line("w0") == top then
        return
      end
      local now = line_row()
      if (now < row) == down and now ~= row then
        -- (past it: back, unless this side is the nearer)
        if math.abs(at - row) <= math.abs(now - row) then
          vim.fn.winrestview({ topline = top })
        end
        return
      end
    end
  end)
end

--- reveal(), with the cursor's line left on the row of the window the
--- fold line was on.
---@return crease.caret.Reclose?
local function reveal_in_place(win, buf)
  local row = row_of(win)
  local r = reveal(win, buf)
  if r then
    to_row(win, row)
  end
  return r
end

-- editing -------------------------------------------------------------------------

--- Whether what was typed after r is no character to put into a line: a
--- special key (an arrow, Backspace) or a control character, but a tab.
local function no_character(ch)
  local byte = ch:byte()
  return not byte or byte == 128 or (#ch == 1 and (byte < 32 or byte == 127) and ch ~= "\t")
end

--- An error of Vim's own key, said as Vim words it. (Raised from a
--- mapping it would come with a traceback.)
local function say(err)
  -- (an error message of Vim's stops what was typed ahead, a macro with
  -- it. vim.notify may have been given to something that does not.)
  api.nvim_echo({ { (tostring(err):gsub("^.-Vim%(normal%):", "")) } }, true, { err = true })
end

--- The register named with the key, as the start of a Normal command:
--- nothing for the default one. (Named, the unnamed register is another
--- thing to Vim: `""x` writes register 0, and x alone the small-delete
--- register.)
local function register()
  local clipboard = vim.opt.clipboard:get()
  local default = vim.list_contains(clipboard, "unnamedplus") and "+"
    or vim.list_contains(clipboard, "unnamed") and "*"
    or '"'
  return vim.v.register == default and "" or '"' .. vim.v.register
end

local last ---@type { key: string, ch: string? }? the last edit made here, for `.`
local planting = false

--- Make `.` come back to the edit. What `.` repeats is the last command
--- that changed something: here Vim's own x, which on a closed fold
--- takes the whole fold. So an operator is run after it, with a function
--- that does nothing this once and makes the edit when `.` calls it. The
--- operator moves the cursor on a closed fold, and sets the marks of the
--- last change: both are put back. (It changes mode too, and the caret's
--- record does not outlive a change of mode with the cursor elsewhere:
--- the caret is placed after this, not before.)
local function plant(key, ch, reg, count)
  last = { key = key, ch = ch }
  local view = vim.fn.winsaveview()
  local from, to = vim.fn.getpos("'["), vim.fn.getpos("']")
  vim.go.operatorfunc = "v:lua.require'crease.caret'.again"
  planting = true
  pcall(vim.cmd, "normal! " .. reg .. count .. "g@l")
  planting = false
  vim.fn.setpos("'[", from)
  vim.fn.setpos("']", to)
  -- (only what the operator changed: winrestview() has Vim draw every
  -- line of the window again, and off a fold the operator moves nothing.)
  local now = vim.fn.winsaveview()
  local scrolled = now.topline ~= view.topline or now.leftcol ~= view.leftcol or now.skipcol ~= view.skipcol
  if scrolled or now.topfill ~= view.topfill then
    vim.fn.winrestview(view)
  elseif now.lnum ~= view.lnum or now.col ~= view.col or now.coladd ~= view.coladd or now.curswant ~= view.curswant then
    head_for(view.lnum, view.col, view.coladd, view.curswant)
  end
end

--- x / X / r where the cursor is. On a caret the character it stands for
--- is deleted (the count of them to the right / left, within the drawn
--- text of that line) or replaced, the fold stays closed and the caret
--- stays. Vim's own key makes the change, on the character's place in
--- the buffer, with the folds over it opened for it and closed again (on
--- a closed fold Vim's x takes the whole fold): what is deleted goes
--- where Vim puts it. Off a closed fold the key is Vim's own. Either way
--- `.` is made to repeat it.
---@param reg string from register()
local function apply(key, ch, count, reg)
  -- (an edit made where the caret is: the place a fold command would go
  -- back to is the caret's from here)
  homes[api.nvim_get_current_win()] = nil
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local lnum = api.nvim_win_get_cursor(win)[1]
  local start = active(win) and vim.fn.foldclosed(lnum) or -1
  if start == -1 then
    local tick = api.nvim_buf_get_changedtick(buf)
    local ok, err = pcall(vim.cmd, "normal! " .. reg .. count .. key .. (ch or ""))
    if not ok then
      return say(err)
    end
    -- (a key that changed nothing is no edit to repeat: an r Vim refused)
    if api.nvim_buf_get_changedtick(buf) ~= tick then
      plant(key, ch, reg, count)
    end
    return
  end
  -- (r and Enter breaks the line in Vim: not on a closed fold's line)
  if ch and no_character(ch) then
    return
  end
  local stop = vim.fn.foldclosedend(lnum)
  local cells = cells_of(buf, start, stop)
  local at = current_cell(win, buf, start, cells)
  local cell = cells[at]
  if not (cell and visible(cell)) then
    return
  end
  local function same_line(i)
    return cells[i] and visible(cells[i]) and cells[i].lnum == cell.lnum
  end
  --- The cells of the character that the cell at index i is one of: a
  --- tab is one character, and as many cells as it is drawn wide.
  local function character(i)
    local lo, hi = i, i
    while same_line(lo - 1) and cells[lo - 1].col == cells[i].col do
      lo = lo - 1
    end
    while same_line(hi + 1) and cells[hi + 1].col == cells[i].col do
      hi = hi + 1
    end
    return lo, hi
  end
  -- the characters to change, as Vim counts them: `count` from the
  -- caret's on (x, r), or before it (X), and no further than their line
  local first, last = character(at)
  local n = 1
  if key == "X" then
    if not same_line(first - 1) then
      return
    end
    first = character(first - 1)
    while n < count and same_line(first - 1) do
      first, n = character(first - 1), n + 1
    end
  else
    while n < count and same_line(last + 1) do
      local _, hi = character(last + 1)
      last, n = hi, n + 1
    end
    if key == "r" and n < count then
      return -- fewer characters than the count: Vim replaces none
    end
  end
  api.nvim_win_set_cursor(win, { cell.lnum, cell.col })
  local opened = reveal(win, buf)
  local ok, err = pcall(vim.cmd, "normal! " .. reg .. n .. key .. (ch or ""))
  if opened then
    close_again(win, buf, opened)
  end
  if not ok then
    return say(err)
  end
  plant(key, ch, reg, count)
  if vim.fn.foldclosed(start) ~= start then
    return -- (the change left no fold to close there: no caret)
  end
  stop = vim.fn.foldclosedend(start)
  cells = cells_of(buf, start, stop)
  -- (after r, on the last character replaced, as Vim's cursor is)
  local target = math.min(first + (key == "r" and n - 1 or 0), #cells) ---@type integer?
  -- (after x on its line's last character, on the character before it,
  -- as Vim's cursor is: not on the next line the fold line runs on with)
  local function on_its_line(i)
    return cells[i] ~= nil and cells[i].lnum == cell.lnum
  end
  if key == "x" and not on_its_line(target) and on_its_line(target - 1) then
    target = target - 1
  end
  target = nearest(cells, target, -1)
  if target then
    place(win, buf, start, stop, cells, target)
  end
end

--- Whether the caret has no part in a motion made where the cursor is,
--- so that the key can be given to Vim as it is: no count (a counted
--- motion reaches further than can be seen from here), the cursor's line
--- open, and the nearest line with text above it and below it open too
--- (a step may wrap onto one, a word motion reach it).
---@return boolean
function M.plain()
  if vim.v.count > 0 then
    return false
  end
  local lnum, last = vim.fn.line("."), vim.fn.line("$")
  if vim.fn.foldclosed(lnum) ~= -1 then
    return false -- (a closed fold of one line: 'foldminlines' 0)
  end
  for _, dir in ipairs({ -1, 1 }) do
    local l = lnum + dir
    -- (a line of blanks is no text: a word motion goes over it)
    while l >= 1 and l <= last and vim.fn.foldclosed(l) == -1 and not vim.fn.getline(l):find("%S") do
      l = l + dir
    end
    if l >= 1 and l <= last and vim.fn.foldclosed(l) ~= -1 then
      return false
    end
  end
  return true
end

--- x / X / r on a caret, and Vim's own off a closed fold: with the count
--- and the register typed. `.` repeats it.
function M.edit(key)
  local ch
  if key == "r" then
    ch = vim.fn.getcharstr()
    if ch == "\27" then
      return
    end
  end
  apply(key, ch, vim.v.count1, register())
end

--- Where the cursor was when an operator began: on a closed fold the
--- operator starts from the fold's first line, and by the time its
--- function is called the cursor is there.
local began ---@type { win: integer, lnum: integer, col: integer }?

--- What `.` runs after an edit (it is the 'operatorfunc'): the edit again,
--- with the count and the register `.` has, where the cursor was when `.`
--- was pressed.
function M.again()
  if planting or not last then
    return
  end
  local win = api.nvim_get_current_win()
  local start = vim.fn.foldclosed(api.nvim_win_get_cursor(win)[1])
  if start ~= -1 and began and began.win == win and vim.fn.foldclosed(began.lnum) == start then
    api.nvim_win_set_cursor(win, { began.lnum, began.col })
  end
  apply(last.key, last.ch, vim.v.count1, register())
end

-- insert and visual mode round trips ---------------------------------------------

-- Insert mode opens the folds under the cursor (Vim does, on entering
-- it), and v opens them to show the selection; what the caret was on
-- closes again when that mode ends, with the caret back where the
-- cursor is. The folds are opened one level at a time so each is known
-- and can be put back exactly, innermost first. The cursor's line stays
-- on its row of the window both times, the window scrolled for it: the
-- text under the eye does not move down as the fold opens.
local reclose = {} ---@type table<integer, crease.caret.Reclose> after insert mode
local reclose_visual = {} ---@type table<integer, crease.caret.Reclose> after visual mode

--- Take the marks of the folds opened off the buffer.
---@param r crease.caret.Reclose
local function unmark(r)
  if api.nvim_buf_is_valid(r.buf) then
    for _, f in ipairs(r.folds) do
      api.nvim_buf_del_extmark(r.buf, marks, f[3])
      api.nvim_buf_del_extmark(r.buf, marks, f[4])
    end
  end
end

--- Close the folds again once Vim is idle: the keys a mapping still has
--- queued (an Esc mapped to stay where it is jumps to the `^ mark, and
--- 'foldopen' has "mark") would reopen them if closed right away. Where a
--- server folds the buffer and the text has changed, the folds there are
--- then are a guess until the server has answered for the new text (a
--- line added after a fold's last is taken into it): they are closed
--- once more, by their marks, when the folds are rebuilt from the answer.
local function reclose_later(win, buf, r)
  local function here()
    return api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf
  end
  api.nvim_create_autocmd("SafeState", {
    once = true,
    callback = function()
      if not here() then
        return unmark(r)
      end
      local again = ranges.has(buf) and api.nvim_buf_get_changedtick(buf) ~= r.tick
      local row = row_of(win)
      close_again(win, buf, r, again)
      caret_at_cursor(win, buf)
      to_row(win, row)
      if not again then
        return
      end
      local id = api.nvim_create_autocmd("User", {
        pattern = "CreaseFolded",
        callback = function(ev)
          if ev.data.buf ~= buf then
            return
          end
          -- (nothing is scrolled here: the fold line is where it was put)
          if here() then
            close_again(win, buf, r)
            caret_at_cursor(win, buf)
          end
          return true -- (once)
        end,
      })
      -- (no answer that changes the folds: the marks are not kept for ever)
      vim.defer_fn(function()
        if pcall(api.nvim_del_autocmd, id) then
          unmark(r)
        end
      end, 3000)
    end,
  })
end

--- v on a closed fold: the folds hiding the cursor's line open (the
--- caret's character is where the selection starts) and visual mode
--- starts there, since a selection can't be drawn on a fold line. The
--- folds close again when visual mode ends (`viwy` is a blink).
function M.visual()
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if active(win) then
    reclose_visual[win] = reveal_in_place(win, buf)
  end
  vim.cmd("normal! v")
end

--- Visual mode ended: back in normal mode the folds close again; into
--- insert mode (`c`) they close when that ends.
local function visual_ended()
  local win = api.nvim_get_current_win()
  local r = reclose_visual[win]
  if not r then
    return
  end
  local mode = api.nvim_get_mode().mode
  if mode:match("^i") then
    reclose_visual[win] = nil
    reclose[win] = r
  elseif mode:match("^n") then
    reclose_visual[win] = nil
    reclose_later(win, api.nvim_get_current_buf(), r)
  end
end

--- Entering insert mode on a closed fold: the folds at the cursor open
--- here, level by level, before Vim opens them all at once.
local function insert_enter()
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if active(win) then
    reclose[win] = reveal_in_place(win, buf) or reclose[win]
  end
end

local function insert_leave()
  if api.nvim_get_mode().mode:find("^ni") then
    return -- (CTRL-O: one command, and the insert goes on)
  end
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local r = reclose[win]
  reclose[win] = nil
  if r and r.buf == buf then
    reclose_later(win, buf, r)
  end
end

-- windows that float at the cursor ---------------------------------------------------

--- How many columns right of where Vim has the cursor of a window the
--- caret is drawn; 0 where the window has no caret.
---@return integer
local function ahead(win)
  if not states[win] then
    return 0
  end
  return api.nvim_win_call(win, function()
    local buf = api.nvim_win_get_buf(win)
    local start = vim.fn.foldclosed(api.nvim_win_get_cursor(win)[1])
    local at, from = M.cell_at(win, buf, start)
    local cells = at and cells_of(buf, start, vim.fn.foldclosedend(start))
    if not (cells and cells[at]) then
      return 0
    end
    -- (the fold line is drawn from a column the caret keeps with 'wrap'
    -- on, and scrolls with the window with it off)
    from = vim.wo[win].wrap and (from or 0) or vim.fn.winsaveview().leftcol
    local drawn = vim.fn.getwininfo(win)[1].textoff + column_of(cells, at) - from
    return drawn - (vim.fn.wincol() - 1)
  end)
end

--- How many columns right of Vim's own cursor the caret is drawn, in the
--- current window: what a window that is to float at the caret is given
--- as its distance from the cursor (`offset_x`, of Neovim's hover). 0
--- where there is no caret.
---@return integer
function M.offset()
  return ahead(api.nvim_get_current_win())
end

--- A window has been made, and is the current one for this moment: if it
--- floats at the cursor of a window whose caret stands elsewhere on its
--- fold line, it is moved along the line by the caret's distance. Neovim
--- keeps no word of a window having been asked for at the cursor: it is
--- told by its place, which is where a hover and a diagnostic's window
--- are put: one that opens downwards in the row under the cursor, one
--- that opens upwards in the cursor's row; one that opens rightwards in
--- the cursor's column, one that opens leftwards in the column after it.
--- A window given the caret's distance by its maker is in none of those
--- places, and one placed by a position of the text is not touched.
local function float_made()
  local float = api.nvim_get_current_win()
  local made = api.nvim_win_get_config(float)
  local win = made.relative == "win" and not made.bufpos and made.win
  if not win or win == float or not api.nvim_win_is_valid(win) then
    return
  end
  local by = ahead(win)
  if by == 0 then
    return
  end
  local row, col = unpack(api.nvim_win_call(win, function()
    return { vim.fn.winline() - 1, vim.fn.wincol() - 1 }
  end))
  local anchor = made.anchor or "NW"
  local under, after = anchor:find("S") and 0 or 1, anchor:find("E") and 1 or 0
  if made.row - row == under and made.col - col == after then
    -- (a window that cannot be moved stays where it was made)
    pcall(api.nvim_win_set_config, float, { relative = "win", win = win, row = made.row, col = made.col + by })
  end
end

-- api and setup ---------------------------------------------------------------------

--- Put the cursor back at its place, if the caret still stands where the
--- fold command left it: on that cell, on a closed fold the place lies
--- in, the place's line as it was.
function M.home()
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local h = homes[win]
  homes[win] = nil
  local c, st = api.nvim_win_get_cursor(win), states[win]
  if h and st and st.cell == h.cell and c[1] == h.at[1] and c[2] == h.at[2] and stands(buf, h, c[1]) then
    vim.fn.winrestview(h.place)
    resting = h
  end
end

--- After the caret has arrived: the place a fold command has just acted
--- from is its fold's still, if the cursor is in a closed fold that place
--- lies in.
local function rest()
  local h = resting
  resting = nil
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if not (h and h.win == win and states[win]) then
    return
  end
  local at = api.nvim_win_get_cursor(win)
  if stands(buf, h, at[1]) then
    homes[win] = keep(win, buf, h.place, at)
  end
end

--- The fold commands of Vim's own that open at the cursor, by the key
--- after `z`: before one is carried out the cursor is put back.
local opens = {}
for key in ("oOvRnixXaA"):gmatch(".") do
  opens[key] = true
end

--- The caret for the cursor's position, when it's on a closed fold (after
--- a key closed one around it). `place` is where the cursor was before
--- that key (`lnum`, `col`, `curswant`), to come back to.
---@param place? { lnum: integer, col: integer, curswant: integer }
function M.refresh(place)
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  caret_at_cursor(win, buf)
  local at = api.nvim_win_get_cursor(win)
  if place and states[win] and vim.fn.foldclosed(at[1]) ~= -1 then
    -- (the column a later j or k heads for is the one the cursor was
    -- heading for where the fold closed around it, as Vim keeps it; a
    -- step along the fold line makes it the caret's own)
    head_for(at[1], at[2], 0, place.curswant)
    homes[win] = keep(win, buf, place, at)
  end
end

--- A jump (flash's) to buffer position (lnum, col) on a closed fold's
--- line: the caret onto the cell standing for it, the fold kept closed.
function M.jump(win, lnum, col)
  api.nvim_win_set_cursor(win, { lnum, col })
  caret_at_cursor(win, api.nvim_win_get_buf(win))
end

--- The caret's record for a window, for tests: nil, or where it was
--- placed and the changedtick then (validated by cell_at()).
function M.state(win)
  return states[win]
end

--- The hidden-cursor state, for tests: the 'guicursor' value it will go
--- back to, nil while shown.
function M.hidden()
  return shown_as
end

function M.setup()
  local group = api.nvim_create_augroup("crease_caret", { clear = true })
  homes, resting = {}, nil
  local folds = require("crease.folds")
  folds.fold_key, folds.acting, folds.acted = nil, nil, nil
  if config.options.caret.enabled then
    folds.fold_key = function(win, key)
      if opens[key] and win == api.nvim_get_current_win() then
        M.home()
      end
    end
    folds.acting = function()
      M.home()
      local c = vim.fn.getcurpos()
      return { lnum = c[2], col = c[3] - 1, curswant = c[5] - 1 }
    end
    folds.acted = M.refresh
  end
  if not config.options.caret.enabled then
    -- switched off: the fold line draws no caret, Vim's cursor is its
    -- own again, and 'foldopen' has its `hor` back if it was taken
    line.caret = nil
    show_cursor()
    for win in pairs(states) do
      states[win] = nil
    end
    if took_hor then
      vim.opt.foldopen:append("hor")
      took_hor = false
    end
    return
  end
  line.caret = M.cell_at -- the fold line draws the caret
  if not config.options.caret.hide_cursor then
    show_cursor() -- (hidden before this setup(), by a caret that still shows)
  end
  -- the caret walks the fold line instead
  if vim.list_contains(vim.opt.foldopen:get(), "hor") then
    vim.opt.foldopen:remove("hor")
    took_hor = true
  end
  api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      states[tonumber(ev.match)] = nil
      left[tonumber(ev.match)] = nil
      homes[tonumber(ev.match)] = nil
    end,
  })
  -- the cursor comes back as soon as the caret is gone: moved off, the
  -- text edited, the window or mode left
  api.nvim_create_autocmd("ModeChanged", {
    group = group,
    pattern = "*:no*",
    callback = function()
      local win = api.nvim_get_current_win()
      local cur = api.nvim_win_get_cursor(win)
      began = { win = win, lnum = cur[1], col = cur[2] }
    end,
  })
  -- A window of another width: a caret that was near its edge may be out
  -- of view, and is placed anew on its cell, which scrolls the fold line
  -- for it as when it went there. (The column a later j or k heads for
  -- stays.)
  api.nvim_create_autocmd("WinResized", {
    group = group,
    callback = function()
      for _, win in ipairs(vim.v.event.windows or {}) do
        local st = states[win]
        if st and api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == st.buf then
          api.nvim_win_call(win, function()
            local start = vim.fn.foldclosed(api.nvim_win_get_cursor(win)[1])
            if start == st.start and M.cell_at(win, st.buf, start) then
              local stop = vim.fn.foldclosedend(start)
              local cells = cells_of(st.buf, start, stop)
              if cells[st.cell] then
                place(win, st.buf, start, stop, cells, st.cell, vim.fn.winsaveview().curswant)
              end
            end
          end)
        end
      end
    end,
  })
  if config.options.caret.floats then
    api.nvim_create_autocmd("WinNew", { group = group, callback = float_made })
  end
  api.nvim_create_autocmd("InsertEnter", { group = group, callback = insert_enter })
  api.nvim_create_autocmd("InsertLeave", { group = group, callback = insert_leave })
  -- (Visual mode, and Select mode it may turn into)
  api.nvim_create_autocmd("ModeChanged", { group = group, pattern = "[vVsS\x16\x13]*:*", callback = visual_ended })
  -- (SafeState: a fold opened under the caret by a key that moves nothing,
  -- zo, fires none of the others. WinEnter: back in a window whose caret
  -- is still there, the cursor is hidden again.)
  local events =
    { "CursorMoved", "TextChanged", "InsertEnter", "WinLeave", "BufLeave", "ModeChanged", "SafeState", "WinEnter" }
  api.nvim_create_autocmd(events, {
    group = group,
    callback = function(ev)
      if shown_as and (ev.event == "WinLeave" or ev.event == "BufLeave" or not on_caret()) then
        show_cursor()
      elseif not shown_as and ev.event == "WinEnter" and config.options.caret.hide_cursor and on_caret() then
        hide_cursor(api.nvim_get_current_win())
      end
      if ev.event == "CursorMoved" then
        arrive()
        rest()
      elseif ev.event == "SafeState" then
        resting = nil -- (the command is done, and moved no cursor)
      end
    end,
  })
end

return M
