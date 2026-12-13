-- The caret on folds a command of Vim's own has closed by level (`zM`):
-- inside a closed fold the branches of a chain, or a body under its
-- wrapped signature, are closed a line short, the line two folds share
-- being the first one's. Stepping into such a fold line's dots opens
-- what they hide all the same. Keys are typed into a session of its
-- own: what the plugin does when Vim is idle between two keys is part
-- of what is checked.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check
  local with = dofile(here .. "/helpers/unfold_session.lua").open(lib, here)
  local session, typed = with.session, with.typed
  session.lua([[
    vim.opt.whichwrap:append("h")
    -- where the cursor is, and each of the lines given: the closed fold
    -- it is in, or `open`
    function At(...)
      local c = vim.api.nvim_win_get_cursor(0)
      local out = { c[1] .. ":" .. c[2] }
      for _, l in ipairs({ ... }) do
        local first = vim.fn.foldclosed(l)
        out[#out + 1] = first == -1 and "open" or (first .. ".." .. vim.fn.foldclosedend(l))
      end
      return table.concat(out, " ")
    end
    function Line(l)
      return (vim.fn.foldtextresult(l):gsub("%s+$", ""))
    end
    -- a file the server folds by the rows given (a line short of each
    -- closer, as it sends them), every fold closed by `zM`
    function Served(lines, rows, name)
      vim.cmd("silent only | silent %bwipeout!")
      require("crease").setup({ persist = { enabled = false } })
      local standin = dofile(Here .. "/helpers/server.lua")
      Server = Server or standin.new()
      Server.ranges = standin.ranges(rows)
      Server.held = false
      vim.fn.writefile(lines, name)
      vim.cmd.edit(name)
      Server.attach(vim.api.nvim_get_current_buf())
      vim.wait(2000, function()
        return require("crease.ranges").has(0)
      end, 5)
      vim.cmd("normal! zM")
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
    end
    -- a function whose signature is wrapped, with a block in its body:
    -- the signature 1..4, the body 4..9, the block 5..7
    function Signature()
      local lines = { "func h(", "\ta int,", "\tb int,", ") (int, error) {", "\tif a > 0 {", "\t\treturn a", "\t}" }
      vim.list_extend(lines, { "\treturn b", "}", "last" })
      Served(lines, { { 0, 2 }, { 3, 7 }, { 4, 5 } }, "signature.txt")
    end
  ]])
  local function chain()
    session.typed("<Esc>")
    session.lua("Chain()")
  end
  local function at(...)
    return session.lua("return At(...)", ...)
  end

  -- the chain of an if, an else if and an else (3..12 in a function
  -- 2..14), every fold closed by `zM`
  chain()
  check(
    "every fold closed by zM: inside the chain its branches are closed, the second and third a line short",
    session.lua("return Closed()"),
    "2..14 3..12 3..5 6..12 6..10 6..8 11..12 15..17 18..24 19..23 19..21 22..23"
  )
  typed("zM", "15G", "h")
  check(
    "h from the line under the function: the function is open, the cursor on its last line",
    at(2, 3),
    "14:0 open 3..12"
  )
  typed("k", "h")
  check(
    "h from the line under the chain: the last branch is open with the cursor at its end, the branches before it one fold",
    { at(3, 10, 11, 12), session.lua("return Line(3)") },
    { "12:2 3..10 3..10 open open", "  if a { ... } else if name { ... } else {" }
  )
  typed("h")
  check("and it stays so, a step on", at(3, 10, 11, 12), "12:1 3..10 3..10 open open")
  for _, key in ipairs({ "$", "<End>" }) do
    chain()
    typed("zM", "2G", "zo", "j", key)
    check(
      key .. " on the chain's one line: the last branch is open with the cursor where its text begins",
      { at(3, 10, 11, 12), session.lua("return Line(3)") },
      { "11:4 3..10 3..10 open open", "  if a { ... } else if name { ... } else {" }
    )
  end
  -- the other ways in: a step onto the first dots, and onto the second
  chain()
  typed("zM", "2G", "zo", "j", "^", "6l")
  check(
    "l onto the chain's first dots: the first branch is open, the other two one fold line under it",
    { at(3, 4, 5, 12), session.lua("return Line(5)") },
    { "4:4 open open 5..12 5..12", "  } else if name { ... } else { ... }" }
  )
  chain()
  typed("zM", "2G", "zo", "j", "^", "28l")
  check(
    "a count of l onto its second dots: the second branch is open (the fold inside it closed), the first and third closed",
    { at(3, 5, 6, 9, 10, 12), session.lua("return Line(3)"), session.lua("return Line(10)") },
    { "6:4 3..5 3..5 6..8 open 10..12 10..12", "  if a { ... } else if name {", "  } else { ... }" }
  )
  -- the chain of two branches in the third function (19..23 in 18..24)
  chain()
  typed("zM", "25G", "h", "h")
  check(
    "h from the line under a chain of two: its second branch is open, the first closed",
    { at(19, 21, 22, 23), session.lua("return Line(19)") },
    { "23:2 19..21 19..21 open open", "  if q { ... } else {" }
  )

  -- a chain in a branch of a chain: an if and an else, 3..7, in the if of
  -- another, 2..10
  session.typed("<Esc>")
  session.lua([[
    local lines = { "fn f {", "  if a {", "    if b {", "      x", "    } else {", "      y", "    }" }
    vim.list_extend(lines, { "  } else {", "    z", "  }", "}", "end" })
    Served(lines, { { 0, 9 }, { 1, 6 }, { 2, 3 }, { 4, 5 }, { 7, 8 } }, "nested.txt")
  ]])
  check(
    "a chain in a branch of a chain, closed by zM",
    session.lua("return Closed()"),
    "1..11 2..10 2..8 3..7 3..5 6..7 9..10"
  )
  typed("zM", "12G", "h", "h")
  check(
    "h from the line under the outer chain: its else is open, its if one fold line with the chain inside it",
    { at(2, 8, 9, 10), session.lua("return Line(2)") },
    { "10:2 2..8 2..8 open open", "  if a { ... } else {" }
  )
  session.lua("vim.cmd('normal! zM')")
  typed("zM", "1G", "zo", "j", "^", "6l")
  check(
    "l onto the outer chain's first dots: its if is open, the cursor on the chain inside, which is one line still",
    { at(2, 3, 7, 8, 10), session.lua("return Line(3)"), session.lua("return Line(8)") },
    { "3:4 open 3..7 3..7 8..10 8..10", "    if b { ... } else { ... }", "  } else { ... }" }
  )
  typed("$")
  check(
    "$ on the chain inside: its else is open, its if closed",
    { at(3, 5, 6, 7), session.lua("return Line(3)") },
    { "6:6 3..5 3..5 open open", "    if b { ... } else {" }
  )
  -- two calls that close on one line: the one inside begins on the first
  -- line the outer one's dots hide and ends on the line shown after them,
  -- as a fold a line short does, and is a fold of its own
  session.typed("<Esc>")
  session.lua([[Served({ "x = foo(", "  bar(", "    y,", "  ))", "after" }, { { 0, 2 }, { 1, 2 } }, "calls.txt")]])
  check("a call in a call, closing on one line, closed by zM", session.lua("return Closed()"), "1..4 2..4")
  typed("zM", "$")
  check(
    "$ on the outer call: it is open, and the call inside it closed as it was",
    { at(1, 2, 4), session.lua("return Line(2)") },
    { "2:2 open 2..4 2..4", "  bar( ... ))" }
  )
  -- a function whose signature is wrapped: its one line is the signature
  -- and the body, the body closed a line short inside it
  session.typed("<Esc>")
  session.lua("Signature()")
  check("the function closed by zM: one line, the body a line short inside it", {
    session.lua("return Closed()"),
    session.lua("return Line(1)"),
  }, { "1..9 1..4 5..9 5..7", "func h( ... ) (int, error) { ... }" })
  typed("zM", "$")
  check(
    "$ on it: the body is open, the signature folded still, the cursor on the body's first line (a closed block)",
    { at(1, 4, 5, 8, 9), session.lua("return Line(1)") },
    { "5:1 1..4 1..4 5..7 open open", "func h( ... ) (int, error) {" }
  )
  session.typed("<Esc>")
  session.lua("Signature()")
  typed("zM", "10G", "h")
  check(
    "h from the line under it: the body is open, the cursor on the function's last line",
    { at(1, 4, 5, 8, 9), session.lua("return Line(1)") },
    { "9:0 1..4 1..4 5..7 open open", "func h( ... ) (int, error) {" }
  )
  -- a file folded by indentation: the fold line ends in its dots, and a
  -- fold inside begins on the first line they hide and runs to the end
  session.typed("<Esc>")
  with.fresh({}, { "top", "one", "    two", "        three", "        four", "end" }, "indented.txt")
  check(
    "a fold by indentation with one inside it to its end, closed by zM",
    session.lua("return Closed()"),
    "3..5 4..5"
  )
  typed("zM", "3G", "$")
  check(
    "$ on a fold line that ends in its dots: the fold is open, and the one inside it closed as it was",
    at(3, 4, 5),
    "4:8 open 4..5 4..5"
  )
  check("the session has nothing to say for itself", session.messages(), "")
  -- Brought onto a place of a closed fold's first line by a jump that
  -- opens no fold (a call, a function of Vim's, a mark gone to by a
  -- command that is no key): the caret is on that place. Vim has such a
  -- cursor heading for the fold line's first column; one brought by a
  -- line move is on the column it was heading for all along.
  session.typed("<Esc>")
  session.lua([[Served({ "top", "fn one(a) {", "  body", "}", "end" }, { { 1, 2 } }, "jump.txt")]])
  session.lua("vim.api.nvim_buf_set_mark(0, 'a', 2, 3, {})")
  -- (where the cursor is, the fold the second line is in, and the cell of
  -- the fold line the caret is drawn on)
  session.lua([[
    function Landed()
      local st = require("crease.caret").state(vim.api.nvim_get_current_win())
      return At(2) .. " cell " .. (st and st.cell or "none")
    end
  ]])
  local function landed(...)
    typed("gg0")
    typed(...)
    return session.lua("return Landed()")
  end
  -- (the mark is gone to with its own column wanted: there before as now)
  check("the cursor put on a place of a closed fold's first line, from another line: the caret on that place", {
    landed(":lua vim.api.nvim_win_set_cursor(0, { 2, 3 })<CR>"),
    landed(":call cursor(2, 4)<CR>"),
    landed(":call search('one')<CR>"),
    landed(":normal! `a<CR>"),
  }, { "2:3 2..4 cell 4", "2:3 2..4 cell 4", "2:3 2..4 cell 4", "2:3 2..4 cell 4" })
  -- (from the end of a line the column wanted is the last: the fold
  -- line's own last character, which is its closing line's)
  check("come onto it by a line move: on the column it was heading for, as ever", {
    landed("4|", "j"),
    landed("j"),
    landed("$", "j"),
  }, { "2:3 2..4 cell 4", "2:0 2..4 cell 1", "4:0 2..4 cell 17" })
  -- A fold line that begins with a tab. `+`, Enter and `-` put the cursor
  -- on a line's first character that is no blank, and the caret is there;
  -- a line move with no column wanted is on the line's first cell.
  session.lua([[Served({ "top of the file", "\tfn one(a) {", "\t\tbody", "\t}", "end" }, { { 1, 2 } }, "jump_in.txt")]])
  check("onto an indented fold line by +, Enter and -: the caret on its first character that is no blank", {
    landed("+"),
    landed("<CR>"),
    landed("5G", "-"),
  }, { "2:1 2..4 cell 9", "2:1 2..4 cell 9", "2:1 2..4 cell 9" })
  check("onto it by a call: on the place; by a line move with no column wanted: on its first cell", {
    landed(":call cursor(2, 5)<CR>"),
    landed("j"),
  }, { "2:4 2..4 cell 12", "2:0 2..4 cell 1" })
  -- (In a window scrolled sideways Vim has a cursor that a jump put into
  -- a closed fold heading for the window's first column, which is not 0.)
  typed(":set nowrap<CR>")
  check("in a window scrolled sideways: a jump lands the caret on its place, a line move on the column wanted", {
    landed("3zl", ":call cursor(2, 8)<CR>"),
    landed("3zl", ":lua vim.api.nvim_win_set_cursor(0, { 2, 7 })<CR>"),
    landed("3zl", "j"),
  }, { "2:7 2..4 cell 15", "2:7 2..4 cell 15", "2:0 2..4 cell 4" })
  typed(":set wrap<CR>")
  -- A fold closed by its key round the cursor keeps the place the cursor
  -- had, and the key that opens it puts the cursor back there. An `r` given
  -- up with Escape on the fold's line is no edit: the place is kept.
  session.typed("<Esc>")
  session.lua("Fresh()")
  session.typed("zR")
  session.typed("10Gww")
  local place = session.lua("return At()")
  session.typed("zc")
  local folded = session.lua("return vim.fn.foldclosed(10)")
  session.typed("r<Esc>")
  session.typed("zo")
  check("r given up with Escape on a fold line, then the fold opened: the cursor is back at its place", {
    place,
    folded,
    session.lua("return { At(10), vim.bo.modified }"),
  }, { "10:8", 9, { "10:8 open", false } })
  check("and the session has nothing to say for itself still", session.messages(), "")
  session.stop()
end)
