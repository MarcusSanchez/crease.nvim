-- The options, with their defaults. The user's are merged over them once
-- they are checked (crease.config.validate): those given to setup(), or
-- those of the global variable that is read where setup() gave none.
local M = {}

local validate = require("crease.config.validate").validate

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
---@field skip_window fun(win: integer): boolean the windows that are not the user's view of a file: what is closed in one is not kept, and nothing is closed again in it

---@class crease.Line
---@field enabled boolean draw closed folds as a line of code; off leaves 'foldtext' alone
---@field go_error_check boolean Go: a folded error check reads as the one line it is, `if err != nil { return err }`

---@class crease.KeywordsOption a language's keywords as setup() takes them: lists of words
---@field open? string[] the words that open a block
---@field close? string[] the words that close one
---@field lead? string[] the words a closing line starts with; those of `close` where not given
---@field head? string[] the words that end a statement's head where it wrapped before them

---@class crease.LanguageOption a language as setup() takes it
---@field keywords? crease.KeywordsOption|false the words that delimit its blocks; false for none
---@field treesitter? crease.Supplement|false the regions treesitter adds to its server's folds; false for none
---@field comment? string[] what begins a comment that runs to the end of its line
---@field strings? string[] the quote marks a string stands between

---@class crease.Caret
---@field enabled boolean a caret that walks the fold line
---@field hide_cursor boolean hide Vim's own cursor while the caret shows
---@field floats boolean a floating window made at the cursor is moved to the caret
---@field cross boolean a word motion crosses over a fold whose dots it meets and leaves it closed, unless its key says otherwise; false: it opens the fold and goes on inside

---@class crease.Search
---@field visit boolean a search opens a fold only while the cursor is in it
---@field unfold boolean while a search's matches are highlighted, every closed fold that hides one is open
---@field limit integer a pattern on more lines than this unfolds nothing; 0 for no limit

---@class crease.Integrations
---@field flash "auto"|boolean

---@alias crease.Key string|string[]|false a key, several, or none
---@alias crease.CaretKey boolean|string|{ [1]: string?, key: string?, cross: boolean? } the key itself, the key it stands for (first in the table, or by the name `key`), or that with whether its motion opens the dots it meets; false for none

---@class crease.Keys
---@field toggle crease.Key `za`: open the closed fold at the cursor, else close the region
---@field close crease.Key `zc`
---@field toggle_all crease.Key `zA`
---@field close_all crease.Key `zC`
---@field caret table<string, crease.CaretKey>|false the caret's keys, by the key pressed

---@class crease.Config
---@field sources crease.Sources
---@field options crease.Options
---@field close_imports boolean close import runs when a file opens
---@field level_comments boolean the commands that close by level (`zm`, `zM`) close comments too; off, a comment is closed only by a key pressed on it
---@field persist crease.Persist
---@field line crease.Line
---@field languages table<string, crease.LanguageOption> languages added to the built-in ones or given anew, by filetype
---@field caret crease.Caret
---@field search crease.Search
---@field integrations crease.Integrations
---@field keys crease.Keys|false the keys mapped in Normal mode; false for none
M.defaults = {
  sources = { lsp = true, treesitter = true, indent = true },
  options = { foldexpr = true, foldlevel = true, foldtext = true },
  close_imports = true,
  level_comments = false,
  persist = {
    enabled = true,
    dir = vim.fn.stdpath("state") .. "/crease",
    skip_window = function(win)
      return vim.api.nvim_win_get_config(win).relative ~= ""
    end,
  },
  line = { enabled = true, go_error_check = true },
  languages = {},
  caret = { enabled = true, hide_cursor = true, cross = false, floats = true },
  search = { visit = true, unfold = true, limit = 1000 },
  integrations = { flash = "auto" },
  keys = {
    toggle = "za",
    close = "zc",
    toggle_all = "zA",
    close_all = "zC",
    caret = {
      h = true,
      l = true,
      ["<Left>"] = true,
      ["<Right>"] = true,
      ["<BS>"] = true,
      ["<Space>"] = true,
      ["0"] = true,
      ["^"] = true,
      _ = true,
      ["<Bar>"] = true,
      ["$"] = true,
      ["<Home>"] = true,
      ["<End>"] = true,
      w = true,
      b = true,
      e = true,
      ge = true,
      W = true,
      B = true,
      E = true,
      gE = true,
      x = true,
      X = true,
      r = true,
      v = true,
    },
  },
}

---@type crease.Config
M.options = vim.deepcopy(M.defaults)

--- Whether the options have been given: by setup(), or by the global
--- variable.
M.configured = false

--- The options given, as they were given: what somebody asked for is
--- told from what is so by default.
---@type table
M.given = {}

--- What gave the options: `setup()`, or the global variable that is read
--- where setup() was given none (`vim.g.crease`). Nil where nothing has.
---@type string?
M.from = nil

--- Replace the options with the defaults and `opts` over them. What is no
--- option raises an error, and changes nothing.
---@param opts? table
---@param from? string what gives them, where that is not setup()
---@return crease.Config
function M.set(opts, from)
  if opts ~= nil and type(opts) ~= "table" then
    error("crease: setup() takes a table of options, not a " .. type(opts), 0)
  end
  opts = vim.deepcopy(opts or {})
  validate(opts, M.defaults, "")
  if type(opts.options) == "boolean" then
    opts.options = { foldexpr = opts.options, foldlevel = opts.options, foldtext = opts.options }
  end
  M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
  M.given = vim.deepcopy(opts)
  M.configured, M.from = true, from or "setup()"
  return M.options
end

--- Whether the global variable's function is being called (a setup()
--- called inside it does not ask for the variable again).
local asking = false

--- Set the options to those a global variable holds (`vim.g.crease`: a
--- table of them, or a Lua function that gives one), where it is set. The plugin
--- asks as it starts by itself with no options given, and setup() where
--- it is given none. What is refused of them is raised with the
--- variable's name in it.
---@return boolean? taken
function M.set_from_variable()
  local given = vim.g.crease
  if given == nil or asking then
    return
  end
  if type(given) == "function" then
    asking = true
    local gave, got = pcall(given)
    asking = false
    if not gave then
      error("crease: `vim.g.crease` raised an error: " .. tostring(got), 0)
    end
    given = got
  end
  if type(given) ~= "table" then
    local what = "crease: `vim.g.crease` is to be a table of options, or a function that gives one, not a %s"
    error(what:format(type(given)), 0)
  end
  local ok, err = pcall(M.set, given, "vim.g.crease")
  if not ok then
    error((tostring(err):gsub("^crease: `", "crease: `vim.g.crease.", 1)), 0)
  end
  return true
end

return M
