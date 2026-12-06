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
---@alias crease.CaretKey boolean|string|{ [1]: string?, cross: boolean? } the key itself, the key it stands for, or that with whether its motion opens the dots it meets; false for none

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

--- Whether setup() has been called.
M.configured = false

--- What setup() was given, as it was given: what somebody asked for is
--- told from what is so by default.
---@type table
M.given = {}

--- What a value is called in a message.
local function a(value)
  local kind = type(value)
  if value == nil or kind == "boolean" then
    return value == nil and "nothing" or tostring(value)
  end
  return (kind == "string" and ("%q"):format(value)) or (kind == "table" and "a table") or ("a " .. kind)
end

--- Raise an error for the first thing in `languages` that is no language
--- as setup() takes one: named by its filetype, its keywords as lists of
--- words, what treesitter adds as queries (either of the two false for
--- none), its comment leaders and its quote marks as lists.
local function validate_languages(languages)
  local function wrong(full, wanted, value)
    error(("crease: `%s` is to be %s, not %s"):format(full, wanted, a(value)), 0)
  end
  --- Every name in the table is one of those known.
  local function parts(given, full, known)
    for name in pairs(given) do
      if not vim.list_contains(known, name) then
        error(("crease: `%s.%s` is not an option"):format(full, tostring(name)), 0)
      end
    end
  end
  for filetype, language in pairs(languages) do
    if type(filetype) ~= "string" then
      error(("crease: `languages` is to name each language by its filetype, not by a %s"):format(type(filetype)), 0)
    end
    local full = "languages." .. filetype
    if type(language) ~= "table" then
      wrong(full, "a table", language)
    end
    parts(language, full, { "keywords", "treesitter", "comment", "strings" })
    for _, name in ipairs({ "comment", "strings" }) do
      local list, at = language[name], full .. "." .. name
      if list ~= nil and not (type(list) == "table" and vim.islist(list)) then
        wrong(at, "a list", list)
      end
      for index, item in ipairs(list or {}) do
        -- (a leader that begins with a letter would be found inside words)
        local wanted = name == "comment" and "what begins a comment (no letter first)" or "one quote mark"
        if type(item) ~= "string" or not item:match(name == "comment" and "^[^%w%s]%S*$" or "^%p$") then
          wrong(("%s[%d]"):format(at, index), wanted, item)
        end
      end
    end
    local keywords, treesitter = language.keywords, language.treesitter
    if keywords ~= nil and keywords ~= false then
      local sets = { "open", "close", "lead", "head" }
      if type(keywords) ~= "table" then
        wrong(full .. ".keywords", "a table or false", keywords)
      end
      parts(keywords, full .. ".keywords", sets)
      for _, set in ipairs(sets) do
        local words, at = keywords[set], ("%s.keywords.%s"):format(full, set)
        if words ~= nil and not (type(words) == "table" and vim.islist(words)) then
          wrong(at, "a list of words", words)
        end
        -- (a name, as a word is found in a line: letters, digits and `_`,
        -- and no digit first)
        for index, word in ipairs(words or {}) do
          if type(word) ~= "string" or not word:match("^[%a_][%w_]*$") then
            wrong(("%s[%d]"):format(at, index), "a name", word)
          end
        end
      end
    end
    if treesitter ~= nil and treesitter ~= false then
      local at = full .. ".treesitter"
      if type(treesitter) ~= "table" then
        wrong(at, "a table or false", treesitter)
      end
      parts(treesitter, at, { "nodes", "runs", "spans", "sections", "alone" })
      for _, name in ipairs({ "nodes", "spans", "sections" }) do
        if treesitter[name] ~= nil and type(treesitter[name]) ~= "string" then
          wrong(("%s.%s"):format(at, name), "a string", treesitter[name])
        end
      end
      if treesitter.alone ~= nil and type(treesitter.alone) ~= "boolean" then
        wrong(at .. ".alone", "true or false", treesitter.alone)
      end
      local runs = treesitter.runs
      if runs ~= nil then
        if type(runs) ~= "table" then
          wrong(at .. ".runs", "a table", runs)
        end
        parts(runs, at .. ".runs", { "query", "kind" })
        for _, name in ipairs({ "query", "kind" }) do
          if type(runs[name]) ~= "string" then
            wrong(("%s.runs.%s"):format(at, name), "a string", runs[name])
          end
        end
      end
    end
  end
end

--- Raise an error for the first thing in `keys` that is no key as setup()
--- takes one: false for no key at all; each command a key, a list of
--- keys or false; the caret's a table from the key pressed to true, false,
--- the key it stands for, or a table of that and `cross`.
---@param defaults table the default keys: a command is one of theirs
local function validate_keys(keys, defaults)
  local function wrong(full, wanted, value)
    error(("crease: `%s` is to be %s, not %s"):format(full, wanted, a(value)), 0)
  end
  if keys == false then
    return
  elseif type(keys) ~= "table" then
    wrong("keys", "a table or false", keys)
  end
  for command, lhs in pairs(keys) do
    local full = "keys." .. tostring(command)
    if command == "caret" then
      if lhs ~= false and type(lhs) ~= "table" then
        wrong(full, "a table or false", lhs)
      end
      for key, to in pairs(lhs or {}) do
        local at = ("%s[%s]"):format(full, a(key))
        if type(key) ~= "string" or key == "" then
          wrong(full, "a table from a key to what it does", lhs)
        elseif type(to) == "table" then
          for part, value in pairs(to) do
            if
              not (
                (part == 1 and type(value) == "string" and value ~= "")
                or (part == "cross" and type(value) == "boolean")
              )
            then
              wrong(at, "true, false, a key, or { key, cross = true or false }", to)
            end
          end
        elseif not (type(to) == "boolean" or (type(to) == "string" and to ~= "")) then
          wrong(at, "true, false, a key, or { key, cross = true or false }", to)
        end
      end
    elseif defaults[command] == nil then
      error(("crease: `%s` is not an option"):format(full), 0)
    else
      local list = type(lhs) == "table" and lhs or { lhs }
      if lhs ~= false and (#list == 0 or not vim.islist(list)) then
        wrong(full, "a key, a list of keys, or false", lhs)
      end
      for _, one in ipairs(lhs ~= false and list or {}) do
        if type(one) ~= "string" or one == "" then
          wrong(full, "a key, a list of keys, or false", lhs)
        end
      end
    end
  end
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
    elseif full == "persist.dir" then
      -- (a variable that is not set stays in the path as it is written, and
      -- a directory of that name would be made wherever Neovim happens
      -- to be; so would one of a path that starts nowhere)
      local path = type(value) == "string" and vim.fs.normalize(value)
      if not path then
        wrong("a string")
      elseif path:find("$", 1, true) then
        error(("crease: `%s` names a variable that is not set: %s"):format(full, a(value)), 0)
      elseif not (path:match("^/") or path:match("^%a:")) then
        error(("crease: `%s` is to be a full path, not %s"):format(full, a(value)), 0)
      end
    elseif full == "keys" then
      validate_keys(value, default)
    elseif full == "search.limit" then
      if type(value) ~= "number" or value < 0 or value % 1 ~= 0 then
        wrong("a whole number, 0 or more", type(value) == "number" and tostring(value) or a(value))
      end
    elseif full == "integrations.flash" then
      if value ~= "auto" and type(value) ~= "boolean" then
        wrong('"auto", true or false', a(value))
      end
    elseif type(default) == "table" then
      if full == "options" and type(value) == "boolean" then -- all of them, or none
      elseif type(value) ~= "table" then
        wrong("a table")
      elseif full == "languages" then
        validate_languages(value)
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
  M.given = vim.deepcopy(opts)
  M.configured = true
  return M.options
end

return M
