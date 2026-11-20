-- The options, with their defaults. `setup()` merges the user's over them.
local M = {}

---@class crease.Sources where folds come from, in order of preference
---@field lsp boolean the language server's folding ranges
---@field treesitter boolean treesitter's fold queries
---@field indent boolean indentation, in files with no parser

---@class crease.Options which Vim options setup() takes over; false for none of them
---@field foldexpr boolean 'foldmethod' and 'foldexpr', in each window a file is shown in, unless it folds a way somebody chose
---@field foldlevel boolean 'foldlevel' to 99 in a window as it is taken, if it is still 0: its folds start open

---@class crease.Persist
---@field enabled boolean closed folds survive closing the file
---@field dir string where they are kept, one file per path

---@class crease.Line
---@field enabled boolean draw the fold line; off leaves 'foldtext' alone

---@class crease.Caret
---@field enabled boolean a caret that walks the fold line
---@field hide_cursor boolean hide Vim's own cursor while the caret shows

---@class crease.Search
---@field visit boolean a search opens a fold only while the cursor is in it

---@class crease.Integrations
---@field flash "auto"|boolean

---@class crease.Config
---@field sources crease.Sources
---@field options crease.Options
---@field close_imports boolean close import runs when a file opens
---@field persist crease.Persist
---@field line crease.Line
---@field caret crease.Caret
---@field search crease.Search
---@field integrations crease.Integrations
M.defaults = {
  sources = { lsp = true, treesitter = true, indent = true },
  options = { foldexpr = true, foldlevel = true },
  close_imports = true,
  persist = { enabled = true, dir = vim.fn.stdpath("state") .. "/crease" },
  line = { enabled = true },
  caret = { enabled = true, hide_cursor = true },
  search = { visit = true },
  integrations = { flash = "auto" },
}

---@type crease.Config
M.options = vim.deepcopy(M.defaults)

--- Replace the options with the defaults and `opts` over them.
---@param opts? table
---@return crease.Config
function M.set(opts)
  opts = vim.deepcopy(opts or {})
  if opts.options == false then
    opts.options = { foldexpr = false, foldlevel = false }
  end
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
  return M.options
end

return M
