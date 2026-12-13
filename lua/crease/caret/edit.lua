-- Editing on the caret: `x`, `X` and `r` on the character it stands
-- for, the fold left closed, and `.` made to repeat them.
local M = {}

local api = vim.api
local guard = require("crease.guard")
local placing = require("crease.caret.place")
local record = require("crease.caret.record")
local revealing = require("crease.caret.reveal")
local the_cells = require("crease.caret.cells")
local say = guard.say
local place, head_for = placing.place, placing.head_for
local homes, active, current_cell = record.homes, record.active, record.current_cell
local reveal, close_again = revealing.reveal, revealing.close_again
local cells_of, visible, nearest = the_cells.cells_of, the_cells.visible, the_cells.nearest

--- Whether what was typed after r is no character to put into a line: a
--- special key (an arrow, Backspace) or a control character, but a tab.
local function no_character(ch)
  local byte = ch:byte()
  return not byte or byte == 128 or (#ch == 1 and (byte < 32 or byte == 127) and ch ~= "\t")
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

--- Vim's own key, where the caret has no part (off a closed fold, or in
--- a window with no caret): run as it is, with its count, its register
--- and the character typed after `r`. An error of Vim's is said as Vim
--- says it; a key that changed the text is made for `.` to repeat
--- (`plant`).
---@param reg string from register()
local function vims(buf, key, ch, count, reg)
  local tick = api.nvim_buf_get_changedtick(buf)
  local ok, err = pcall(vim.cmd, "normal! " .. reg .. count .. key .. (ch or ""))
  if not ok then
    return say(err)
  end
  -- (a key that changed nothing is no edit to repeat: an r Vim refused)
  if api.nvim_buf_get_changedtick(buf) ~= tick then
    plant(key, ch, reg, count)
  end
end

--- The characters a key changes on a fold's line: the first cell of the
--- first of them, and how many they are. Nothing where the key changes
--- none.
---@param at integer the caret's cell, by its place among `cells`
---@return integer? first, integer? n
local function to_change(cells, at, key, count)
  local cell = cells[at]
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
  return first, n
end

--- The caret after an edit made on a fold's line: placed on the
--- character Vim's cursor would be on, or on the nearest drawn before
--- it. None is placed where no closed fold begins on the fold's first
--- line any more, or nothing is drawn at or before that character.
---@param start integer the fold's first line
---@param cell table the caret's cell before the edit
---@param first integer the first cell of the characters changed (`to_change`)
---@param n integer how many were changed
local function place_after_edit(win, buf, start, cell, first, n, key)
  if vim.fn.foldclosed(start) ~= start then
    return -- (the change left no fold to close there: no caret)
  end
  local stop = vim.fn.foldclosedend(start)
  local cells = cells_of(buf, start, stop)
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
    return vims(buf, key, ch, count, reg)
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
  local first, n = to_change(cells, at, key, count)
  if not first then
    -- (an r with fewer characters drawn after the caret than its count
    -- replaces none, and the key fails as Vim's own does on a line too
    -- short for it: what was typed after it is dropped. An X with nothing
    -- before it does not fail, as Vim's does not.)
    if key == "r" then
      guard.fail()
    end
    return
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
  place_after_edit(win, buf, start, cell, first, n, key)
end

--- x / X / r on a caret, and Vim's own off a closed fold: with the count
--- and the register typed. `.` repeats it.
local function edit(key)
  local ch
  if key == "r" then
    -- (CTRL-C while the character is awaited raises: the `r` is given up,
    -- as Vim's own is)
    local read, char = pcall(vim.fn.getcharstr)
    if not read or char == "\27" then
      return
    end
    ch = char
  end
  apply(key, ch, vim.v.count1, register())
end

--- The same as a key runs it: a fault of the plugin's own in it is kept
--- and said once, and the key fails as a key of Vim's fails.
---@param key string `x`, `X` or `r`
function M.edit(key)
  guard.key("the caret's edit by " .. key, edit, key)
end

--- Where the cursor was when an operator began: on a closed fold the
--- operator starts from the fold's first line, and by the time its
--- function is called the cursor is there.
local began ---@type { win: integer, lnum: integer, col: integer }?

--- An operator has begun: where the cursor is, noted.
local function operator_began()
  local win = api.nvim_get_current_win()
  local cur = api.nvim_win_get_cursor(win)
  began = { win = win, lnum = cur[1], col = cur[2] }
end

--- What `.` runs after an edit (it is the 'operatorfunc'): the edit again,
--- with the count and the register `.` has, where the cursor was when `.`
--- was pressed.
local function again()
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

--- (The 'operatorfunc' itself: the same, as a key runs it.)
function M.again()
  guard.key("the caret's edit repeated", again)
end

M.operator_began = operator_began

return M
