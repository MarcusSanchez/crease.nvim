-- What is kept of a file's folds: the file they are kept in, what of
-- its contents is an entry, and a window's closed folds as entries.
local M = {}

local config = require("crease.config")
local folds = require("crease.window.folds")

--- The directory of the options, a `~` or a variable in it read.
local function dir()
  return vim.fs.normalize(config.options.persist.dir)
end

--- The file a buffer's folds are kept in: named by the buffer's path, its
--- separators made `%`. By a hash of the path where that name would not do:
--- longer than a file's name may be (255 bytes on most systems), or not
--- telling two paths apart (a `%` in the path; off Windows a `:` or a `\`
--- too, which are separators there and characters of a name elsewhere).
local function state_file(buf)
  local path = vim.api.nvim_buf_get_name(buf)
  local name = path:gsub("[/\\:]", "%%")
  local mixed = path:find("%", 1, true) or (vim.fn.has("win32") == 0 and path:find("[\\:]"))
  if mixed or #name > 200 then
    name = vim.fn.sha256(path)
  end
  return dir() .. "/" .. name .. ".json"
end

---@class crease.persist.Fold
---@field start integer 1-based first line
---@field stop integer 1-based last line
---@field head string first line's text (for relocation)
---@field hash string sha256 of the folded lines

--- What of a state file's contents is an entry. The rest (another
--- program's, half a write) is passed over.
---@return crease.persist.Fold[]
local function entries(saved)
  local whole = {}
  for _, fold in ipairs(type(saved) == "table" and saved or {}) do
    if
      type(fold) == "table"
      and type(fold.start) == "number"
      and type(fold.stop) == "number"
      and fold.start % 1 == 0
      and fold.stop % 1 == 0
      and fold.start >= 1
      and fold.stop >= fold.start
      and type(fold.head) == "string"
      and type(fold.hash) == "string"
    then
      whole[#whole + 1] = fold
    end
  end
  return whole
end

---@return crease.persist.Fold
local function fold_entry(start, stop)
  local lines = vim.api.nvim_buf_get_lines(0, start - 1, stop, false)
  return { start = start, stop = stop, head = lines[1], hash = vim.fn.sha256(table.concat(lines, "\n")) }
end

--- Closed folds in the window, counting a fold a search has opened for
--- the moment as closed. With `deep`, one closed inside a closed fold is
--- among them (each closed fold is opened to look, and closed as it was),
--- before the fold that holds it; the rest are in the file's order.
---@param deep boolean
---@return crease.persist.Fold[]
local function closed_folds(win, deep)
  local list = folds.closed(win, deep)
  -- (a fold before those inside it, whatever order they were found in;
  -- then each one written when the next lies beyond it)
  table.sort(list, folds.by_start)
  local written = {}
  vim.api.nvim_win_call(win, function()
    local holding = {} ---@type crease.Fold[] the folds the next one may lie inside, outermost first
    local function write_innermost()
      local fold = table.remove(holding)
      written[#written + 1] = fold_entry(fold.start, fold.stop)
    end
    for _, fold in ipairs(list) do
      while #holding > 0 and fold.start > holding[#holding].stop do
        write_innermost()
      end
      holding[#holding + 1] = fold
    end
    while #holding > 0 do
      write_innermost()
    end
  end)
  return written
end

M.dir, M.state_file, M.entries, M.closed_folds = dir, state_file, entries, closed_folds

return M
