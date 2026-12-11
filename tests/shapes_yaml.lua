-- Fold shapes in YAML, with yaml-language-server: a block ends on its
-- last child and nothing closes it; the fold line is the key. With a
-- parser for YAML or with none: the folds are the server's.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

require("crease").setup()
vim.lsp.enable("yamlls")
lib.suite({ server = "yamlls", dir = "yaml", file = "config.yaml", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  check("folds come from yamlls", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  -- (read from the syntax tree: where there is a parser for it, and said
  -- where there is none)
  if vim.treesitter.language.add("yaml") then
    s.shape("a run of comment lines, which the server has no fold for", 2, "1..2", "# a comment ...")
  else
    t.log("NOTE no treesitter parser for yaml: the run of comment lines is not checked")
  end
  s.shape("a mapping", 5, "4..13", "server: ...")
  s.shape("a sequence under a key", 7, "6..8", "  ports: ...")
  s.shape("a mapping inside a mapping", 10, "9..13", "  tls: ...")
  s.shape("a block scalar", 12, "11..13", "    cert: | ...")
  s.shape("an item of a sequence", 16, "15..16", "  - name: a ...")
  s.shape("the item after it", 18, "17..18", "  - name: b ...")
  vim.cmd("normal! zR")

  --- A file of the lines beside the fixture, shown, folded by yaml-language-server.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.ranges(30000), name .. ": no folds from yaml-language-server")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer config.yaml")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: a block scalar in a sequence's
  -- item, an item with a mapping under one of its keys, a sequence in a
  -- sequence, a folded scalar
  local buf = file("more.yaml", {
    "version: 2", -- 1
    "jobs:", -- 2
    "  build:", -- 3
    "    steps:", -- 4
    "      - run: |", -- 5
    "          echo one", -- 6
    "          echo two", -- 7
    "      - uses: actions/checkout@v4", -- 8
    "        with:", -- 9
    "          depth: 1", -- 10
    "list:", -- 11
    "  - - a", -- 12
    "    - b", -- 13
    "  - c", -- 14
    "text: >", -- 15
    "  folded", -- 16
    "  text", -- 17
  })
  s.shape("a block scalar that is an item", 6, "5..7", "      - run: | ...")
  s.shape("an item with more keys, from its own line", 8, "8..10", "      - uses: actions/checkout@v4 ...")
  s.shape("a mapping under a key of the item", 10, "9..10", "        with: ...")
  s.shape("a mapping, from its own line", 3, "3..10", "  build: ...")
  -- (a sequence that is an item of a sequence has no range of the
  -- server's: a toggle there folds the sequence around it)
  s.shape("a sequence in a sequence is not folded by itself", 13, "11..14", "list: ...")
  s.shape("a folded scalar", 16, "15..17", "text: > ...")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "more.yaml")
end)
