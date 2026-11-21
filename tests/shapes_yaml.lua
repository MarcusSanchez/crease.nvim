-- Fold shapes in YAML, with yaml-language-server: a block ends on its
-- last child and nothing closes it; the fold line is the key.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("yamlls")
lib.suite({ server = "yamlls", dir = "yaml", file = "config.yaml", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  if not vim.treesitter.language.add("yaml") then
    lib.skip("no treesitter parser for yaml")
  end
  check("folds come from yamlls", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.shape("a mapping", 5, "4..13", "server: ...")
  s.shape("a sequence under a key", 7, "6..8", "  ports: ...")
  s.shape("a mapping inside a mapping", 10, "9..13", "  tls: ...")
  s.shape("a block scalar", 12, "11..13", "    cert: | ...")
  s.shape("an item of a sequence", 16, "15..16", "  - name: a ...")
  s.shape("the item after it", 18, "17..18", "  - name: b ...")
end)
