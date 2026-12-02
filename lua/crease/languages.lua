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

--- What is no code on a line of a language: a comment, from one of the
--- `comment` leaders through the line's end, and a string, between two of
--- one of the `strings` quote marks on one line. A `#` begins a comment
--- only at the start of a line or after a blank (a shell's `$#` does not).
---@class crease.Syntax
---@field comment string[]
---@field strings string[]
---@field quote table<string, true> the quote marks, as a set
---@field raw table<string, true> the quote marks between which a backslash escapes nothing
---@field long true? the language has Lua's long brackets: a string stands between them, and a comment may open them and close them lines below
---@field marks string a pattern for the first character of anything a comment or a string begins with

---@class crease.Language
---@field keywords? crease.Keywords
---@field syntax? crease.Syntax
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

--- A language's comments and strings, of its comment leaders and its quote
--- marks. (`more`: whatever else the language has of these, or a syntax
--- to take that from.)
---@return crease.Syntax
local function syntax(comment, strings, more)
  local s = { comment = comment, strings = strings, quote = set(strings) }
  s.raw, s.long = more and more.raw or { ["`"] = true }, more and more.long or nil
  -- (a quote mark that is no string's may still be a character's; and
  -- long brackets may hold a string)
  local first, class = { ["'"] = true, ["["] = s.long }, {}
  for _, mark in ipairs(strings) do
    first[mark] = true
  end
  for _, leader in ipairs(comment) do
    first[leader:sub(1, 1)] = true
  end
  for mark in pairs(first) do
    class[#class + 1] = (mark:match("%w") and "" or "%") .. mark
  end
  table.sort(class)
  s.marks = "[" .. table.concat(class) .. "]"
  return s
end

-- Where nothing is said of a language: comments and strings as C has
-- them, and Go, Rust, Zig and their like (a `'` there is a character's
-- quote, or a lifetime's, and no string's).
local c_like = syntax({ "//" }, { '"', "`" })
languages.lua.syntax = syntax({ "--" }, { '"', "'" }, { long = true })
languages.sh.syntax = syntax({ "#" }, { '"', "'" }, { raw = { ["'"] = true, ["`"] = true } })
local hash = { syntax = syntax({ "#" }, { '"', "'" }) }
languages.python, languages.yaml, languages.toml = hash, hash, hash
languages.nix = { syntax = syntax({ "#" }, { '"' }) }
-- (prose: no comments, and no strings but a span of code)
languages.markdown = { syntax = syntax({}, { "`" }) }
local script = { syntax = syntax({ "//" }, { '"', "'", "`" }) }
languages.javascript, languages.javascriptreact = script, script
languages.typescript, languages.typescriptreact = script, script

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
--- `spans`: a query with two captures, `@from` and `@to`: a region from
--- the first line of the one to the last line of the other, for what is
--- no node of its own (the first branch of an `if`: from the statement's
--- first line to the end of its first block).
--- `sections`: each capture heads a region that runs through what follows
--- it beside it in the tree, as far as the next capture or the end of
--- what holds them: for a label that is one line and has what stands
--- under it for neighbours, not for children (C++'s `public:`).
--- `alone`: these regions fold a file by themselves, and everything that
--- goes by region goes by them: a server's folding ranges are passed over
--- for the language. (Without it they are only added to what a server
--- gives.)
---@class crease.Supplement
---@field nodes? string
---@field runs? { query: string, kind: string }
---@field spans? string
---@field sections? string
---@field alone? boolean

-- By parser, not filetype: one parser serves several filetypes
-- (javascript and javascriptreact; typescriptreact is parsed as tsx).
---@type table<string, crease.Supplement>
local supplements = {}
-- The typescript server has one range for a function, whatever its head:
-- the parameters, and the body of whatever has parameters (a function, a
-- method, an arrow function, by any name the parser has for it), so that
-- a wrapped signature folds as parameters + body like Go's.
local heads = "(formal_parameters) @e (_ parameters: (formal_parameters) body: (statement_block) @e)"
-- And a return type that wraps, between the two. (Not asked of the
-- javascript parser, which knows no return type: a query that names what
-- a parser does not know finds nothing at all.)
local typed = heads .. " (_ parameters: (formal_parameters) return_type: (_) @e)"
-- It reports JSX elements inconsistently (a `<Hero ... />` gets a range,
-- the `<script ... />` beside it none): elements, fragments (elements
-- with an empty name), self-closing elements, and opening tags that wrap
-- (the attribute list on its own).
local elements = "[(jsx_element) (jsx_self_closing_element) (jsx_opening_element)] @e "
supplements.tsx = { nodes = elements .. typed }
supplements.javascript = { nodes = elements .. heads }
supplements.typescript = { nodes = typed }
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
-- `#endif`) and `#include` runs, and folds a case of a switch only where
-- it has braces of its own. In C++ it has nothing for a section of a
-- class either: `public:` and the members under it.
supplements.c = {
  nodes = "[(preproc_ifdef) (preproc_if) (case_statement)] @e",
  runs = { query = "(preproc_include) @e", kind = "imports" },
}
supplements.cpp = {
  nodes = supplements.c.nodes,
  runs = supplements.c.runs,
  -- (in the body of a class: the same word stands in a list of bases)
  sections = "(field_declaration_list (access_specifier) @e)",
}
-- No server folds Python (pyright and ruff give no folding ranges). Its
-- blocks have no line that closes them, so no two branches share a line,
-- and each is a region by itself: the first branch of an `if`, each
-- `elif` and `else`, the body of a `try` and each `except`, a loop apart
-- from its `else`. There is no region for such a statement as a whole:
-- closed, its branches read one under the other, and none hides that
-- there are others.
supplements.python = {
  alone = true,
  nodes = "[(function_definition) (class_definition) (with_statement) (match_statement) (case_clause)"
    .. " (elif_clause) (else_clause) (except_clause) (finally_clause)"
    .. " (parameters) (argument_list) (parenthesized_expression) (generator_expression)"
    .. " (list_comprehension) (set_comprehension) (dictionary_comprehension)"
    .. " (tuple) (list) (set) (dictionary) (string) (import_from_statement)] @e",
  spans = "(if_statement consequence: (block) @to) @from"
    .. " (try_statement body: (block) @to) @from"
    .. " (for_statement body: (block) @to) @from"
    .. " (while_statement body: (block) @to) @from",
  runs = { query = "[(import_statement) (import_from_statement) (future_import_statement)] @e", kind = "imports" },
}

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
