-- Fold shapes in TOML, with treesitter: taplo answers with no ranges,
-- so treesitter's folds stay.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

require("crease").setup()
vim.lsp.enable("taplo")
lib.suite({ server = "taplo", dir = "toml", file = "config.toml", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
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
    vim.cmd("buffer config.toml")
    -- (what a server's attaching put off is run before its buffer goes:
    -- an older Neovim warns of a client not attached to it otherwise)
    vim.wait(20)
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: an array inside an inline
  -- table
  local buf = file("more.toml", {
    "[package]", -- 1
    'name = "x"', -- 2
    "authors = [", -- 3
    '  "a",', -- 4
    '  "b",', -- 5
    "]", -- 6
    "", -- 7
    "[dependencies]", -- 8
    'serde = { version = "1", features = [', -- 9
    '  "derive",', -- 10
    "] }", -- 11
    "", -- 12
    "[profile.release]", -- 13
    "opt-level = 3", -- 14
    'text = """', -- 15
    "several", -- 16
    "lines", -- 17
    '"""', -- 18
  })
  s.shape("an array", 4, "3..6", "authors = [ ... ]")
  s.shape("a table, from its second line", 2, "1..7", "[package] ...")
  s.shape("an array inside an inline table", 10, "9..11", 'serde = { version = "1", features = [ ... ] }')
  s.shape("the last table", 14, "13..18", "[profile.release] ...")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "more.toml")
end)
