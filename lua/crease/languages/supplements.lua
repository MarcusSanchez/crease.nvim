-- What treesitter adds to a language server's folds, by parser: the
-- regions a server leaves out, as queries.
local M = {}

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

M.supplements = supplements

return M
