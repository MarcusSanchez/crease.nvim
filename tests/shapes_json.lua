-- Fold shapes in JSON, with the json server: objects and arrays, each
-- through its closing bracket.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("jsonls")
lib.suite({ server = "jsonls", dir = "json", file = "data.json", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  if not vim.treesitter.language.add("json") then
    lib.skip("no treesitter parser for json")
  end
  check("folds come from jsonls", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.shape("the whole object", 2, "1..18", "{ ... }")
  s.shape("an object that is a value", 4, "3..9", '  "nested": { ... },')
  s.shape("an array inside it", 6, "5..8", '    "b": [ ... ]')
  s.shape("an array of objects, from its own line", 10, "10..17", '  "list": [ ... ]')
  s.shape("an object in the array", 12, "11..13", "    { ... },")
end)
