-- Fold shapes in Markdown, with treesitter: a section folds under its
-- heading, a code fence through its closing fence.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

require("crease").setup()
vim.lsp.enable("marksman")
lib.suite({ server = "marksman", dir = "markdown", file = "README.md", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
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
  vim.cmd("normal! zR")

  --- A file of the lines beside the fixture, shown, folded by treesitter.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.folded(), name .. ": no folds from treesitter")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer README.md")
    -- (what a server's attaching put off is run before its buffer goes:
    -- an older Neovim warns of a client not attached to it otherwise)
    vim.wait(20)
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: text before the first heading,
  -- a fence of tildes, a section at the top level after another, a fence
  -- of four backticks
  local buf = file("more.md", {
    "Intro with no title.", -- 1
    "", -- 2
    "# One", -- 3
    "", -- 4
    "> a quotation", -- 5
    "> of two lines", -- 6
    "", -- 7
    "1. first", -- 8
    "   continues", -- 9
    "2. second", -- 10
    "", -- 11
    "| a | b |", -- 12
    "|---|---|", -- 13
    "| 1 | 2 |", -- 14
    "", -- 15
    "~~~", -- 16
    "fenced with tildes", -- 17
    "~~~", -- 18
    "", -- 19
    "## Two", -- 20
    "", -- 21
    "Text.", -- 22
    "", -- 23
    "# Three", -- 24
    "", -- 25
    "Last.", -- 26
    "", -- 27
    "````md", -- 28
    "```", -- 29
    "a fence inside a fence", -- 30
    "```", -- 31
    "````", -- 32
  })
  s.shape("a section, from a line of it that is in nothing smaller", 4, "3..22", "# One ...")
  s.shape("a fence of tildes", 17, "16..18", "~~~ ... ~~~")
  s.shape("a section inside it", 22, "20..22", "## Two ...")
  s.shape("a section at the top level after another", 26, "24..32", "# Three ...")
  s.shape("a fence of four backticks around a fence of three", 30, "28..32", "````md ... ````")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "more.md")
end)
