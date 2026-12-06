-- What the plugin knows about each language: by filetype, the keywords
-- that delimit its blocks and any fold line of its own; by treesitter
-- parser, the regions to add to what its language server folds. And what
-- setup() was told of a language (`languages`), by filetype, which comes
-- before what is built in. What is built in is in
-- crease.languages.builtin, and what treesitter adds in
-- crease.languages.supplements: here is what setup() was told, and what
-- the rest of the plugin asks of a language.
local M = {}

local builtin = require("crease.languages.builtin")
local config = require("crease.config")
local supplements = require("crease.languages.supplements").supplements
local languages, set, syntax, c_like = builtin.languages, builtin.set, builtin.syntax, builtin.c_like

--- What setup() was given, by filetype, with each language's keywords as
--- the sets the built-in ones are: made once for each setup(). The words
--- a closing line starts with are those that close a block where none
--- were given, and a set not given is empty.
---@type table<string, { keywords?: crease.Keywords|false, treesitter?: crease.Supplement|false, syntax?: crease.Syntax }>
local given = {}
local given_from -- the option `given` was made from
local function users()
  local option = config.options.languages
  if given_from ~= option then
    given, given_from = {}, option
    for filetype, language in pairs(option) do
      local kw = language.keywords
      -- (comment leaders or quote marks given: the other of the two, and
      -- whatever else, as the filetype has them built in)
      local base = languages[filetype] and languages[filetype].syntax or c_like
      local own = language.comment or language.strings
      given[filetype] = {
        syntax = own and syntax(language.comment or base.comment, language.strings or base.strings, base) or nil,
        keywords = kw and {
          open = set(kw.open or {}),
          close = set(kw.close or {}),
          lead = set(kw.lead or kw.close or {}),
          head = set(kw.head or {}),
        } or kw,
        treesitter = language.treesitter,
      }
    end
  end
  return given
end

--- A table's entry for a filetype: its own, or that of the first of its
--- parts that has one (`lua.luau`, `javascript.jsx`).
local function of(entries, filetype)
  if not filetype then
    return nil
  end
  local entry = entries[filetype]
  if entry == nil and filetype:find(".", 1, true) then
    for part in filetype:gmatch("[^.]+") do
      entry = entries[part]
      if entry ~= nil then
        break
      end
    end
  end
  return entry
end

--- What treesitter adds to a server's folds, if anything: what setup()
--- was given for the buffer's filetype (false: nothing), or else what is
--- built in for the parser's language. And whether it was switched off:
--- then nothing is added at all, the comment runs that every language
--- has added neither.
---@param parser? string the treesitter language, as `parser:lang()` names it
---@param filetype? string the buffer's
---@return crease.Supplement?, boolean off
function M.supplement(parser, filetype)
  local own = of(users(), filetype)
  if own and own.treesitter ~= nil then
    return own.treesitter or nil, own.treesitter == false
  end
  return parser and supplements[parser] or nil, false
end

--- The filetype's own way of drawing some folds, if it has one: a function
--- of the fold the builder is working on and of the function that colours
--- a line, which returns the fold line's chunks, or nil for a fold that is
--- drawn the usual way.
---@param filetype? string
function M.line(filetype)
  local language = of(languages, filetype)
  return language and language.line or nil
end

--- What is a comment and what a string in files of the filetype: what
--- setup() was given for it, or else what is built in, or else what they
--- are in C.
---@param filetype? string
---@return crease.Syntax
function M.syntax(filetype)
  local own = of(users(), filetype)
  if own and own.syntax then
    return own.syntax
  end
  local language = of(languages, filetype)
  return language and language.syntax or c_like
end

--- The filetype's keyword blocks, if its blocks are delimited by keywords:
--- what setup() was given for it (false: none), or else what is built in.
---@param filetype? string
---@return crease.Keywords?
function M.keywords(filetype)
  local own = of(users(), filetype)
  if own and own.keywords ~= nil then
    return own.keywords or nil
  end
  local language = of(languages, filetype)
  return language and language.keywords or nil
end

return M
