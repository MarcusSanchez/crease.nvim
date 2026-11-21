-- Fold shapes in Nix, with nixd: unlike nil it folds. Its ranges end on
-- their closers, and a list of bindings begins on the line of its first
-- one. The shapes read as they do with no server folding the file. With
-- a parser for Nix or with none: the folds are the server's.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("nixd")
lib.suite({ server = "nixd", dir = "nix", file = "pkgs.nix", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  local parsed = vim.treesitter.language.add("nix")
  check("folds come from nixd", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  -- (the same lines folded and the same readings as where treesitter
  -- folds the file)
  s.shape("an attribute set that is a value", 5, "4..6", "  inputs = { ... };")
  s.shape("an attribute set that is an argument", 11, "10..12", "      pkgs = import nixpkgs { ... };")
  s.shape("a list", 14, "13..16", "      names = [ ... ];")
  s.shape("a string of several lines", 18, "17..20", "      script = '' ... '';")
  s.shape("an if that wraps", 23, "22..24", "        if x > 1 ...")
  s.shape("the attribute set a let ends in", 27, "26..29", "    { ... };")
  s.shape("the whole file", 2, "1..30", "{ ... }")
  if parsed then
    s.shape(
      "a lambda over a let, from its own line: nothing closes it",
      8,
      "8..29",
      "  outputs = { self, nixpkgs }: ..."
    )
  else
    -- (known limit: only the tree says the set the `let` ends in is the
    -- last thing inside the lambda. By the text it is a brace on a line of
    -- its own, as a body's may be, and the fold line goes on with it)
    s.shape(
      "known limit, with no parser: a lambda over a let reads on through the set the let ends in",
      8,
      "8..29",
      "  outputs = { self, nixpkgs }: ... { ... };"
    )
  end
  -- the let has a head of its own, down to the set it ends in
  s.shape("the let, down to the set it ends in", 9, "9..26", "    let ... {")
  vim.cmd("normal! zR")
  s.fold(9)
  s.fold(27)
  check("the let, then the set: the two together", s.span(9) .. " " .. s.text(9), "9..29     let ... { ... };")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count,
    unclosed,
    unsound,
  }, { 12, {}, {} })
end)
