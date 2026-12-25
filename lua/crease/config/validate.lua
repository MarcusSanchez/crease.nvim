-- The options as they are given (to setup(), or in the global variable
-- the plugin reads where setup() gives none), checked against the defaults: the
-- first thing that is no option, or no value an option takes, raises an
-- error that names it.
local M = {}

--- What a value is called in a message.
local function a(value)
  local kind = type(value)
  if value == nil or kind == "boolean" then
    return value == nil and "nothing" or tostring(value)
  end
  return (kind == "string" and ("%q"):format(value)) or (kind == "table" and "a table") or ("a " .. kind)
end

--- Raise the error for what is not as it is to be: by its full name, with
--- what is wanted and what was given.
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

--- Raise an error for the first thing in a language's `comment` or
--- `strings` that is not as it is to be: each a list, of what begins a
--- comment and of quote marks of one character each.
---@param full string the language's full name among the options
local function validate_syntax(language, full)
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
end

--- Raise an error for the first thing in a language's `keywords` that is
--- not as it is to be: a table of none but the four sets, each a list
--- of names.
---@param full string the language's full name among the options
local function validate_keywords(keywords, full)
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

--- Raise an error for the first thing in a language's `treesitter` that
--- is not as it is to be: a table of queries (`nodes`, `spans`,
--- `sections`: strings), of `runs` (a query and a kind) and of `alone`
--- (true or false).
---@param full string the language's full name among the options
local function validate_treesitter(treesitter, full)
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

--- Raise an error for the first thing in `languages` that is no language
--- as setup() takes one: named by its filetype, its keywords as lists of
--- words, what treesitter adds as queries (either of the two false for
--- none), its comment leaders and its quote marks as lists.
local function validate_languages(languages)
  for filetype, language in pairs(languages) do
    if type(filetype) ~= "string" then
      error(("crease: `languages` is to name each language by its filetype, not by a %s"):format(type(filetype)), 0)
    end
    local full = "languages." .. filetype
    if type(language) ~= "table" then
      wrong(full, "a table", language)
    end
    parts(language, full, { "keywords", "treesitter", "comment", "strings" })
    validate_syntax(language, full)
    local keywords, treesitter = language.keywords, language.treesitter
    if keywords ~= nil and keywords ~= false then
      validate_keywords(keywords, full)
    end
    if treesitter ~= nil and treesitter ~= false then
      validate_treesitter(treesitter, full)
    end
  end
end

--- Raise an error for the first thing in `keys` that is no key as setup()
--- takes one: false for no key at all; each command a key, a list of
--- keys or false; the caret's a table from the key pressed to true, false,
--- the key it stands for, or a table of that and `cross` (the key first
--- in the table, or by the name `key`: a global variable keeps no table
--- with a place and a name in it).
---@param defaults table the default keys: a command is one of theirs
local function validate_keys(keys, defaults)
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
                ((part == 1 or part == "key") and type(value) == "string" and value ~= "")
                or (part == "cross" and type(value) == "boolean")
              )
            then
              wrong(at, "true, false, a key, or { key, cross = true or false }", to)
            end
          end
          if to[1] ~= nil and to.key ~= nil then
            wrong(at, "true, false, a key, or { key, cross = true or false }", to)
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
    local function wrong_here(wanted, got)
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
        wrong_here("a string")
      elseif path:find("$", 1, true) then
        error(("crease: `%s` names a variable that is not set: %s"):format(full, a(value)), 0)
      elseif not (path:match("^/") or path:match("^%a:")) then
        error(("crease: `%s` is to be a full path, not %s"):format(full, a(value)), 0)
      end
    elseif full == "keys" then
      validate_keys(value, default)
    elseif full == "search.limit" then
      if type(value) ~= "number" or value < 0 or value % 1 ~= 0 then
        wrong_here("a whole number, 0 or more", type(value) == "number" and tostring(value) or a(value))
      end
    elseif full == "integrations.flash" then
      if value ~= "auto" and type(value) ~= "boolean" then
        wrong_here('"auto", true or false', a(value))
      end
    elseif type(default) == "table" then
      if full == "options" and type(value) == "boolean" then -- all of them, or none
      elseif type(value) ~= "table" then
        wrong_here("a table")
      elseif full == "languages" then
        validate_languages(value)
      else
        validate(value, default, full .. ".")
      end
    elseif type(default) == "boolean" then
      if type(value) ~= "boolean" then
        wrong_here("true or false")
      end
    elseif type(value) ~= type(default) then
      wrong_here("a " .. type(default))
    end
  end
end

M.validate = validate

return M
