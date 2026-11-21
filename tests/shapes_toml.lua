-- Fold shapes in TOML, with treesitter: taplo answers with no ranges,
-- so treesitter's folds stay.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("taplo")
lib.suite({ server = "taplo", dir = "toml", file = "config.toml", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  if not vim.treesitter.language.add("toml") then
    lib.skip("no treesitter parser for toml")
  end
  t.wait(1500)
  check("folds are treesitter's (no server ranges)", require("crease.ranges").has(0), false)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.shape("a table", 6, "5..11", "[server] ...")
  s.shape("an array that wraps", 8, "7..10", "ports = [ ... ]")
  s.shape("a table under it", 13, "12..14", "[server.tls] ...")
  s.shape("an item of an array of tables", 16, "15..17", "[[items]] ...")
end)
