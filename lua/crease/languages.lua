-- What the plugin knows about each language: by filetype, the keywords
-- that delimit its blocks and any fold line of its own; by treesitter
-- parser, the regions to add to what its language server folds. And what
-- setup() was told of a language (`languages`), by filetype, which comes
-- before what is built in.
local M = {}

local config = require("crease.config")

--- Blocks delimited by keywords, as sets of words: `open` and `close` count
--- toward a range's balance the way brackets do, and a line starting with
--- one of `lead` closes the region above it the way a `}` line does (`end`,
--- `fi`; `else` and `elseif` close a branch and open the next). A line
--- starting with one of `head` is the rest of a statement whose head
--- wrapped before it (`if`, the condition, `then`).
---@class crease.Keywords
---@field open table<string, true>
---@field close table<string, true>
---@field lead table<string, true>
---@field head table<string, true>

---@class crease.Language
---@field keywords? crease.Keywords
---@field line? fun(f: crease.line.Fold, highlighted: function): crease.line.Chunk[]? a fold line of its own for some folds: see `M.line`

local function set(words)
  local out = {}
  for _, w in ipairs(words) do
    out[w] = true
  end
  return out
end

---@type table<string, crease.Language>
local languages = {
  lua = {
    keywords = {
      open = set({ "function", "then", "do", "repeat", "else" }),
      close = set({ "end", "until" }),
      lead = set({ "end", "until", "else", "elseif" }),
      head = set({ "then", "do" }),
    },
  },
  sh = {
    keywords = {
      open = set({ "then", "do", "case", "else", "elif" }),
      close = set({ "fi", "done", "esac" }),
      lead = set({ "fi", "done", "esac", "else", "elif" }),
      head = set({ "then", "do" }),
    },
  },
}
languages.bash, languages.zsh = languages.sh, languages.sh

-- Go's error check, folded, reads as the one-liner it is:
-- `if err != nil { return err }`, the `{ return err }` dim as one piece.
-- (`line.go_error_check` switches it off: the check then reads as any
-- block, `if err != nil { ... }`.)
languages.go = {
  line = function(f, highlighted)
    if not config.options.line.go_error_check or f.last ~= f.first + 2 then
      return
    end
    local brace = f.head:find("{%s*$")
    local ret = f.line(f.first + 1):match("^%s*(return%s+.-)%s*$")
    if not (brace and ret and ret:find("%f[%w]err%f[%W]") and f.foot:match("^%s*}%s*$")) then
      return
    end
    vim.list_extend(f.chunks, (highlighted(f.buf, f.first, f.head:sub(1, brace - 1))))
    f.chunks[#f.chunks + 1] = { "{ " .. ret .. " }", "CreaseEllipsis" }
    return f.chunks
  end,
}

--- Regions treesitter knows that a server leaves out, as queries that
--- capture them as `@e`. `nodes`: each capture is a region, from its first
--- line to its last (treesitter's nodes already end on the closer; one
--- that shares both lines with a range of the server's is the same fold,
--- and one that crosses a range of the server's is dropped).
--- `runs`: consecutive captures fold as one region of the given kind (a
--- run of `#include`s, like Go's import block).
---@class crease.Supplement
---@field nodes? string
---@field runs? { query: string, kind: string }

-- By parser, not filetype: one parser serves several filetypes
-- (javascript and javascriptreact; typescriptreact is parsed as tsx).
---@type table<string, crease.Supplement>
local supplements = {}
-- The typescript server reports JSX elements inconsistently (a `<Hero ... />`
-- gets a range, the `<script ... />` beside it none): elements, fragments
-- (elements with an empty name), self-closing elements, and opening tags
-- that wrap (the attribute list on its own).
local jsx = { nodes = "[(jsx_element) (jsx_self_closing_element) (jsx_opening_element)] @e" }
supplements.tsx, supplements.javascript = jsx, jsx
-- Gleam's server folds only top-level declarations, and a wrapped
-- signature from its `)` line: every bracketed region, the function (so
-- a wrapped signature folds as parameters + body like Go's), blocks,
-- case, literals, argument lists.
supplements.gleam = {
  nodes = "[(function) (function_parameters) (block) (case) (anonymous_function)"
    .. " (arguments) (data_constructor_arguments) (record_update)"
    .. " (list) (tuple) (bit_array) (unqualified_imports)] @e",
}
-- clangd has nothing for preprocessor conditionals (here through their
-- `#endif`) and `#include` runs.
local preproc = {
  nodes = "[(preproc_ifdef) (preproc_if)] @e",
  runs = { query = "(preproc_include) @e", kind = "imports" },
}
supplements.c, supplements.cpp = preproc, preproc

--- What setup() was given, by filetype, with each language's keywords as
--- the sets the built-in ones are: made once for each setup(). The words
--- a closing line starts with are those that close a block where none
--- were given, and a set not given is empty.
---@type table<string, { keywords?: crease.Keywords|false, treesitter?: crease.Supplement|false }>
local given = {}
local given_from -- the option `given` was made from
local function users()
  local option = config.options.languages
  if given_from ~= option then
    given, given_from = {}, option
    for filetype, language in pairs(option) do
      local kw = language.keywords
      given[filetype] = {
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
--- built in for the parser's language.
---@param parser? string the treesitter language, as `parser:lang()` names it
---@param filetype? string the buffer's
---@return crease.Supplement?
function M.supplement(parser, filetype)
  local own = of(users(), filetype)
  if own and own.treesitter ~= nil then
    return own.treesitter or nil
  end
  return parser and supplements[parser] or nil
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
