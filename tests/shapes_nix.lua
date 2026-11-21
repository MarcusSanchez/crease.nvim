-- Fold shapes in Nix, with treesitter: nil gives no folds.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("nil_ls")
lib.suite({ server = "nil_ls", dir = "nix", file = "pkgs.nix", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  if not vim.treesitter.language.add("nix") then
    lib.skip("no treesitter parser for nix")
  end
  t.wait(1500)
  check("folds are treesitter's (no server ranges)", require("crease.ranges").has(0), false)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.shape("an attribute set that is a value", 5, "4..6", "  inputs = { ... };")
  s.shape("an attribute set that is an argument", 11, "10..12", "      pkgs = import nixpkgs { ... };")
  s.shape("a list", 14, "13..16", "      names = [ ... ];")
  s.shape("a string of several lines", 18, "17..20", "      script = '' ... '';")
  s.shape("an if that wraps", 23, "22..24", "        if x > 1 ...")
  s.shape("the attribute set a let ends in", 27, "26..29", "    { ... };")
  s.shape("the whole file", 2, "1..30", "{ ... }")
end)
