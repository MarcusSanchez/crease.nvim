-- Fold shapes in Lua, with lua-language-server: keyword blocks. A
-- function stops a line short of its `end`, a branch a line short of
-- the `elseif`, `else` or `end` that ends it; and the usual brackets.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

require("crease").setup()
vim.lsp.enable("lua_ls")
lib.suite({ server = "lua_ls", dir = "lua", file = "main.lua", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  -- (what a fold line goes on with is asked of the syntax tree where no
  -- fold says: these are the shapes with the server and a parser both)
  if not vim.treesitter.language.add("lua") then
    lib.skip("no treesitter parser for lua")
  end
  check("folds come from lua_ls", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  -- (lua_ls folds a comment that documents a function or a class, and
  -- no other: this run is the syntax tree's)
  s.shape("a run of comment lines the server has no fold for", 5, "4..5", "--- Doc comment one ...")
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
  vim.cmd("normal! zR")

  --- A Lua file of the lines beside the fixture, shown, its folds from lua_ls.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.ranges(30000), name .. ": no folds from lua_ls")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer main.lua")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: heads that wrap before their
  -- `then` and `do`, as a formatter writes long ones; a method; functions
  -- held in a local, given to a call and set in a table; a `do` block; a
  -- long string
  local buf = file("more.lua", {
    "local M = {}", --                                 1
    "", --                                             2
    "local function check(text, range)", --            3
    "  if", --                                         4
    "    range.start.line > range.finish.line", --     5
    "    or range.start.col > range.finish.col", --    6
    "  then", --                                       7
    "    return false", --                             8
    "  end", --                                        9
    "  for _, word in", --                            10
    '    ipairs(vim.split(text, " "))', --            11
    "  do", --                                        12
    "    print(word)", --                             13
    "  end", --                                       14
    "  return true", --                               15
    "end", --                                         16
    "", --                                            17
    "function M:method(a)", --                        18
    "  local inner = function(x)", --                 19
    "    return x + a", --                            20
    "  end", --                                       21
    "  vim.schedule(function()", --                   22
    "    inner(1)", --                                23
    "  end)", --                                      24
    "  do", --                                        25
    "    local scoped = 1", --                        26
    "    print(scoped)", --                           27
    "  end", --                                       28
    "  return {", --                                  29
    "    first = function()", --                      30
    "      return 1", --                              31
    "    end,", --                                    32
    "    second = { 1, 2 },", --                      33
    "  }", --                                         34
    "end", --                                         35
    "", --                                            36
    "M.text = [[", --                                 37
    "long", --                                        38
    "string", --                                      39
    "]]", --                                          40
    "", --                                            41
    "return M", --                                    42
  })
  s.shape("a condition wrapped before its then", 8, "4..9", "  if ... then ... end")
  s.shape("a loop's head wrapped before its do", 13, "10..14", "  for _, word in ... do ... end")
  s.shape(
    "a function, from a line of it that is in nothing smaller",
    15,
    "3..16",
    "local function check(text, range) ... end"
  )
  s.shape("a method, from its own line", 18, "18..35", "function M:method(a) ... end")
  s.shape("a function held in a local", 20, "19..21", "  local inner = function(x) ... end")
  s.shape("a function that is a call's argument", 23, "22..24", "  vim.schedule(function() ... end)")
  s.shape("a do block", 26, "25..28", "  do ... end")
  s.shape("a table that is returned, from a line of it that is in nothing smaller", 33, "29..34", "  return { ... }")
  s.shape("a function set in it", 31, "30..32", "    first = function() ... end,")
  s.shape("a long string", 38, "37..40", "M.text = [[ ... ]]")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "more.lua")

  -- what is no code: a closing word or a bracket in a comment, and in a
  -- string in single quotes (shapes of Neovim's own lsp/util.lua)
  buf = file("words.lua", {
    "local function span(rows)", --                       1
    "  for _, temp in ipairs(rows) do", --                2
    "    if temp.start.line ~= temp['end'].line then", -- 3
    "      print('a) b')", --                             4
    "    end", --                                         5
    "  end", --                                           6
    "  -- at the end, see g)", --                         7
    "  return {", --                                      8
    "    stop = rows['end'],", --                         9
    "  }", --                                            10
    "end", --                                            11
  })
  s.shape(
    "an if whose condition holds `end` in a string",
    4,
    "3..5",
    "    if temp.start.line ~= temp['end'].line then ... end"
  )
  s.shape("the loop around it, from its own line", 2, "2..6", "  for _, temp in ipairs(rows) do ... end")
  s.shape("a table with `end` in a string inside it", 9, "8..10", "  return { ... }")
  s.shape(
    "the function, from a comment in it that holds `end` and a bracket",
    7,
    "1..11",
    "local function span(rows) ... end"
  )
  unclosed, unsound, count = s.sweep()
  check("every fold of that file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "words.lua")

  -- two functions that are one call's arguments: the second begins on the
  -- line that closes the first (a shape of Neovim's own lsp/client.lua)
  buf = file("args.lua", {
    "local ok = pcall(function()", -- 1
    "  a()", --                       2
    "end, function()", --             3
    "  b()", --                       4
    "end)", --                        5
  })
  s.shape("the second of two functions that are a call's arguments", 4, "3..5", "end, function() ... end)")
  s.shape("the first of them", 2, "1..3", "local ok = pcall(function() ... end, function()")
  done(buf, "args.lua")

  -- a comment in long brackets over lines, closed by a line of its own
  buf = file("comment.lua", {
    "local function f()", -- 1
    "  --[[", --             2
    "  old()", --            3
    "  --]]", --             4
    "  return 1", --         5
    "end", --                6
  })
  s.shape("a comment in long brackets, through the line that closes it", 3, "2..4", "  --[[ ...")
  s.shape("the function around it", 5, "1..6", "local function f() ... end")
  done(buf, "comment.lua")
  -- (no shapes with the server and no parser, as the other suites have:
  -- Neovim comes with Lua's parser, and its own filetype plugin starts it)
end)
