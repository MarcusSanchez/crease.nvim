-- The dots of a fold line, stepped onto: what they hide is opened, and
-- nothing else of the fold.
local M = {}

local api = vim.api
local folds = require("crease.window.folds")
local placing = require("crease.caret.place")
local ranges = require("crease.ranges")
local record = require("crease.caret.record")
local the_cells = require("crease.caret.cells")
local place = placing.place
local homes = record.homes
local cells_of, first_text, nearest = the_cells.cells_of, the_cells.first_text, the_cells.nearest
local segments, visible = the_cells.segments, the_cells.visible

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
      local short = closed ~= -1 and ranges.is_leftover(buf, closed, vim.fn.foldclosedend(mine.first))
      if closed == -1 or (closed > mine.fold_s and not short) then
        break
      end
      vim.cmd(("silent! %dfoldopen"):format(mine.first))
    end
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

M.open_segment, M.open_end = open_segment, open_end

return M
