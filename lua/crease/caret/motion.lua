-- The motions along a fold line: a step from cell to cell, a place of
-- the line gone to, a word motion run over the buffer as it is drawn; a
-- key that fails as Vim's own does; and whether the caret has any part
-- in a motion at all (`plain`). And `hor`, which the caret takes out of
-- 'foldopen' for them.
local M = {}

local api = vim.api
local config = require("crease.config")
local dots = require("crease.caret.dots")
local guard = require("crease.guard")
local placing = require("crease.caret.place")
local record = require("crease.caret.record")
local the_cells = require("crease.caret.cells")
local the_copy = require("crease.caret.copy")
local open_segment, open_end = dots.open_segment, dots.open_end
local place = placing.place
local states, active, current_cell = record.states, record.active, record.current_cell
local cells_of, visible, dim = the_cells.cells_of, the_cells.visible, the_cells.dim
local hides_nothing, cell_in = the_cells.hides_nothing, the_cells.cell_in
local nearest, first_text = the_cells.nearest, the_cells.first_text
local fail = guard.fail -- (a key that cannot be carried out fails as Vim has one fail)
local copy_with, run_in_copy, drawn = the_copy.copy_with, the_copy.run_in_copy, the_copy.drawn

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

--- A word motion's way over a fold line it landed on: from the caret's
--- cell when it started on this fold line (`start`, `at`), else from
--- beyond the end it came in by, to the cell it landed on (`target`).
--- The first hidden cell on the way, the target itself included, is a
--- ` ... ` crossed: handed back, with the way's direction. None is
--- crossed without `opens`, and a blank that hides nothing is none.
---@param real integer[] the place in the buffer the motion started from
---@param landed crease.caret.Drawn the fold line landed on
---@return integer? crossed, integer dir
local function dots_on_the_way(start, at, real, landed, target, opens)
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
  return crossed, dir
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
      local crossed, dir = dots_on_the_way(start, at, real, landed, target, opens)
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

--- Whether Vim's own key, run for the user, was carried out. Vim drops
--- what follows a key that fails, so a command put after the key in the
--- same run is reached only if the key did not fail.
local carried = true
local reached = api.nvim_replace_termcodes("<Cmd>lua require('crease.caret').reached()<CR>", true, false, true)
function M.reached()
  carried = true
end

--- Whether `hor` was taken out of 'foldopen' here, to be given back.
local took_hor = false

--- Take `hor` out of 'foldopen', if it is there: the caret walks the
--- fold line instead.
local function take_hor()
  if vim.list_contains(vim.opt.foldopen:get(), "hor") then
    vim.opt.foldopen:remove("hor")
    took_hor = true
  end
end

--- Give `hor` back to 'foldopen', if it was taken out here.
local function give_hor()
  if took_hor then
    vim.opt.foldopen:append("hor")
    took_hor = false
  end
end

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

--- A motion in a window with no caret: run as it is. Vim's own key that
--- was not carried out fails as that key does (`fail`); carried out, the
--- closed fold the cursor is in is opened where Vim would open it for
--- the key typed (`unfolds`).
---@param name string the key, by the name Neovim gives it
---@param run fun() performs the motion in the current window
local function move_without_caret(win, name, run)
  local was = api.nvim_win_get_cursor(win)
  run()
  if not carried then
    fail()
  elseif unfolds(name, was, win) then
    vim.cmd("silent! foldopen!")
  end
end

--- A motion from an open line, in a window with a caret. A step, or a
--- key that goes to a place of the line, is run as it is, and a step
--- that wrapped onto a closed fold is handed to `land`; any other key
--- is a word motion (`word`). Vim's own key that was not carried out
--- fails as that key does (`fail`).
---@param name string the key, by the name Neovim gives it
---@param step? table what `steps` has for the key, where it steps a character
---@param run fun() performs the motion in the current window
---@param opens boolean a word motion opens the dots it meets
local function move_from_open_line(win, buf, name, step, run, opens)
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
end

--- The caret sent to a cell of its fold line: onto the cell where it is
--- drawn. One that is not drawn is passed over or handed to
--- `open_segment`, which opens what a cell hides.
---@param at integer the caret's cell
---@param target integer the cell to go to
local function go_to_cell(win, buf, start, stop, cells, at, target)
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
local function motion(key, run, cross)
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
      -- (an error of Vim's own for the key is Vim's: said as Vim says it)
      local keys = (count > 0 and count or typed == " " and 1 or "") .. typed .. reached
      local ok, err = pcall(vim.cmd, "normal! " .. keys)
      if not ok then
        guard.say(err)
      end
    end
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if not active(win) then
    move_without_caret(win, name, run)
    return
  end
  local lnum = api.nvim_win_get_cursor(win)[1]
  local start = vim.fn.foldclosed(lnum)
  local step = steps[name]
  if start == -1 then
    move_from_open_line(win, buf, name, step, run, opens)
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
  go_to_cell(win, buf, start, stop, cells, at, target)
end

--- The motion of a key (`motion`, above), as a key runs it. A fault of
--- the plugin's own in it is kept and said once, and the key fails as a
--- key of Vim's fails; what a `run` of the user's own raises is theirs,
--- and is raised to them.
---@param key string as typed, or by its name (`"<Left>"`)
---@param run? fun() performs the motion in the current window
---@param cross? boolean a word motion crosses over a fold whose dots it meets, and leaves it closed
function M.motion(key, run, cross)
  guard.key("the caret's motion by " .. key, motion, key, run and guard.theirs(run), cross)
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

M.take_hor, M.give_hor = take_hor, give_hor

return M
