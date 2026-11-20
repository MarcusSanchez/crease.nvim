-- The options, with their defaults. `setup()` merges the user's over them.
local M = {}

---@class crease.Sources where folds come from, in order of preference
---@field lsp boolean the language server's folding ranges
---@field treesitter boolean treesitter's fold queries
---@field indent boolean indentation, in files with no parser

---@class crease.Options which Vim options setup() takes over; false for none of them
---@field foldexpr boolean 'foldmethod' and 'foldexpr', in each window a file is shown in, unless it folds a way somebody chose
---@field foldlevel boolean 'foldlevel' to 99 in a window as it is taken, if it is still 0: its folds start open
---@field foldtext boolean 'foldtext', in each window that folds the plugin's way, unless it has one of its own

---@class crease.Persist
---@field enabled boolean closed folds survive closing the file
---@field dir string where they are kept, one file per path

---@class crease.Line
---@field enabled boolean draw closed folds as a line of code; off leaves 'foldtext' alone
---@field go_error_check boolean Go: a folded error check reads as the one line it is, `if err != nil { return err }`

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
  options = { foldexpr = true, foldlevel = true, foldtext = true },
  close_imports = true,
  persist = { enabled = true, dir = vim.fn.stdpath("state") .. "/crease" },
  line = { enabled = true, go_error_check = true },
  caret = { enabled = true, hide_cursor = true },
  search = { visit = true },
  integrations = { flash = "auto" },
}

---@type crease.Config
M.options = vim.deepcopy(M.defaults)

--- Whether setup() has been called.
M.configured = false

--- What a value is called in a message.
local function a(value)
  local kind = type(value)
  return (kind == "string" and ("%q"):format(value)) or (kind == "table" and "a table") or ("a " .. kind)
end

--- Raise an error for the first thing in `opts` that is no option: a name
--- there is none of, or a value of another kind than the default's.
local function validate(opts, defaults, path)
  for name, value in pairs(opts) do
    local full, default = path .. tostring(name), defaults[name]
    local function wrong(wanted, got)
      error(("crease: `%s` is to be %s, not %s"):format(full, wanted, got or ("a " .. type(value))), 0)
    end
    if default == nil then
      error(("crease: `%s` is not an option"):format(full), 0)
    elseif full == "integrations.flash" then
      if value ~= "auto" and type(value) ~= "boolean" then
        wrong('"auto", true or false', a(value))
      end
    elseif type(default) == "table" then
      if full == "options" and type(value) == "boolean" then -- all of them, or none
      elseif type(value) ~= "table" then
        wrong("a table")
      else
        validate(value, default, full .. ".")
      end
    elseif type(default) == "boolean" then
      if type(value) ~= "boolean" then
        wrong("true or false")
      end
    elseif type(value) ~= type(default) then
      wrong("a " .. type(default))
    end
  end
end

--- Replace the options with the defaults and `opts` over them. What is no
--- option raises an error, and changes nothing.
---@param opts? table
---@return crease.Config
function M.set(opts)
  if opts ~= nil and type(opts) ~= "table" then
    error("crease: setup() takes a table of options, not a " .. type(opts), 0)
  end
  opts = vim.deepcopy(opts or {})
  validate(opts, M.defaults, "")
  if type(opts.options) == "boolean" then
    opts.options = { foldexpr = opts.options, foldlevel = opts.options, foldtext = opts.options }
  end
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
  M.configured = true
  return M.options
end

return M
