-- Fold shapes in Markdown, with treesitter: a section folds under its
-- heading, a code fence through its closing fence.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("marksman")
lib.suite({ server = "marksman", dir = "markdown", file = "README.md", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  if not vim.treesitter.language.add("markdown") then
    lib.skip("no treesitter parser for markdown")
  end
  t.wait(1500)
  check("folds are treesitter's (no server ranges)", require("crease.ranges").has(0), false)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.shape("a section", 7, "6..18", "## Section one ...")
  s.shape("a code fence", 12, "11..14", "```lua ... ```")
  s.shape("a section inside a section", 17, "16..18", "### Subsection ...")
  s.shape("the last section", 21, "20..22", "## Section two ...")
  s.shape("the whole document under its title", 3, "1..22", "# Title ...")
end)
