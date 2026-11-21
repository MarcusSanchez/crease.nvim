-- Fold shapes in C, with clangd: it stops a line short of every closer, a
-- block comment's ` */` among them, and folds no run of `#include` lines
-- and no preprocessor conditional. Those two are treesitter's to add.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("clangd")
lib.suite({ server = "clangd", dir = "c", file = "main.c", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  -- (the regions the server leaves out are treesitter's to add, and what
  -- a fold line goes on with is asked of the syntax tree: these are the
  -- shapes with clangd and a parser both)
  if not vim.treesitter.language.add("c") then
    lib.skip("no treesitter parser for c")
  end
  check("folds come from clangd", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  check("the #include run folds on open", s.span(2), "1..3")
  check("include run fold line", s.text(1), "#include ...")
  check("the rest of the file is open", vim.fn.foldclosed(9), -1)
  s.shape("a block comment", 6, "5..8", "/* ... */")
  s.shape("a struct", 10, "9..12", "struct node { ... };")
  s.shape("an enum", 15, "14..17", "enum color { ... };")
  s.shape("an array", 20, "19..23", "static const int table[] = { ... };")
  -- a wrapped signature: parameters and body fold apart
  vim.cmd("normal! zR")
  s.fold(26)
  check("wrapped parameters fold on their own", s.span(26), "25..28")
  check("parameters fold line", s.text(25), "static int insert( ... ) {")
  s.fold(26)
  s.fold(29)
  check("the body folds from the `) {` line", s.span(29), "28..70")
  check("body fold line", s.text(28), ") { ... }")
  check("the parameters stay open above it", vim.fn.foldclosed(25), -1)
  s.fold(26)
  check("parameters over a folded body: the whole function", s.span(26), "25..70")
  check("whole-function fold line", s.text(25), "static int insert( ... ) { ... }")
  -- an if / else if / else chain: each branch its own fold
  vim.cmd("normal! zR")
  s.fold(35)
  check("an if branch folds to its `} else if`", s.span(35), "34..36")
  check("if fold line", s.text(34), "    if (*head == NULL) { ... } else if (value < (*head)->value) {")
  vim.cmd("normal! zR")
  s.fold(37)
  check("an else-if branch folds to its `} else {`", s.span(37), "36..39")
  check("else-if fold line", s.text(36), "    } else if (value < (*head)->value) { ... } else {")
  s.fold(40)
  check("the else over a folded else-if: their chain", s.span(36), "36..42")
  check("the if branch above stays open", vim.fn.foldclosed(34), -1)
  s.fold(35)
  check("the if over the folded chain: the whole chain", s.span(34), "34..42")
  check(
    "whole chain fold line",
    s.text(34),
    "    if (*head == NULL) { ... } else if (value < (*head)->value) { ... } else { ... }"
  )
  s.shape("a switch", 44, "43..51", "    switch (value) { ... }")
  s.shape("a clause that is a block", 48, "47..50", "    default: { ... }")
  s.shape("a for loop", 53, "52..54", "    for (int i = 0; i < value; i++) { ... }")
  s.shape("a while loop", 56, "55..57", "    while (value > 0) { ... }")
  s.shape("a do / while", 59, "58..60", "    do { ... } while (value < 3);")
  s.shape("wrapped arguments", 62, "61..65", "    printf( ... );")
  s.shape("a preprocessor conditional, which treesitter knows", 67, "66..68", "#ifdef DEBUG ... #endif")
  s.shape("a function, from a line of it that is in nothing smaller", 73, "72..76", "int main(void) { ... }")
end)
