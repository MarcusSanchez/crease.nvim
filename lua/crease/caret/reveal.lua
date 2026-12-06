-- The folds over the cursor's place opened level by level, and closed
-- again exactly, with the cursor's line kept on its row of the window.
local M = {}

local api = vim.api
local ranges = require("crease.ranges")
local record = require("crease.caret.record")
local trace = record.tracing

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
  local folds = require("crease.window.folds")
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

M.marks, M.reveal, M.close_again = marks, reveal, close_again
M.row_of, M.to_row, M.reveal_in_place = row_of, to_row, reveal_in_place

return M
