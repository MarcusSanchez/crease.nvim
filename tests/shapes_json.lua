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
  vim.cmd("normal! zR")

  --- A file of the lines beside the fixture, shown, folded by the json server.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.ranges(30000), name .. ": no folds from the json server")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer data.json")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: an array in an array, an object
  -- that is an array's last item, a brace inside a string
  local buf = file("more.json", {
    "{", -- 1
    '  "empty": {},', -- 2
    '  "deep": {', -- 3
    '    "list": [', -- 4
    "      [", -- 5
    "        1,", -- 6
    "        2", -- 7
    "      ],", -- 8
    "      {", -- 9
    '        "k": "v"', -- 10
    "      }", -- 11
    "    ]", -- 12
    "  },", -- 13
    '  "text": "a { b",', -- 14
    '  "last": [', -- 15
    "    true", -- 16
    "  ]", -- 17
    "}", -- 18
  })
  s.shape("an array in an array", 6, "5..8", "      [ ... ],")
  s.shape("an object that is an array's last item", 10, "9..11", "      { ... }")
  s.shape("the array that holds them, from its own line", 4, "4..12", '    "list": [ ... ]')
  s.shape("an array that is the last value", 16, "15..17", '  "last": [ ... ]')
  s.shape("a brace inside a string opens nothing: the line is in the whole object", 14, "1..18", "{ ... }")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "more.json")
end)
