-- Fold shapes in C++, with clangd: namespaces, a class template, a
-- lambda, try and catch, brace initialisers.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("clangd")
lib.suite({ server = "clangd", dir = "cpp", file = "main.cpp", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  -- (the run of `#include` lines is treesitter's to add, and what a fold
  -- line goes on with is asked of the syntax tree: these are the shapes
  -- with clangd and a parser both)
  if not vim.treesitter.language.add("cpp") then
    lib.skip("no treesitter parser for cpp")
  end
  check("folds come from clangd", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  check("the #include run folds on open", s.span(2), "1..3")
  check("include run fold line", s.text(1), "#include ...")
  s.shape("a namespace, with the comment after its brace", 6, "5..43", "namespace tree { ... }  // namespace tree")
  s.shape("a run of doc comments", 7, "7..8", "/// Doc comment one ...")
  s.shape("a class", 11, "10..36", "class Tree { ... };")
  -- a wrapped method signature: parameters and body fold apart
  vim.cmd("normal! zR")
  s.fold(15)
  check("wrapped parameters fold on their own", s.span(15), "14..17")
  check("parameters fold line", s.text(14), "    void insert( ... ) {")
  s.fold(15)
  s.fold(17)
  check("the body folds from the `) {` line", s.span(17), "17..23")
  check("body fold line", s.text(17), "    ) { ... }")
  check("the parameters stay open above it", vim.fn.foldclosed(14), -1)
  vim.cmd("normal! zR")
  s.fold(19)
  check("an if branch folds to its `} else {`", s.span(19), "18..20")
  s.fold(21)
  check("the else over the folded if: their chain", s.span(18), "18..22")
  check("chain fold line", s.text(18), "        if (left) { ... } else { ... }")
  s.shape("a method", 26, "25..31", "    std::vector<T> sorted() const { ... }")
  s.shape(
    "a lambda that is a call's last argument",
    28,
    "27..29",
    "        std::sort(copy.begin(), copy.end(), [](const T &a, const T &b) { ... });"
  )
  s.shape("a struct", 39, "38..41", "struct Config { ... };")
  s.shape("a vector's initialiser", 49, "48..51", "    std::vector<int> values = { ... };")
  s.shape("a brace initialiser", 53, "52..55", "    tree::Config cfg{ ... };")
  s.shape(
    "a try block folds through the line its catch begins on",
    57,
    "56..58",
    "    try { ... } catch (const std::exception &e) {"
  )
  s.shape("the catch", 59, "58..60", "    } catch (const std::exception &e) { ... }")
  s.shape("a lambda held in a variable", 62, "61..63", "    auto twice = [&](int x) { ... };")
  s.shape("a function, from a line of it that is in nothing smaller", 46, "45..65", "int main() { ... }")
end)
