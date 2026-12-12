-- The buffer as it is drawn, for the caret's word motions: a copy of its
-- lines in which each closed fold is the one line its fold line shows,
-- with the way from a line of the buffer to a line of the copy and back,
-- and a scratch buffer to run a motion in.
local M = {}

local api = vim.api
local the_cells = require("crease.caret.cells")
local cells_of, visible = the_cells.cells_of, the_cells.visible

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
  -- (what `run` raises is carried over the API's call, which makes a
  -- string of whatever is raised across it, and is raised again here
  -- as it was)
  local raised ---@type { [1]: any }?
  local c = api.nvim_buf_call(scratch, function()
    -- (the copy is plain text. Its window may fold all the same, by the
    -- options of the window it was made from, and a motion goes over a
    -- closed fold as over one line.)
    vim.cmd("noautocmd setlocal nofoldenable")
    api.nvim_win_set_cursor(0, { lnum, col })
    local ok, err = pcall(run)
    if not ok then
      raised = { err }
      return
    end
    return api.nvim_win_get_cursor(0)
  end)
  if raised then
    error(raised[1], 0)
  end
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

M.copy_with, M.run_in_copy, M.drawn = copy_with, run_in_copy, drawn

return M
