-- A search's matches unfolded, in files a server folds: where two folds
-- share a line (an if and its else) a match opens the chain whole; and
-- what becomes of the unfolded folds when the server answers again.
-- Keys are typed into a session of its own; the folds are read as Vim
-- has them.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check
  local with = dofile(here .. "/helpers/unfold_session.lua").open(lib, here)
  local session, typed, fresh, sought = with.session, with.typed, with.fresh, with.sought
  -- a file where two folds share a line (the chain of an if and its
  -- else). A branch open beside a closed one has the line they share
  -- handed to the closed one, and both folds move: so a match in a closed
  -- fold of a chain opens every fold of that chain, no line changes
  -- hands, and all are closed again as they were
  local function chain(opts)
    session.typed("<Esc>")
    session.lua("Chain(...)", opts)
  end
  local three = "18..24 19..23 19..21 22..23"
  local whole = "2..14 3..12 3..5 6..12 6..10 6..8 11..12 15..17 " .. three
  chain()
  check("the file with two chains, every fold closed", session.lua("return Closed()"), whole)
  check(
    "a match in a branch of a chain, the cursor in no fold: every branch of that chain is open, and no fold inside one that has none",
    {
      sought("vim"),
      typed("<F2>"),
      session.lua("return Holders()"),
    },
    {
      "=vim: 6..8 " .. three .. " | n 1",
      { "<F2>: " .. whole .. " | n 1" },
      "",
    }
  )
  check("the same typed and carried out, which lands in the chain; n and N change none", {
    typed("/vim<CR>", "n", "n", "<F2>", "gg"),
    session.lua("return Holders()"),
  }, {
    {
      "/vim<CR>: 6..8 " .. three .. " | n 4",
      "n: 6..8 " .. three .. " | n 11",
      "n: 6..8 " .. three .. " | n 16",
      "<F2>: 2..14 3..12 3..5 6..12 6..10 6..8 11..12 " .. three .. " | n 16",
      "gg: " .. whole .. " | n 1",
    },
    "",
  })
  check("ended with the cursor in a chain: the chain stays open whole until the cursor has left it", {
    typed("/vim<CR>", "<F2>", "11G", "13G", "gg"),
    session.lua("return Holders()"),
  }, {
    {
      "/vim<CR>: 6..8 " .. three .. " | n 4",
      "<F2>: 6..8 15..17 " .. three .. " | n 4",
      "11G: 6..8 15..17 " .. three .. " | n 11",
      "13G: 3..12 3..5 6..12 6..10 6..8 11..12 15..17 " .. three .. " | n 13",
      "gg: " .. whole .. " | n 1",
    },
    "",
  })
  -- (each of these by no search motion first, the cursor in no fold; then
  -- `n` goes to the match, which changes nothing)
  check("a match on a line two branches share: in sight, and the chain as it was after", {
    sought("name"),
    typed("n", "<F2>", "gg"),
    session.lua("return Holders()"),
  }, {
    "=name: 6..8 15..17 " .. three .. " | n 1",
    {
      "n: 6..8 15..17 " .. three .. " | n 5",
      "<F2>: 6..8 15..17 " .. three .. " | n 5",
      "gg: " .. whole .. " | n 1",
    },
    "",
  })
  check("a match in a fold inside a branch: that fold too, closed when the cursor leaves it", {
    sought("deep"),
    typed("n", "<F2>", "9G", "gg"),
    session.lua("return Holders()"),
  }, {
    "=deep: 15..17 " .. three .. " | n 1",
    {
      "n: 15..17 " .. three .. " | n 7",
      "<F2>: 15..17 " .. three .. " | n 7",
      "9G: 6..8 15..17 " .. three .. " | n 9",
      "gg: " .. whole .. " | n 1",
    },
    "",
  })
  check("a match beside a chain, in the fold round it: the chain stays closed, whole", {
    sought("after"),
    typed("<F2>"),
    session.lua("return Holders()"),
  }, {
    "=after: 3..12 3..5 6..12 6..10 6..8 11..12 15..17 " .. three .. " | n 1",
    { "<F2>: " .. whole .. " | n 1" },
    "",
  })
  check("a match in one chain of two: the other is not touched", { sought("second"), typed("<F2>") }, {
    "=second: 2..14 3..12 3..5 6..12 6..10 6..8 11..12 15..17 | n 1",
    { "<F2>: " .. whole .. " | n 1" },
  })
  -- One search after another, then ended away from every fold: as it
  -- was. Made both ways: typed and carried out, each landing in a fold;
  -- and by no search motion, with a jump to a match after the last, so
  -- that it ends with the cursor where the search has been. That something
  -- was unfolded is held with it: a search that did nothing leaves the
  -- file as it was too.
  local sequences = {
    { "vim" },
    { "name" },
    { "deep" },
    { "after" },
    { "second" },
    { "e" },
    { "vim", "deep" },
    { "deep", "vim" },
    { "second", "name", "after" },
    { "e", "second", "e" },
    { "z vim", "first", "name", "x vim" },
  }
  local function through(make)
    local after = {}
    for _, patterns in ipairs(sequences) do
      local unfolded = true
      for _, pattern in ipairs(patterns) do
        -- (read with the cursor in no fold: what is open then, the search
        -- has open, and no visit)
        unfolded = make(pattern):find(": " .. whole .. " |", 1, true) == nil and unfolded
      end
      typed("n", "<F2>")
      local last = typed("gg")[1] .. " " .. session.lua("return Holders()")
      after[#after + 1] = (unfolded and last == "gg: " .. whole .. " | n 1 ") and "as it was"
        or (table.concat(patterns, ", ") .. ": " .. (unfolded and "" or "not unfolded each time, ") .. last)
    end
    return after
  end
  local as_it_was = {}
  for _ = 1, #sequences do
    as_it_was[#as_it_was + 1] = "as it was"
  end
  check(
    "one search after another through the chains, typed and carried out, then ended: unfolded each time, and as it was after",
    through(function(pattern)
      typed("/" .. pattern .. "<CR>")
      return typed("gg")[1]
    end),
    as_it_was
  )
  check(
    "the same by no search motion, and a jump to a match before the end: unfolded each time, and as it was after",
    through(sought),
    as_it_was
  )

  -- typed key by key: the chain whole at the key that has a match in it
  chain()
  check(
    "a search typed key by key, its match in a branch of a chain: the chain whole at that key; given up, as it was",
    {
      typed("/z", " vim", "<Esc>"),
      session.lua("return Holders()"),
    },
    {
      {
        "/z: 6..8 15..17 " .. three .. " | c 11",
        " vim: 6..8 15..17 " .. three .. " | c 11",
        "<Esc>: " .. whole .. " | n 1",
      },
      "",
    }
  )
  check(
    "one pattern typed after another, each with its match in another chain: the one closed whole again, the other open; carried out and ended, as it was",
    {
      typed("/sec", "<C-u>dee", "p", "<CR>", "<F2>", "gg"),
      session.lua("return Holders()"),
    },
    {
      {
        "/sec: 2..14 3..12 3..5 6..12 6..10 6..8 11..12 15..17 | c 22",
        "<C-u>dee: 15..17 " .. three .. " | c 7",
        "p: 15..17 " .. three .. " | c 7",
        "<CR>: 15..17 " .. three .. " | n 7",
        "<F2>: 15..17 " .. three .. " | n 7",
        "gg: " .. whole .. " | n 1",
      },
      "",
    }
  )

  -- a chain as it is left by hand: the first branch open, the others
  -- closed as one fold that has the line they share
  chain()
  session.lua("vim.cmd('2foldopen'); vim.cmd('3foldopen')")
  session.lua("return Seen()")
  session.lua("vim.cmd('3foldopen')")
  local by_hand = session.lua("return Seen() .. ' ' .. Holders()")
  check("a chain opened by hand, its first branch", by_hand, "5..12 15..17 " .. three .. " | n 1 4=start")
  check("a match in the open branch of such a chain: nothing of the chain is opened", {
    typed("/x vim<CR>", "<F2>", "gg"),
    session.lua("return Holders()"),
  }, {
    {
      "/x vim<CR>: 5..12 15..17 " .. three .. " | n 4",
      "<F2>: 5..12 15..17 " .. three .. " | n 4",
      "gg: 5..12 15..17 " .. three .. " | n 1",
    },
    "4=start",
  })
  check("a match in its closed branches: all open, and as they were left by hand after", {
    sought("z vim"),
    typed("n", "<F2>", "gg"),
    session.lua("return Holders()"),
  }, {
    "=z vim: 15..17 " .. three .. " | n 1",
    {
      "n: 15..17 " .. three .. " | n 11",
      "<F2>: 15..17 " .. three .. " | n 11",
      "gg: 5..12 15..17 " .. three .. " | n 1",
    },
    "4=start",
  })

  -- (the first branch closed and the others open, a fold in one of them
  -- closed: a match in that fold opens it and nothing of the chain; the
  -- closed branch is as it was at the end, and the fold is the visit's)
  chain()
  session.lua("vim.cmd('2foldopen'); vim.cmd('3foldopen')")
  session.lua("return Seen()")
  session.lua("vim.cmd('5foldopen'); vim.cmd('normal! zR'); vim.cmd('3foldclose'); vim.cmd('6foldclose')")
  local beside = session.lua("return Seen() .. ' ' .. Holders()")
  check(
    "a match in a fold inside an open branch, beside a closed one: the fold only, closed when the cursor leaves it",
    {
      beside,
      sought("deep"),
      typed("n", "<F2>", "k", "9G", "gg"),
      session.lua("return Holders()"),
    },
    {
      "3..4 6..8 | n 1 4=start",
      "=deep: 3..4 | n 1",
      {
        "n: 3..4 | n 7",
        "<F2>: 3..4 | n 7",
        "k: 3..4 | n 6",
        "9G: 3..4 6..8 | n 9",
        "gg: 3..4 6..8 | n 1",
      },
      "4=start",
    }
  )

  -- (a branch edited in: it stays open, the rest of its chain is closed,
  -- and the chain is as the plugin shows one with a branch open)
  chain()
  check(
    "a branch of a chain edited in while the search has it open: it stays open at the end, the others closed beside it",
    {
      typed("/vim<CR>", "A!<Esc>", "gg", "<F2>"),
      session.lua("return Holders()"),
    },
    {
      {
        "/vim<CR>: 6..8 " .. three .. " | n 4",
        "A!<Esc>: 6..8 " .. three .. " | n 4",
        "gg: 6..8 " .. three .. " | n 1",
        "<F2>: 5..12 15..17 " .. three .. " | n 1",
      },
      "4=start",
    }
  )

  -- (a branch closed by the plugin's key while its chain is unfolded
  -- takes the line it shares with the branch before it, which is a line
  -- shorter then: closed again at the end all the same)
  chain()
  check(
    "a branch closed by a fold key while its chain is unfolded: it stays closed; at the end the other branches are closed again beside it",
    {
      typed("/vim<CR>", "11G", "zc", "<F2>", "gg"),
      session.lua("return Holders()"),
    },
    {
      {
        "/vim<CR>: 6..8 " .. three .. " | n 4",
        "11G: 6..8 " .. three .. " | n 11",
        "zc: 6..8 10..12 " .. three .. " | n 10",
        "<F2>: 6..8 10..12 15..17 " .. three .. " | n 10",
        "gg: 2..14 3..12 3..5 6..12 6..9 6..8 10..12 15..17 " .. three .. " | n 1",
      },
      "9=start",
    }
  )

  -- (two windows on the file, every fold closed in both: the chain
  -- unfolded in the one searched in, and in the other when it is gone to;
  -- both as they were at the end, and no shared line with another fold)
  chain()
  session.lua("vim.cmd('split'); vim.cmd('normal! zM'); vim.cmd('wincmd p')")
  local beside_win = session.lua("return vim.fn.win_getid(vim.fn.winnr('#'))")
  local first_win = session.lua("return vim.api.nvim_get_current_win()")
  check(
    "two windows on a file with chains: unfolded where the cursor is, the other when gone to; both as they were at the end",
    {
      typed("/vim<CR>")[1],
      session.lua("return Closed(...)", beside_win),
      typed("<C-w>p")[1],
      typed("gg", "<F2>")[2],
      session.lua("return Closed(...)", first_win),
      typed("<C-w>p", "gg")[2],
      session.lua("return Closed(...) .. ' ' .. Holders()", beside_win),
    },
    {
      "/vim<CR>: 6..8 " .. three .. " | n 4",
      whole,
      "<C-w>p: 6..8 " .. three .. " | n 1",
      "<F2>: " .. whole .. " | n 1",
      -- (the first window, its cursor in the chain still: the chain the visit's)
      "6..8 15..17 " .. three,
      "gg: " .. whole .. " | n 1",
      whole .. " ",
    }
  )
  session.lua("vim.cmd('silent only')")

  -- two branches closed as one fold by the plugin's key: a match inside
  -- opens both, and they are one fold again after
  chain()
  session.lua("vim.cmd('normal! zR')")
  typed("4G", "zc", "9G", "zc", "gg")
  local joined = { session.lua("return Closed()"), session.lua("return Holders()") }
  check(
    "a match in two branches closed as one fold: both open, and one fold again when the cursor has left the chain",
    {
      joined,
      sought("deep"),
      typed("n", "<F2>", "gg"),
      session.lua("return Holders()"),
    },
    {
      -- (the fold of the two, the first branch closed inside it)
      { "3..10 3..5", "4=end 9=end" },
      "=deep:  | n 1",
      { "n:  | n 7", "<F2>:  | n 7", "gg: " .. joined[1] .. " | n 1" },
      joined[2],
    }
  )

  -- the visit (nothing highlighted) in a chain: the same folds, closed
  -- when the cursor has left the chain
  chain()
  session.lua("vim.o.hlsearch = false")
  check("without 'hlsearch', a search landing in a chain: the chain whole for the visit, closed behind the cursor", {
    typed("/vim<CR>", "n", "n", "gg"),
    session.lua("return Holders()"),
  }, {
    {
      "/vim<CR>: 6..8 15..17 " .. three .. " | n 4",
      "n: 6..8 15..17 " .. three .. " | n 11",
      "n: 2..14 3..12 3..5 6..12 6..10 6..8 11..12 " .. three .. " | n 16",
      "gg: " .. whole .. " | n 1",
    },
    "",
  })

  -- a chain in a branch of a chain, beginning on that branch's first line
  session.typed("<Esc>")
  session.lua([[
    Usual = { Chained, Rows }
    Chained = {
      "top", --            1
      "fn f {", --         2
      "  if a {", --       3  the outer chain 3..12, its first branch 3..5
      "    one", --        4
      "  } else {", --     5  its second 6..12
      "    if b {", --     6  the inner chain 6..10, its first branch 6..8
      "      two", --      7
      "    } else {", --   8  its second 9..10
      "      three", --    9
      "    }", --         10
      "    tail", --      11
      "  }", --           12
      "}", --             13
      "end", --           14
    }
    Rows = { { 1, 11 }, { 2, 3 }, { 4, 10 }, { 5, 6 }, { 7, 8 } }
    Chain()
  ]])
  local nested = "2..13 3..12 3..5 6..12 6..10 6..8 9..10"
  check(
    "a chain inside a branch of a chain: a match in the outer one leaves the inner closed; one in the inner opens both, each closed when the cursor has left it",
    {
      session.lua("return Closed()"),
      sought("one"),
      typed("<F2>"),
      sought("three"),
      typed("n", "<F2>", "11G", "gg"),
      session.lua("return Holders()"),
    },
    {
      nested,
      "=one: 6..10 6..8 9..10 | n 1",
      { "<F2>: " .. nested .. " | n 1" },
      "=three:  | n 1",
      { "n:  | n 9", "<F2>:  | n 9", "11G: 6..10 6..8 9..10 | n 11", "gg: " .. nested .. " | n 1" },
      "",
    }
  )
  session.lua("Chained, Rows = Usual[1], Usual[2]")

  -- a window that folds the file another way (by hand here): a fold on a
  -- chain's lines is a fold like any other there
  chain()
  session.lua([[
    vim.cmd("normal! zR")
    vim.cmd("setlocal foldmethod=manual")
    vim.cmd("normal! zE")
    vim.cmd("3,5fold | 6,12fold")
    vim.cmd("normal! zM")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
  ]])
  check(
    "a window that folds the file by hand, with folds on a chain's lines: the one with the match is opened, and no other",
    {
      session.lua("return Closed()"),
      sought("x vim"),
      typed("<F2>"),
    },
    { "3..5 6..12", "=x vim: 6..12 | n 1", { "<F2>: 3..5 6..12 | n 1" } }
  )

  -- (In what follows the text is changed on a line in no fold, where it
  -- is only to have the server answer: a fold the text is changed in
  -- stays open, which is held further up.)
  -- The server answers again. After a change of the text Vim keeps what
  -- is open and what is closed; the matches are looked for again.
  local function state()
    return session.lua("return Seen() .. ' ' .. Holders()")
  end
  local three1 = "19..25 20..24 20..22 23..24"
  chain()
  typed("/vim<CR>", "gg")
  -- (the answer is seen to be in: it has the second chain no more)
  session.lua([[
    local rows = {}
    for i = 1, #Rows - 2 do
      rows[i] = { Rows[i][1] + 1, Rows[i][2] + 1 }
    end
    Server.ranges = dofile(Here .. "/helpers/server.lua").ranges(rows)
    Answered(function()
      vim.api.nvim_buf_set_lines(0, 0, 0, false, { "new" })
    end)
  ]])
  check(
    "a line added above and the server's answer for it, a search highlighted: unfolded still, a line down; as it was at the end",
    {
      state(),
      typed("<F2>"),
      session.lua("return Holders()"),
    },
    {
      "7..9 19..25 | n 2 ",
      { "<F2>: 3..15 4..13 4..6 7..13 7..11 7..9 12..13 16..18 19..25 | n 2" },
      "",
    }
  )
  -- (the answer is seen to be in: it has the second chain no more, and
  -- the fold round that is closed still, alone)
  chain()
  typed("/vim<CR>")
  session.lua([[
    Server.ranges =
      dofile(Here .. "/helpers/server.lua").ranges({ { 1, 12 }, { 2, 3 }, { 4, 8 }, { 5, 6 }, { 9, 10 }, { 14, 15 }, { 17, 22 } })
    Answered(function()
      vim.api.nvim_buf_set_lines(0, 24, 25, false, { "end all" })
    end)
  ]])
  check(
    "the server's answer for a changed text, the cursor in a chain a search has open: open whole still, closed whole after",
    {
      state(),
      typed("<F2>", "gg"),
      session.lua("return Holders()"),
    },
    {
      "6..8 18..24 | n 4 ",
      {
        "<F2>: 6..8 15..17 18..24 | n 4",
        "gg: 2..14 3..12 3..5 6..12 6..10 6..8 11..12 15..17 18..24 | n 1",
      },
      "",
    }
  )
  -- (a line typed into a branch, and the server's answer for the text
  -- with it)
  chain()
  typed("/vim<CR>")
  session.lua([[
    Server.ranges = dofile(Here .. "/helpers/server.lua").ranges({
      { 1, 13 },
      { 2, 4 },
      { 5, 9 },
      { 6, 7 },
      { 10, 11 },
      { 15, 16 },
      { 18, 23 },
    })
  ]])
  local asked = session.lua("return #Server.asked()")
  session.typed("onew<Esc>")
  session.lua("Answered(nil, ...)", asked)
  -- (the branch typed in, and the folds round it, stay open: the text was
  -- changed in them. The other branches are closed when the cursor has
  -- left the chain, and the chain is as the plugin shows one with its
  -- first branch open.)
  check(
    "a line typed into a branch of a chain a search has open, and the server's answer: open whole still; the branch stays open after",
    {
      state(),
      typed("<F2>", "gg"),
      session.lua("return Holders()"),
    },
    {
      -- (the answer in: the second chain is gone from it)
      "7..9 19..25 | n 5 ",
      {
        "<F2>: 7..9 16..18 19..25 | n 5",
        "gg: 6..13 16..18 19..25 | n 1",
      },
      "5=start",
    }
  )
  -- (an answer that no longer has the chain: what is left of what was
  -- closed is closed at the end)
  chain()
  typed("/vim<CR>", "gg")
  session.lua([[
    Server.ranges =
      dofile(Here .. "/helpers/server.lua").ranges({ { 1, 12 }, { 2, 3 }, { 5, 6 }, { 14, 15 }, { 17, 22 }, { 18, 19 }, { 20, 21 } })
    Answered(function()
      vim.api.nvim_buf_set_lines(0, 24, 25, false, { "end all" })
    end)
  ]])
  check(
    "the server's answer no longer has the chain a search has open: the folds there are, with a match, open; those left, closed at the end",
    {
      state(),
      -- (what counts as closed meanwhile: the folds there are)
      session.lua("return Counted()"),
      typed("<F2>"),
    },
    {
      "6..8 " .. three .. " | n 1 ",
      "2..14 3..5 6..8 15..17 " .. three,
      { "<F2>: 2..14 3..5 6..8 15..17 " .. three .. " | n 1" },
    }
  )
  -- (the same with the cursor where the chain was: its folds are held
  -- for the cursor while they are folds, and no longer)
  chain()
  typed("/vim<CR>")
  session.lua([[
    Server.ranges =
      dofile(Here .. "/helpers/server.lua").ranges({ { 1, 12 }, { 2, 3 }, { 5, 6 }, { 14, 15 }, { 17, 22 }, { 18, 19 }, { 20, 21 } })
    Answered(function()
      vim.api.nvim_buf_set_lines(0, 24, 25, false, { "end all" })
    end)
  ]])
  check("the same with the cursor in the chain that is no more: what counts as closed is the folds there are", {
    state(),
    session.lua("return Counted()"),
    typed("<F2>", "gg"),
  }, {
    "6..8 " .. three .. " | n 4 ",
    "2..14 3..5 6..8 15..17 " .. three,
    {
      "<F2>: 6..8 15..17 " .. three .. " | n 4",
      "gg: 2..14 3..5 6..8 15..17 " .. three .. " | n 1",
    },
  })
  -- (during a visit the change ends the visit: what it opened stays open,
  -- the chain whole)
  chain()
  session.lua("vim.o.hlsearch = false")
  typed("/vim<CR>")
  session.lua([[
    Server.ranges =
      dofile(Here .. "/helpers/server.lua").ranges({ { 1, 12 }, { 2, 3 }, { 4, 8 }, { 5, 6 }, { 9, 10 }, { 14, 15 }, { 17, 22 } })
    Answered(function()
      vim.api.nvim_buf_set_lines(0, 12, 13, false, { "  after all" })
    end)
  ]])
  check(
    "the text changed and the server's answer for it, during a visit in a chain: the visit is over, the chain open whole",
    {
      state(),
      typed("gg"),
      session.lua("return Holders()"),
    },
    {
      -- (the answer in: the second chain is gone from it)
      "6..8 15..17 18..24 | n 4 ",
      { "gg: 6..8 15..17 18..24 | n 1" },
      "",
    }
  )

  -- A server's first answer (it comes late, or it is another server in
  -- place of one that went): the folds are built anew, and what counted
  -- as closed is closed again, the folds a search has open with it. They
  -- are opened again.
  chain()
  typed("/vim<CR>", "gg")
  session.lua("Restart()")
  check(
    "the server gone and one in its place, a search highlighted: its first answer in, unfolded as before; as it was at the end",
    {
      state(),
      typed("<F2>"),
      session.lua("return Holders()"),
    },
    {
      "6..8 " .. three .. " | n 1 ",
      { "<F2>: " .. whole .. " | n 1" },
      "",
    }
  )
  chain()
  typed("/vim<CR>")
  session.lua("Restart()")
  check("the same with the cursor in a chain the search has open: open whole under it still, closed whole after", {
    state(),
    typed("<F2>", "gg"),
    session.lua("return Holders()"),
  }, {
    "6..8 " .. three .. " | n 4 ",
    { "<F2>: 6..8 15..17 " .. three .. " | n 4", "gg: " .. whole .. " | n 1" },
    "",
  })
  chain()
  session.lua("vim.o.hlsearch = false")
  typed("/vim<CR>")
  session.lua("Restart()")
  check(
    "the same during a visit in a chain: the chain open whole still, and closed whole when the cursor has left it",
    {
      state(),
      typed("11G", "gg"),
      session.lua("return Holders()"),
    },
    {
      "6..8 15..17 " .. three .. " | n 4 ",
      { "11G: 6..8 15..17 " .. three .. " | n 11", "gg: " .. whole .. " | n 1" },
      "",
    }
  )
  -- (A search made before the server has answered at all: the file folds
  -- by indentation until then. The first answer closes again what was
  -- closed where it has a fold on the same lines: the second chain is the
  -- one fold both have, and the search's match is in it. Beside it the
  -- same file with no search, as it is then.)
  session.typed("<Esc>")
  session.lua("vim.o.shiftwidth = 2; Chain(nil, true)")
  session.lua("Released()")
  local plain = state()
  session.typed("<Esc>")
  session.lua("Chain(nil, true)")
  local early = typed("/first<CR>", "gg")
  session.lua("Released()")
  check(
    "a search made before the server's first answer: the fold of the answer that hides its match is open, whole; closed again at the end",
    {
      plain,
      early,
      state(),
      typed("<F2>"),
      session.lua("return Holders()"),
    },
    {
      "19..23 19..21 22..23 | n 1 ",
      { "/first<CR>: 3..13 6..9 | n 20", "gg: 3..13 6..9 | n 1" },
      " | n 1 ",
      -- (the branches in it are as Vim made them when the answer came:
      -- open, the fold round them being open then; closed with no search,
      -- that fold being closed then)
      { "<F2>: 19..23 | n 1" },
      "",
    }
  )
  session.lua("vim.o.shiftwidth = 4")

  -- (What the user has open, and where the cursor is, when the first
  -- answer comes during a highlighted search. A file of its own, folded
  -- by indentation until the answer, which is held back.)
  local function held(lines, rows, name)
    session.typed("<Esc>")
    session.lua(
      [[
      local lines, rows, name = ...
      vim.cmd("silent only | silent %bwipeout!")
      vim.cmd("nohlsearch")
      vim.fn.setreg("/", "")
      require("crease").setup({ persist = { enabled = false } })
      local standin = dofile(Here .. "/helpers/server.lua")
      Server = Server or standin.new()
      Server.ranges = standin.ranges(rows)
      Server.held = true
      vim.fn.writefile(lines, name)
      vim.cmd.edit(name)
      Server.attach(vim.api.nvim_get_current_buf())
      vim.cmd("normal! zM")
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
    ]],
      lines,
      rows,
      name
    )
  end
  held(
    { "top", "fn one", "    a", "        x1", "        x2", "    b", "        y1", "        y2 vim", "    c", "end" },
    { { 2, 8 }, { 3, 4 }, { 6, 7 } },
    "hand.txt"
  )
  local hand = typed("/vim<CR>", "4G", "zo")
  session.lua([[assert(not require("crease.ranges").has(0), "the server has answered before it was let")]])
  session.lua("Released()")
  check(
    "a fold opened by hand inside a fold the search has open, then the server's first answer: open still, the cursor's line in view",
    { hand[3], session.lua("return { require('crease.ranges').has(0), vim.fn.foldclosed(4) }") },
    { "zo:  | n 4", { true, -1 } }
  )
  held(
    { "top", "fn one", "    a", "    b {", "    c", "    d }", "    e vim", "    f", "end" },
    { { 2, 7 }, { 3, 4 } },
    "new.txt"
  )
  local off = typed("/vim<CR>", "kk")
  session.lua([[assert(not require("crease.ranges").has(0), "the server has answered before it was let")]])
  session.lua("Released()")
  check(
    "the cursor on a line with no match, a fold of the first answer round it: not closed over the cursor",
    { off[2], session.lua("return { require('crease.ranges').has(0), vim.fn.foldclosed(5) }") },
    { "kk:  | n 5", { true, -1 } }
  )

  session.typed("<Esc>")
  -- (and from first to last the session has said nothing else: a search
  -- that goes round the end of the file, a pattern that is not found and
  -- a file written are no words that are kept)
  check("the session has nothing to say for itself", session.messages(), "")
  session.stop()
end)
