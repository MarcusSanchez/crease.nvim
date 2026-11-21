-- Fold shapes in Lua, with lua-language-server: keyword blocks. A
-- function stops a line short of its `end`, a branch a line short of
-- the `elseif`, `else` or `end` that ends it; and the usual brackets.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("lua_ls")
lib.suite({ server = "lua_ls", dir = "lua", file = "main.lua", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  -- (what a fold line goes on with is asked of the syntax tree where no
  -- fold says: these are the shapes with the server and a parser both)
  if not vim.treesitter.language.add("lua") then
    lib.skip("no treesitter parser for lua")
  end
  check("folds come from lua_ls", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.shape("a block comment", 9, "8..11", "--[[ ... ]]")
  s.shape("a table", 13, "12..18", "local config = { ... }")
  s.shape("a table inside it", 15, "14..17", "  items = { ... },")
  s.shape("a function, from its own line", 20, "20..28", "function M.run(a, b) ... end")
  s.shape("an if branch folds to its elseif", 22, "21..23", "  if a > b then ... elseif a == b then")
  s.shape("an elseif branch folds to its else", 24, "23..25", "  elseif a == b then ... else")
  s.shape("the else folds to its end", 26, "25..27", "  else ... end")
  s.fold(24) -- the elseif over the folded else: their chain
  check(
    "folding the elseif over the folded else: their chain",
    s.span(23) .. " " .. s.text(23),
    "23..27   elseif a == b then ... else ... end"
  )
  s.fold(22) -- and the if over that: the whole statement
  check(
    "the if over the folded chain: the whole if",
    s.span(21) .. " " .. s.text(21),
    "21..27   if a > b then ... elseif a == b then ... else ... end"
  )
  s.shape("a local function, from its own line", 30, "30..40", "local function each(list) ... end")
  s.shape("a for loop", 32, "31..33", "  for i, v in ipairs(list) do ... end")
  s.shape("a while loop", 35, "34..36", "  while false do ... end")
  s.shape("a repeat, through its until", 38, "37..39", "  repeat ... until true")
  s.shape("a function with wrapped parameters", 43, "42..54", "M.handler = function( ... ) ... end")
  s.shape("a long string that is a call's argument", 51, "50..53", "  return fs.read([[ ... ]])")
end)
