-- A search's matches unfolded: while its matches are highlighted every
-- closed fold that hides one is open and the others stay closed; when
-- the highlighting ends the window is as it was, but for the folds the
-- cursor is in, which close as it leaves them. Keys are typed into a
-- session of its own; the folds are read as Vim has them.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

lib.run(function(t)
  local check = t.check
  local session = lib.child({
    init = ([[
      Here = %q
      vim.o.shiftwidth, vim.o.hlsearch = 4, true
      vim.keymap.set("n", "<F2>", "<Cmd>nohlsearch<CR>")
      -- folds by indentation: 3..7 holding 5..6, 9..11, 13..14
      Lines = {
        "top",
        "fn one",
        "    a one",
        "    inner",
        "        vim here",
        "        b",
        "    c",
        "fn two",
        "    d",
        "    Vim there",
        "    e",
        "fn three",
        "    f",
        "    g",
        "end vim",
      }
      function Fresh(opts, lines, name)
        vim.cmd("silent only | silent %%bwipeout!")
        vim.cmd("nohlsearch")
        vim.fn.setreg("/", "")
        vim.o.ignorecase, vim.o.smartcase, vim.o.hlsearch = true, false, true
        require("crease").setup(vim.tbl_deep_extend("force", { persist = { enabled = false } }, opts or {}))
        vim.fn.writefile(lines or Lines, name or "unfold.txt")
        vim.cmd.edit(name or "unfold.txt")
        vim.cmd("normal! zM")
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
      end
      -- every closed fold of the window as Vim has it, those inside closed
      -- ones too: nothing that only counts as closed
      function Closed(win)
        local folds = require("crease.folds")
        local asked = folds.visiting
        folds.visiting = nil
        local ok, found = pcall(folds.closed, win or 0, true)
        folds.visiting = asked
        local out = {}
        for _, f in ipairs(assert(ok and found, found)) do
          out[#out + 1] = f.start .. ".." .. f.stop
        end
        return table.concat(out, " ")
      end
      -- who has each line two folds share, where it is not the fold that
      -- ends there
      function Holders()
        local st, out = require("crease.state").states[vim.api.nvim_get_current_buf()], {}
        for row, who in pairs(st and st.owners or {}) do
          out[#out + 1] = row .. "=" .. who
        end
        table.sort(out)
        return table.concat(out, " ")
      end
      -- the folds that are closed or count as closed, as the plugin has
      -- them: what it would keep of the file
      function Counted()
        local out = {}
        for _, f in ipairs(require("crease.folds").closed(vim.api.nvim_get_current_win(), true)) do
          out[#out + 1] = f.start .. ".." .. f.stop
        end
        return table.concat(out, " ")
      end
      function Seen()
        -- (as a screen does: every fold line is asked for, and what is
        -- done a moment after one is drawn has its moment)
        for l = 1, vim.fn.line("$") do
          if vim.fn.foldclosed(l) == l then
            vim.fn.foldtextresult(l)
          end
        end
        vim.wait(60, function()
          return false
        end)
        return Closed() .. " | " .. vim.api.nvim_get_mode().mode .. " " .. vim.api.nvim_win_get_cursor(0)[1]
      end
      -- a file a server folds, with lines two folds share: an if, an else
      -- if (a loop in it) and an else in one function, an if and an else
      -- in another
      Chained = {
        "top", --                1
        "fn check {", --         2
        "  if a {", --           3  the chain 3..12, its first branch 3..5
        "    x vim", --          4
        "  } else if name {", -- 5  the last two 6..12, the second 6..10
        "    loop {", --         6  and a fold inside it that begins where it does, 6..8
        "      deep", --         7
        "    }", --              8
        "    y", --              9
        "  } else {", --        10  the third 11..12
        "    z vim", --         11
        "  }", --               12
        "  after", --           13
        "}", --                 14
        "fn two {", --          15
        "  vim", --             16
        "}", --                 17
        "fn three {", --        18
        "  if q {", --          19  the chain 19..23, its first branch 19..21
        "    first", --         20
        "  } else {", --        21  the second 22..23
        "    second", --        22
        "  }", --               23
        "}", --                 24
        "end", --               25
      }
      -- (the rows the server folds, as it sends them: a line short of
      -- the closer)
      Rows = { { 1, 12 }, { 2, 3 }, { 4, 8 }, { 5, 6 }, { 9, 10 }, { 14, 15 }, { 17, 22 }, { 18, 19 }, { 20, 21 } }
      function Moved(by)
        local rows = {}
        for _, r in ipairs(Rows) do
          rows[#rows + 1] = { r[1] + by, r[2] + by }
        end
        return dofile(Here .. "/server.lua").ranges(rows)
      end
      -- Change the text and wait until the server has been asked about
      -- it and its answer is in. (Keys are typed before this is called,
      -- with how often the server had been asked before them: none is
      -- run while this waits.)
      function Answered(change, before)
        before = before or #Server.asked()
        if change then
          change()
        end
        vim.wait(3000, function()
          return #Server.asked() > before
        end, 5)
        assert(#Server.asked() > before, "the server was not asked about the change")
        vim.wait(120, function()
          return false
        end)
      end
      -- The server gone and another in its place, with the same folds:
      -- its first answer builds the folds anew.
      Servers = 0
      function Restart()
        local buf, ranges = vim.api.nvim_get_current_buf(), Server.ranges
        local id = Server.client_id
        vim.lsp.get_client_by_id(id):stop()
        vim.wait(2000, function()
          return vim.lsp.get_client_by_id(id) == nil
        end, 5)
        vim.wait(100, function()
          return false
        end)
        Servers = Servers + 1
        Server = dofile(Here .. "/server.lua").new("again" .. Servers)
        Server.ranges = ranges
        Server.attach(buf)
        vim.wait(2000, function()
          return require("crease.ranges").has(0)
        end, 5)
        vim.wait(100, function()
          return false
        end)
      end
      -- (`held`: the server's answer is kept back, until Server.release())
      function Chain(opts, held)
        vim.cmd("silent only | silent %%bwipeout!")
        vim.cmd("nohlsearch")
        vim.fn.setreg("/", "")
        vim.o.ignorecase, vim.o.smartcase, vim.o.hlsearch = true, false, true
        require("crease").setup(vim.tbl_deep_extend("force", { persist = { enabled = false } }, opts or {}))
        local standin = dofile(Here .. "/server.lua")
        Server = Server or standin.new()
        Server.ranges = Moved(0)
        Server.held = held or false
        vim.fn.writefile(Chained, "chained.txt")
        vim.cmd.edit("chained.txt")
        Server.attach(vim.api.nvim_get_current_buf())
        if not held then
          vim.wait(2000, function()
            return require("crease.ranges").has(0)
          end, 5)
        end
        vim.cmd("normal! zM")
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
      end
      function Released()
        Server.held = false
        Server.release()
        vim.wait(2000, function()
          return require("crease.ranges").has(0)
        end, 5)
        vim.wait(100, function()
          return false
        end)
      end
    ]]):format(here),
  })
  local function typed(...)
    local seen = {}
    for _, keys in ipairs({ ... }) do
      session.typed(keys)
      seen[#seen + 1] = keys .. ": " .. session.lua("return Seen()")
    end
    return seen
  end
  local function fresh(opts, lines, name)
    session.typed("<Esc>")
    session.lua("Fresh(...)", opts, lines, name)
  end
  -- A search made by no search motion: its pattern is given to Vim and
  -- its matches are lit, the cursor staying where it is. No fold is
  -- landed in and none is visited: what is open after it was opened for
  -- what is highlighted, and by nothing else. (A search typed and carried
  -- out lands in a fold, which is opened for the visit before the matches
  -- are looked for: a chain landed in is open whole by then.)
  local function sought(pattern)
    session.lua("vim.fn.setreg('/', ...); vim.v.hlsearch = 1", pattern)
    session.typed("<Ignore>")
    return "=" .. pattern .. ": " .. session.lua("return Seen()")
  end
  local all = "3..7 5..6 9..11 13..14"

  fresh()
  check("the file, every fold closed", session.lua("return Closed()"), all)

  -- carried out: every fold with a match, and no other; n and N change none
  check(
    "a search carried out: every fold that hides a match is open, the others closed",
    typed("/vim<CR>", "n", "n", "N"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "n: 13..14 | n 15",
      "N: 13..14 | n 10",
    }
  )
  -- the end: as it was, but for the cursor's fold, which the visit has
  check(
    "the highlighting ended: folded as it was, the cursor's fold open until the cursor leaves it",
    typed(":nohlsearch<CR>", "gg"),
    { ":nohlsearch<CR>: 3..7 5..6 13..14 | n 10", "gg: " .. all .. " | n 1" }
  )
  check(
    "n after it: highlighted again, unfolded again; ended from a mapping, off a fold: as it was",
    typed("n", "G", "<F2>"),
    {
      "n: 13..14 | n 5",
      "G: 13..14 | n 15",
      "<F2>: " .. all .. " | n 15",
    }
  )

  -- another search in its place, and * with its own case
  fresh()
  session.lua("vim.o.smartcase = true")
  check(
    "another search takes its place; a typed search is held to 'smartcase', * on the same word is not",
    typed("/inner<CR>", "/a one<CR>", "/Vim<CR>", "*"),
    {
      "/inner<CR>: 5..6 9..11 13..14 | n 4",
      "/a one<CR>: 5..6 9..11 13..14 | n 3",
      "/Vim<CR>: 3..7 5..6 13..14 | n 10",
      "*: 13..14 | n 15",
    }
  )
  check(
    "and ended on a line in no fold: as it was",
    typed("gg", "<F2>"),
    { "gg: 13..14 | n 1", "<F2>: " .. all .. " | n 1" }
  )

  -- a match that goes on over lines: its last line's fold too
  fresh()
  check(
    "a match over two lines, its second in a closed fold: that fold is open",
    typed("/fn two\\n    d<CR>", "<F2>", "gg"),
    {
      "/fn two\\n    d<CR>: 3..7 5..6 13..14 | n 8",
      "<F2>: " .. all .. " | n 8",
      "gg: " .. all .. " | n 1",
    }
  )

  -- an edit while it is highlighted: the note goes with the text
  fresh()
  typed("/vim<CR>")
  session.lua("vim.api.nvim_buf_set_lines(0, 0, 0, false, { 'new', 'newer' })")
  check("lines added above while it is highlighted, then ended: folded as it was, two lines down", typed("G", "<F2>"), {
    "G: 15..16 | n 17",
    "<F2>: 5..9 7..8 11..13 15..16 | n 17",
  })
  -- (and a match the edit makes, in a fold that had none)
  fresh()
  typed("/vim<CR>", "G")
  session.lua("vim.api.nvim_buf_set_lines(0, 12, 13, false, { '    vim f' })")
  check("a line changed to hold a match while it is highlighted: its fold is open at once", typed("k", "<F2>"), {
    "k:  | n 14",
    "<F2>: 3..7 5..6 9..11 | n 14",
  })
  -- a fold closed by hand meanwhile is of what it was, at the next search
  -- (one that was open before the search)
  fresh()
  session.lua("vim.cmd('9foldopen')")
  typed("/vim<CR>", "G")
  session.lua("vim.cmd('9foldclose')")
  check("a fold closed by hand while it is highlighted: opened for the next search that has a match in it", {
    session.lua("return Closed()"),
    typed("/there<CR>", "G", "<F2>"),
  }, {
    "9..11 13..14",
    { "/there<CR>: 3..7 5..6 13..14 | n 10", "G: 3..7 5..6 13..14 | n 15", "<F2>: " .. all .. " | n 15" },
  })

  -- a fold the text was changed in while the search had it open stays
  -- open: at the end, and when the search no longer has a match in it
  fresh()
  check(
    "a fold edited in while the search has it open stays open at the end; the others are closed",
    typed("/vim<CR>", "A!<Esc>", "G", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "A!<Esc>: 13..14 | n 5",
      "G: 13..14 | n 15",
      "<F2>: 9..11 13..14 | n 15",
    }
  )
  fresh()
  check(
    "a match changed away in its fold, and the text changed elsewhere after: that fold stays open, though it has no match now",
    typed("/vim<CR>", "n", "cwnone<Esc>", "gg", "x", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "cwnone<Esc>: 13..14 | n 10",
      "gg: 13..14 | n 1",
      "x: 13..14 | n 1",
      "<F2>: 3..7 5..6 13..14 | n 1",
    }
  )

  -- By hand, with a fold key, while the search is highlighted: a fold
  -- stays as it is put. One closed stays closed for that search, whatever
  -- becomes of the text; one opened stays open, and is no fold of the
  -- search's any more.
  fresh()
  check(
    "a fold with a match closed by a fold key while the search is highlighted: closed still when the text changes; closed at the end",
    typed("/vim<CR>", "n", "zc", "gg", "x", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "zc: 9..11 13..14 | n 9",
      "gg: 9..11 13..14 | n 1",
      "x: 9..11 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  fresh()
  -- (the next search lands outside it, so that nothing but the search opens it)
  check(
    "and another search, with a match in it, opens it: it is closed for the search it was closed in",
    typed("/vim<CR>", "n", "zc", "/vi<CR>", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "zc: 9..11 13..14 | n 9",
      "/vi<CR>: 13..14 | n 15",
      "<F2>: " .. all .. " | n 15",
    }
  )
  fresh()
  session.lua("vim.cmd('9foldopen')")
  check(
    "one that was open before the search, closed so: closed still when the text changes, and at the end",
    typed("/vim<CR>", "n", "zc", "gg", "x", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "zc: 9..11 13..14 | n 9",
      "gg: 9..11 13..14 | n 1",
      "x: 9..11 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  fresh()
  check(
    "the same search goes into a fold closed so: open while the cursor is in it, as for a visit, and closed behind it",
    typed("/vim<CR>", "n", "zc", "gg", "n", "n", "n"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "zc: 9..11 13..14 | n 9",
      "gg: 9..11 13..14 | n 1",
      "n: 9..11 13..14 | n 5",
      "n: 13..14 | n 10",
      "n: 9..11 13..14 | n 15",
    }
  )
  fresh()
  check(
    "a fold with no match opened by a fold key while the search is highlighted: open still when the text changes and at the end, and counted as closed no more",
    {
      typed("/vim<CR>", "13G", "zo", "gg", "x"),
      session.lua("return Counted()"),
      typed("<F2>"),
    },
    {
      { "/vim<CR>: 13..14 | n 5", "13G: 13..14 | n 13", "zo:  | n 13", "gg:  | n 1", "x:  | n 1" },
      "3..7 5..6 9..11",
      { "<F2>: 3..7 5..6 9..11 | n 1" },
    }
  )
  fresh()
  check(
    "every fold closed by zM while the search is highlighted: closed still when the text changes",
    typed("/vim<CR>", "zM", "gg", "x", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "zM: " .. all .. " | n 5",
      "gg: " .. all .. " | n 1",
      "x: " .. all .. " | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  fresh()
  check(
    "every fold opened by zR while the search is highlighted: none is the search's to close at the end",
    typed("/vim<CR>", "zR", "<F2>", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      "zR:  | n 5",
      "<F2>:  | n 5",
      "gg:  | n 1",
    }
  )

  -- (another search typed and given up leaves it closed: it was closed
  -- for the search that is highlighted again)
  fresh()
  check(
    "a fold closed by a fold key, then another search typed and given up: closed still",
    typed("/vim<CR>", "n", "zc", "gg", "/the", "<Esc>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "zc: 9..11 13..14 | n 9",
      "gg: 9..11 13..14 | n 1",
      "/the: 3..7 5..6 13..14 | c 10",
      "<Esc>: 9..11 13..14 | n 1",
    }
  )
  -- (a fold closed by hand round one the search has open: that one is
  -- closed inside it at the end, as it was)
  fresh()
  check(
    "a fold closed by a fold key round one the search has open: at the end that one is closed inside it again",
    typed("/vim<CR>", "4G", "zc", "gg", "<F2>", "3G", "zo"),
    {
      "/vim<CR>: 13..14 | n 5",
      "4G: 13..14 | n 4",
      "zc: 3..7 13..14 | n 3",
      "gg: 3..7 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
      "3G: " .. all .. " | n 3",
      "zo: 5..6 9..11 13..14 | n 3",
    }
  )

  -- (the same for a search that is not typed at all, and that lands in
  -- no fold: nothing but the search's own step has to do with it)
  fresh()
  session.lua("vim.cmd('9foldopen')")
  typed("/inner<CR>", "G")
  session.lua("vim.cmd('9foldclose')")
  session.lua("vim.fn.setreg('/', 'there')")
  check(
    "a fold closed by a command while one search is highlighted, then another pattern with a match in it: closed at the end",
    typed("l", "<F2>"),
    {
      "l: 3..7 5..6 13..14 | n 15",
      "<F2>: " .. all .. " | n 15",
    }
  )
  -- (Typed key by key, as a hand types: the search is unfolded as it is
  -- typed, and carrying it out changes nothing. What holds for a search
  -- carried out holds then too.)
  fresh()
  session.lua("vim.cmd('9foldopen')")
  typed("/vim<CR>")
  session.lua("vim.cmd('9foldclose')")
  check(
    "a fold closed by a command while one search is highlighted, another typed key by key: closed at the end, as it was when that one began",
    typed("/the", "re", "<CR>", "G", "<F2>"),
    {
      "/the: 3..7 5..6 13..14 | c 10",
      "re: 3..7 5..6 13..14 | c 10",
      "<CR>: 3..7 5..6 13..14 | n 10",
      "G: 3..7 5..6 13..14 | n 15",
      "<F2>: " .. all .. " | n 15",
    }
  )
  fresh()
  check(
    "a search typed key by key over another, then a fold closed by a fold key: closed still when the text changes",
    typed("/vim<CR>", "/th", "e", "<CR>", "zc", "gg", "x"),
    {
      "/vim<CR>: 13..14 | n 5",
      "/th: 3..7 5..6 13..14 | c 10",
      "e: 3..7 5..6 13..14 | c 10",
      "<CR>: 3..7 5..6 13..14 | n 10",
      "zc: " .. all .. " | n 9",
      "gg: " .. all .. " | n 1",
      "x: " .. all .. " | n 1",
    }
  )

  -- The other fold keys, Vim's own: each leaves a fold as it puts it.
  fresh()
  check(
    "za on a fold the search has open closes it, and it stays closed; on a closed fold with no match it opens it, and it stays open",
    typed("/vim<CR>", "n", "za", "13G", "za", "gg", "x", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "za: 9..11 13..14 | n 9",
      "13G: 9..11 13..14 | n 13",
      "za: 9..11 | n 13",
      "gg: 9..11 | n 1",
      "x: 9..11 | n 1",
      "<F2>: 3..7 5..6 9..11 | n 1",
    }
  )
  fresh()
  check(
    "zC in a fold inside a fold, both open for the search: both closed, and closed still when the text changes; zO on them: open, at the end too",
    typed("/vim<CR>", "zC", "gg", "x", "3G", "zO", "gg", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "zC: 3..7 5..6 13..14 | n 3",
      "gg: 3..7 5..6 13..14 | n 1",
      "x: 3..7 5..6 13..14 | n 1",
      "3G: 3..7 5..6 13..14 | n 3",
      "zO: 13..14 | n 3",
      "gg: 13..14 | n 1",
      "<F2>: 9..11 13..14 | n 1",
    }
  )
  fresh()
  check(
    "zA the same: every fold round the cursor closed, then open",
    typed("/vim<CR>", "zA", "gg", "x", "3G", "zA", "gg", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "zA: 3..7 5..6 13..14 | n 3",
      "gg: 3..7 5..6 13..14 | n 1",
      "x: 3..7 5..6 13..14 | n 1",
      "3G: 3..7 5..6 13..14 | n 3",
      "zA: 13..14 | n 3",
      "gg: 13..14 | n 1",
      "<F2>: 9..11 13..14 | n 1",
    }
  )
  -- (closed with the one round it by one key, and opened again at once:
  -- it was closed by hand and opened by hand, and is open at the end)
  fresh()
  check(
    "a fold closed with the one round it by one key and opened again at once: open at the end",
    typed("/vim<CR>", "zC", "zO", "gg", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "zC: 3..7 5..6 13..14 | n 3",
      "zO: 13..14 | n 5",
      "gg: 13..14 | n 1",
      "<F2>: 9..11 13..14 | n 1",
    }
  )
  -- A key after `z` that is no fold command leaves the folds alone; and
  -- a fold a fold key closed, open for a visit, was not opened by hand:
  -- closed again behind the cursor, it is closed still when the text
  -- changes.
  for _, key in ipairs({ "zz", "zv" }) do
    fresh()
    check(
      key
        .. " while a visit has open a fold that a fold key closed: closed still behind the cursor and when the text changes",
      typed("/vim<CR>", "n", "zc", "gg", "n", "n", key, "gg", "x"),
      {
        "/vim<CR>: 13..14 | n 5",
        "n: 13..14 | n 10",
        "zc: 9..11 13..14 | n 9",
        "gg: 9..11 13..14 | n 1",
        "n: 9..11 13..14 | n 5",
        "n: 13..14 | n 10",
        key .. ": 13..14 | n 10",
        "gg: 9..11 13..14 | n 1",
        "x: 9..11 13..14 | n 1",
      }
    )
  end
  fresh()
  check(
    "zv on a closed fold with no match opens it, and it stays open",
    typed("/vim<CR>", "13G", "zv", "gg", "x", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "13G: 13..14 | n 13",
      "zv:  | n 13",
      "gg:  | n 1",
      "x:  | n 1",
      "<F2>: 3..7 5..6 9..11 | n 1",
    }
  )
  fresh()
  check(
    "zx closes every fold but the cursor's: those the search had open stay closed, and all are closed at the end",
    typed("/vim<CR>", "zx", "gg", "x", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "zx: 9..11 13..14 | n 5",
      "gg: 9..11 13..14 | n 1",
      "x: 9..11 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  fresh()
  check(
    "zi, folding switched off and on again while a search is highlighted: unfolded as before, and as it was at the end",
    typed("/vim<CR>", "zi", "zi", "<F2>", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      -- (the folds as they are kept, to show again: none is touched)
      "zi: 13..14 | n 5",
      "zi: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh({ keys = { close = false } })
  check(
    "zc where it is Vim's own, the plugin's key not mapped: closed still when the text changes; closed at the end",
    typed("/vim<CR>", "n", "zc", "gg", "x", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      -- (Vim's key leaves the cursor on its line in the closed fold)
      "zc: 9..11 13..14 | n 10",
      "gg: 9..11 13..14 | n 1",
      "x: 9..11 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )

  -- from Visual mode: the selection stands, from where it began to the match
  fresh()
  check("a search from Visual mode: unfolded, and the selection still from where it began", {
    typed("v", "/vim<CR>"),
    session.lua("return vim.fn.getpos('v')[2] .. ' to ' .. vim.fn.line('.')"),
    typed("<Esc>", "<F2>", "gg"),
  }, {
    { "v: " .. all .. " | v 1", "/vim<CR>: 13..14 | v 5" },
    "1 to 5",
    { "<Esc>: 13..14 | n 5", "<F2>: 9..11 13..14 | n 5", "gg: " .. all .. " | n 1" },
  })
  -- (with the visit switched off the cursor's fold has nobody to close it)
  fresh({ search = { visit = false } })
  check("ended with the visit switched off: the cursor's fold stays open", typed("/vim<CR>", "<F2>", "gg"), {
    "/vim<CR>: 13..14 | n 5",
    "<F2>: 9..11 13..14 | n 5",
    "gg: 9..11 13..14 | n 1",
  })

  -- what does not unfold
  fresh()
  session.lua("vim.o.hlsearch = false")
  check(
    "without 'hlsearch' nothing is highlighted: the fold landed in only, for the visit",
    typed("/vim<CR>", "n", "gg"),
    {
      "/vim<CR>: 9..11 13..14 | n 5",
      "n: 3..7 5..6 13..14 | n 10",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh()
  check(
    "'hlsearch' switched off while a search is highlighted: as at its end; switched on again: unfolded again",
    typed("/vim<CR>", ":set nohlsearch<CR>", "gg", ":set hlsearch<CR>", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      ":set nohlsearch<CR>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
      ":set hlsearch<CR>: 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  fresh({ search = { unfold = false } })
  check("switched off: the fold landed in only, for the visit", typed("/vim<CR>", "n", "<F2>", "gg"), {
    "/vim<CR>: 9..11 13..14 | n 5",
    "n: 3..7 5..6 13..14 | n 10",
    "<F2>: 3..7 5..6 13..14 | n 10",
    "gg: " .. all .. " | n 1",
  })
  fresh()
  local before_off = typed("/vim<CR>")
  session.lua("require('crease').setup({ persist = { enabled = false }, search = { unfold = false } })")
  check("switched off while a search is highlighted: folded as it was, the cursor's fold the visit's", {
    before_off,
    session.lua("return Closed()"),
    typed("gg"),
  }, { { "/vim<CR>: 13..14 | n 5" }, "9..11 13..14", { "gg: " .. all .. " | n 1" } })

  -- two windows: the one searched in; the other when it is gone to
  fresh()
  session.lua("vim.cmd('split'); vim.cmd('normal! zM'); vim.cmd('wincmd p')")
  local other = session.lua("return vim.fn.win_getid(vim.fn.winnr('#'))")
  local first = session.lua("return vim.api.nvim_get_current_win()")
  check(
    "two windows on the buffer: unfolded where the cursor is, the other when gone to; both as they were at the end",
    {
      typed("/vim<CR>")[1],
      session.lua("return Closed(...)", other),
      typed("<C-w>p")[1],
      typed("gg", "<F2>")[2],
      -- (the first window, its cursor on the match still: that fold the visit's)
      session.lua("return Closed(...)", first),
    },
    {
      "/vim<CR>: 13..14 | n 5",
      all,
      "<C-w>p: 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
      "9..11 13..14",
    }
  )
  session.lua("vim.cmd('silent only')")
  -- (a window split off while a search is highlighted has the folds of
  -- the one it came from, open as they are: they are the search's there
  -- too)
  fresh()
  typed("/vim<CR>")
  session.lua("vim.cmd('split')")
  local came_from = session.lua("return vim.fn.win_getid(vim.fn.winnr('#'))")
  check(
    "a window split off while a search is highlighted: unfolded as the one it came from; each as it was at the end, the cursor's fold the visit's",
    {
      typed("<Ignore>", "<F2>"),
      session.lua("return Closed(...)", came_from),
      typed("gg", "<C-w>p", "gg"),
    },
    {
      { "<Ignore>: 13..14 | n 5", "<F2>: 9..11 13..14 | n 5" },
      "9..11 13..14",
      { "gg: " .. all .. " | n 1", "<C-w>p: 9..11 13..14 | n 5", "gg: " .. all .. " | n 1" },
    }
  )
  session.lua("vim.cmd('silent only')")
  -- (another buffer in the window, and the first one back: Vim brings
  -- its folds back as they were left)
  fresh()
  check(
    "another buffer in the window while a search is highlighted, and back: unfolded still, and as it was at the end",
    typed("/vim<CR>", "gg", ":enew<CR>", ":buffer #<CR>", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "gg: 13..14 | n 1",
      ":enew<CR>:  | n 1",
      ":buffer #<CR>: 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  -- (the cursor in an unfolded fold when the buffer leaves: closed with
  -- the others then, and the cursor's again at the end when it is back)
  fresh()
  check(
    "the same with the cursor in a fold when the buffer leaves: unfolded when it is back, the cursor's fold the visit's at the end",
    typed("/vim<CR>", ":enew<CR>", ":buffer #<CR>", "<F2>", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      ":enew<CR>:  | n 1",
      ":buffer #<CR>: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh()
  check(
    "the search ended while another buffer is in the window: as it was when the first one is back",
    typed("/vim<CR>", "gg", ":enew<CR>", "<F2>", ":buffer #<CR>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "gg: 13..14 | n 1",
      ":enew<CR>:  | n 1",
      "<F2>:  | n 1",
      ":buffer #<CR>: " .. all .. " | n 1",
    }
  )
  -- (the cursor gone to a window on another buffer: the buffer left is in
  -- its window still, and unfolded still)
  fresh()
  typed("/vim<CR>", "gg")
  local searched = session.lua("return vim.api.nvim_get_current_win()")
  session.lua("vim.cmd('new')")
  check(
    "the cursor gone to a window on another buffer while a search is highlighted: the window left is unfolded still; as it was at the end",
    {
      typed("<Ignore>")[1],
      session.lua("return Closed(...)", searched),
      typed("<C-w>p", "<C-w>p", "<F2>"),
      session.lua("return Closed(...)", searched),
    },
    {
      "<Ignore>:  | n 1",
      "13..14",
      { "<C-w>p: 13..14 | n 1", "<C-w>p:  | n 1", "<F2>:  | n 1" },
      all,
    }
  )
  session.lua("vim.cmd('silent only')")
  -- (Two windows on the buffer, and another buffer in one of them. The
  -- buffer is in a window still, and Vim keeps nothing of its folds for
  -- the one it left: back in it, every fold is open, with a search or
  -- with none. The search leaves it no other.)
  local function away_and_back(search)
    fresh()
    if search then
      typed("/vim<CR>", "gg")
    end
    session.lua("vim.cmd('split')")
    local beside_it = session.lua("return vim.fn.win_getid(vim.fn.winnr('#'))")
    local seen =
      { typed("<Ignore>", ":enew<CR>", ":buffer #<CR>", "<F2>"), session.lua("return Closed(...)", beside_it) }
    session.lua("vim.cmd('silent only')")
    return seen
  end
  local without = away_and_back(false)
  check(
    "two windows on the buffer, another buffer in one of them while a search is highlighted, and back: at the end both as with no search",
    { without, away_and_back(true) },
    {
      {
        {
          "<Ignore>: " .. all .. " | n 1",
          ":enew<CR>:  | n 1",
          ":buffer #<CR>:  | n 1",
          "<F2>:  | n 1",
        },
        all,
      },
      { { "<Ignore>: 13..14 | n 1", ":enew<CR>:  | n 1", ":buffer #<CR>:  | n 1", "<F2>:  | n 1" }, all },
    }
  )
  -- (an option that says what matches, set while a search is highlighted)
  fresh()
  session.lua("vim.o.ignorecase = false")
  check(
    "'ignorecase' set while a search is highlighted: the folds of the matches there are then",
    typed("/vim<CR>", ":set ignorecase<CR>", ":set noignorecase<CR>", "<F2>", "gg"),
    {
      "/vim<CR>: 9..11 13..14 | n 5",
      ":set ignorecase<CR>: 13..14 | n 5",
      ":set noignorecase<CR>: 9..11 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh()
  check(
    "'smartcase' set while a search with a capital is highlighted: the same",
    typed("/Vim<CR>", "gg", ":set smartcase<CR>", ":set nosmartcase<CR>", "<F2>"),
    {
      "/Vim<CR>: 13..14 | n 5",
      "gg: 13..14 | n 1",
      ":set smartcase<CR>: 3..7 5..6 13..14 | n 1",
      ":set nosmartcase<CR>: 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )

  -- Other ways a search is made. From the command-line window: unfolded
  -- when it is carried out, nothing while its line is edited there.
  fresh()
  session.typed("q/")
  session.typed("ivim<Esc>")
  local first = session.lua("return vim.fn.win_getid(vim.fn.winnr('#'))")
  check(
    "a search from the command-line window: unfolded when it is carried out, and not while its line is written there",
    {
      session.lua("return Closed(...)", first),
      typed("<CR>", "<F2>", "gg"),
    },
    {
      all,
      { "<CR>: 13..14 | n 5", "<F2>: 9..11 13..14 | n 5", "gg: " .. all .. " | n 1" },
    }
  )
  -- (an operator's: carried out, its pattern is highlighted as any)
  check("a search an operator was given: unfolded once the operator is done", {
    typed("y/vim<CR>", "<F2>"),
    session.lua("return vim.fn.getreg('\"'):find('fn one', 1, true) ~= nil"),
  }, { { "y/vim<CR>: 13..14 | n 1", "<F2>: " .. all .. " | n 1" }, true })
  -- (in what a register plays back: unfolded when it has been played)
  check(
    "a search in a recording played back: unfolded when it is over",
    typed("qa/vim<CR>q", "<F2>", "gg", "@a", "<F2>", "gg"),
    {
      "qa/vim<CR>q: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
      "@a: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  -- (the pattern a substitution leaves highlighted is unfolded as any:
  -- what Vim lights. The line changed was in a closed fold then: its
  -- folds are the search's, and closed at the end.)
  check(
    "the pattern a substitution leaves highlighted: its matches unfolded",
    typed(":10s/Vim/vim/<CR>", "<F2>", "gg"),
    {
      -- (the cursor on the line of the fold that was closed round it)
      ":10s/Vim/vim/<CR>: 13..14 | n 9",
      "<F2>: 3..7 5..6 13..14 | n 9",
      "gg: " .. all .. " | n 1",
    }
  )
  -- (the keys that search for the word under the cursor, and those that
  -- go to where it is declared: Vim's own, none mapped)
  fresh()
  check(
    "# on a word, g* and g#: unfolded as for a search typed",
    typed("G$", "#", "<F2>", "gg", "G$", "g*", "g#", "<F2>", "gg"),
    {
      "G$: " .. all .. " | n 15",
      "#: 13..14 | n 10",
      "<F2>: 3..7 5..6 13..14 | n 10",
      "gg: " .. all .. " | n 1",
      "G$: " .. all .. " | n 15",
      "g*: 13..14 | n 5",
      "g#: 13..14 | n 15",
      "<F2>: " .. all .. " | n 15",
      "gg: " .. all .. " | n 1",
    }
  )
  check("gd and gD on a word: the same", typed("G$", "gd", "<F2>", "gg", "G$", "gD", "<F2>", "gg"), {
    "G$: " .. all .. " | n 15",
    "gd: 13..14 | n 5",
    "<F2>: 9..11 13..14 | n 5",
    "gg: " .. all .. " | n 1",
    "G$: " .. all .. " | n 15",
    "gD: 13..14 | n 5",
    "<F2>: 9..11 13..14 | n 5",
    "gg: " .. all .. " | n 1",
  })
  -- (to a match in a fold a fold key closed, by a key that selects it;
  -- and to a misspelled word in a fold with no match: each fold open
  -- while the cursor is in it, as for a visit)
  fresh()
  check(
    "gn to a match in a fold closed by a fold key: open while the selection is in it, closed behind the cursor",
    typed("/vim<CR>", "zc", "gg", "gn", "<Esc>", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      "zc: 5..6 13..14 | n 5",
      "gg: 5..6 13..14 | n 1",
      "gn: 13..14 | v 5",
      "<Esc>: 13..14 | n 5",
      "gg: 5..6 13..14 | n 1",
    }
  )
  local misspelt = session.lua("return vim.deepcopy(Lines)")
  misspelt[13] = "    wrold"
  fresh({}, misspelt)
  session.lua("vim.wo.spell, vim.bo.spelllang = true, 'en'")
  check(
    "]s to a misspelled word in a closed fold with no match, a search highlighted: open while the cursor is there",
    typed("/vim<CR>", "12G$", "]s", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      "12G$: 13..14 | n 12",
      "]s:  | n 13",
      "gg: 13..14 | n 1",
    }
  )
  session.lua("vim.wo.spell = false")

  -- what counts as closed while it is highlighted: for what is kept of the file
  session.typed("<Esc>")
  session.lua("Fresh({ persist = { enabled = true, dir = vim.fn.getcwd() .. '/kept' } })")
  typed("/vim<CR>", "G")
  session.lua("vim.cmd('silent write')")
  local kept = session.lua([[
    local out = {}
    for _, f in ipairs(vim.json.decode(table.concat(vim.fn.readfile(vim.fn.glob(vim.fn.getcwd() .. "/kept/*.json")), ""))) do
      out[#out + 1] = f.start .. ".." .. f.stop
    end
    table.sort(out, function(a, b)
      return tonumber(a:match("^%d+")) < tonumber(b:match("^%d+"))
    end)
    return table.concat(out, " ")
  ]])
  check("a write while it is highlighted keeps the unfolded folds as closed", kept, all)
  typed("<F2>")

  -- a file its syntax tree folds, and one a server folds (the stand-in)
  fresh({}, {
    "local function one()",
    "  local vim_here = 1",
    "end",
    "local function two()",
    "  return 2",
    "end",
    "local vim_last = 3",
  }, "tree.lua")
  check("a file its syntax tree folds: the same", {
    session.lua("return Closed() .. ' ' .. require('crease.expr').source(0)"),
    typed("/vim_<CR>", "G", "<F2>"),
  }, {
    "1..3 4..6 treesitter",
    -- (begun on the closed fold's own line, Vim's search goes past the fold)
    { "/vim_<CR>: 4..6 | n 7", "G: 4..6 | n 7", "<F2>: 1..3 4..6 | n 7" },
  })
  session.typed("<Esc>")
  session.lua([[
    vim.cmd("silent only | silent %bwipeout!")
    vim.cmd("nohlsearch")
    require("crease").setup({ persist = { enabled = false } })
    local standin = dofile(Here .. "/server.lua")
    Server = Server or standin.new()
    Server.ranges = standin.ranges({ { 1, 5 }, { 3, 4 }, { 7, 9 } })
    vim.fn.writefile({ "top", "fn one {", "  a", "  if x {", "    vim here", "  }", "}", "fn two {", "  b", "  c", "}", "vim" }, "served.txt")
    vim.cmd.edit("served.txt")
    Server.attach(vim.api.nvim_get_current_buf())
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    vim.cmd("normal! zM")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
  ]])
  check("a file a server folds: the same", {
    session.lua("return Closed()"),
    typed("/vim<CR>", "G", "<F2>"),
  }, {
    "2..7 4..6 8..11",
    { "/vim<CR>: 8..11 | n 5", "G: 8..11 | n 12", "<F2>: 2..7 4..6 8..11 | n 12" },
  })

  -- While it is typed: what Vim lights as the command line stands is
  -- unfolded, at each key; given up, the window is as it was; carried
  -- out, nothing changes.
  fresh()
  check(
    "a search being typed: the folds that hide a match of what is typed so far are open, at each key; given up: as it was",
    typed("/i", "n", "<BS>", "<BS>", "g", "<Esc>"),
    {
      "/i: 13..14 | c 4",
      "n: 5..6 9..11 13..14 | c 4",
      "<BS>: 13..14 | c 4",
      "<BS>: " .. all .. " | c 1",
      "g: 3..7 5..6 9..11 | c 14",
      "<Esc>: " .. all .. " | n 1",
    }
  )
  check("given up with CTRL-C: as it was", typed("/vim", "<C-c>"), {
    "/vim: 13..14 | c 5",
    "<C-c>: " .. all .. " | n 1",
  })
  check("carried out, the folds are as they were typed open; ended, as it was", typed("/vim", "<CR>", "G", "<F2>"), {
    "/vim: 13..14 | c 5",
    "<CR>: 13..14 | n 5",
    "G: 13..14 | n 15",
    "<F2>: " .. all .. " | n 15",
  })
  fresh()
  -- (a search after a `;` is looked for from where the one before it is
  -- found, and that one from where the search began: not from where the
  -- cursor is shown meanwhile, which is at the last one's match)
  session.lua("vim.o.wrapscan = false")
  check(
    "a search after a ;, the first found only above where the cursor is shown: what is unfolded is the second's",
    typed("/a one/;/Vim t", "<Esc>"),
    {
      "/a one/;/Vim t: 3..7 5..6 13..14 | c 10",
      "<Esc>: " .. all .. " | n 1",
    }
  )
  session.lua("vim.o.wrapscan = true")
  check("what follows the pattern is not of it: an offset; and a search backwards", {
    typed("/vim/e", "<Esc>"),
    typed("?the", "<Esc>"),
  }, {
    { "/vim/e: 13..14 | c 5", "<Esc>: " .. all .. " | n 1" },
    { "?the: 3..7 5..6 13..14 | c 10", "<Esc>: " .. all .. " | n 1" },
  })
  check(
    "a pattern on no line, one that is none, and one Vim lights nothing for (it ends in a bar): nothing is unfolded",
    {
      typed("/zzz", "<Esc>"),
      typed("/vim\\(", "<Esc>"),
      typed("/vim\\|", "<Esc>"),
    },
    {
      { "/zzz: " .. all .. " | c 1", "<Esc>: " .. all .. " | n 1" },
      { "/vim\\(: " .. all .. " | c 1", "<Esc>: " .. all .. " | n 1" },
      { "/vim\\|: " .. all .. " | c 1", "<Esc>: " .. all .. " | n 1" },
    }
  )
  -- (begun with the cursor on a closed fold's line and given up: that
  -- fold is closed again too. The cursor is back where it was, on no
  -- match: its fold is no fold to keep open.)
  fresh()
  check(
    "a search typed from a closed fold's line and given up: that fold is closed again",
    typed("3G", "/one", "<Esc>"),
    {
      "3G: " .. all .. " | n 3",
      "/one: 5..6 9..11 13..14 | c 3",
      "<Esc>: " .. all .. " | n 3",
    }
  )
  -- (begun over a search that is highlighted and given up with nothing
  -- typed: nothing was put back for it, and the end of the search that
  -- is highlighted still is as any end)
  fresh()
  check(
    "a search begun over a highlighted one and given up with nothing typed: at the end the cursor's fold is the visit's all the same",
    typed("/vim<CR>", "/", "<Esc>", "<F2>", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      "/: 13..14 | c 5",
      "<Esc>: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh()
  -- (typed over a search that is highlighted; and with no pattern
  -- before the separator, which is the last one)
  check(
    "typed while another search is highlighted: what is typed; given up, the other search's folds again",
    typed("/vim<CR>", "/", "in", "<Esc>", "<F2>", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      "/: 13..14 | c 5",
      "in: 5..6 9..11 13..14 | c 4",
      "<Esc>: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  check("no pattern before the separator is the last pattern", typed("//", "<Esc>"), {
    "//: 13..14 | c 5",
    "<Esc>: " .. all .. " | n 1",
  })
  -- (begun in the middle of the file: the matches above the cursor too;
  -- and a match that goes on over lines, to its last line)
  fresh()
  session.lua("vim.api.nvim_win_set_cursor(0, { 8, 0 })")
  check(
    "typed from the middle of the file: the folds above that hide a match are open as those below",
    typed("/vim", "<Esc>"),
    {
      "/vim: 13..14 | c 10",
      "<Esc>: " .. all .. " | n 8",
    }
  )
  session.lua("vim.api.nvim_win_set_cursor(0, { 1, 0 })")
  check(
    "a match over two lines being typed, its second in a closed fold: that fold is open",
    typed("/fn two\\n    d", "<Esc>"),
    {
      -- (the cursor at the match's end, as Vim leaves it meanwhile)
      "/fn two\\n    d: 3..7 5..6 13..14 | c 9",
      "<Esc>: " .. all .. " | n 1",
    }
  )
  -- (a pattern Vim cannot search for in the time a key may take: the
  -- lines found before it gave up are not all of them, and nothing is
  -- unfolded for a part)
  -- (with the engine that tries every way: a run of letters that is to
  -- end the line, on a line where another letter follows it)
  fresh({}, { "top", "fn one", "    aa", "    c", "fn two", "    " .. ("a"):rep(34) .. "b", "    d" })
  check(
    "a pattern that takes too long on a later line: nothing is unfolded for the lines found before it",
    typed("/\\%#=1\\(a\\+\\)\\+$", "<Esc>"),
    {
      "/\\%#=1\\(a\\+\\)\\+$: 3..4 6..7 | c 3",
      "<Esc>: 3..4 6..7 | n 1",
    }
  )
  fresh()
  -- what is not unfolded as it is typed
  session.lua("vim.o.incsearch = false")
  check(
    "without 'incsearch' Vim shows nothing of a search being typed: unfolded when it is carried out",
    typed("/vim", "<CR>", "<F2>", "gg"),
    {
      "/vim: " .. all .. " | c 1",
      "<CR>: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  session.lua("vim.o.incsearch = true")
  fresh()
  session.lua("vim.o.hlsearch = false")
  check(
    "without 'hlsearch' nothing is unfolded as it is typed: the visit when it is carried out",
    typed("/vim", "<CR>", "gg"),
    {
      "/vim: " .. all .. " | c 5",
      "<CR>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh()
  check("the search an operator waits for: nothing is unfolded as it is typed", {
    typed("d", "/vim", "<Esc>"),
    session.lua("return vim.api.nvim_buf_line_count(0)"),
  }, { { "d: " .. all .. " | no 1", "/vim: " .. all .. " | c 5", "<Esc>: " .. all .. " | n 1" }, 15 })
  check("typed from Visual mode: unfolded, and the selection as the search leaves it", {
    typed("v", "/vim", "<CR>"),
    session.lua("return vim.fn.getpos('v')[2] .. ' to ' .. vim.fn.line('.')"),
    typed("<Esc>", "<F2>", "gg"),
  }, {
    { "v: " .. all .. " | v 1", "/vim: 13..14 | c 5", "<CR>: 13..14 | v 5" },
    "1 to 5",
    { "<Esc>: 13..14 | n 5", "<F2>: 9..11 13..14 | n 5", "gg: " .. all .. " | n 1" },
  })
  -- a pattern on more lines than the limit unfolds nothing, typed or
  -- carried out: it is the visit's
  fresh({ search = { limit = 2 } })
  check(
    "a pattern on more lines than `search.limit`: nothing unfolded as it is typed, and the visit when it is carried out",
    typed("/vim", "<CR>", "n", "<F2>", "gg"),
    {
      "/vim: " .. all .. " | c 5",
      "<CR>: 9..11 13..14 | n 5",
      "n: 3..7 5..6 13..14 | n 10",
      "<F2>: 3..7 5..6 13..14 | n 10",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh({ search = { limit = 0 } })
  check(
    "a limit of 0 is none: a pattern on most of the lines unfolds them, typed and carried out",
    typed("/e", "<CR>", "<F2>", "gg"),
    {
      "/e: 13..14 | c 2",
      "<CR>: 13..14 | n 2",
      "<F2>: " .. all .. " | n 2",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh({ search = { limit = 2 } })
  check(
    "one on no more lines than the limit is unfolded; and typed on to one on more, folded again",
    typed("/the", "<BS><BS>", "<Esc>"),
    {
      "/the: 3..7 5..6 13..14 | c 10",
      "<BS><BS>: " .. all .. " | c 8",
      "<Esc>: " .. all .. " | n 1",
    }
  )
  -- (typed on to one on more lines while the cursor is shown in a fold,
  -- and no visit to have that fold: it is closed with the others)
  fresh({ search = { limit = 2, visit = false } })
  check(
    "typed on to a pattern on more lines than the limit, the cursor shown in a fold, the visit off: folded again at that key; given up, as it was",
    typed("9G", "/the", "<BS><BS>", "<Esc>"),
    {
      "9G: " .. all .. " | n 9",
      "/the: 3..7 5..6 13..14 | c 10",
      -- (Vim looks again when the fold is closed, and from a closed fold
      -- a search goes on past its end)
      "<BS><BS>: " .. all .. " | c 12",
      "<Esc>: " .. all .. " | n 9",
    }
  )
  -- (the limit given anew while a pattern over it is highlighted)
  fresh({ search = { limit = 2 } })
  local over_it = sought("vim")
  session.lua("require('crease').setup({ persist = { enabled = false }, search = { limit = 0 } })")
  check(
    "the limit taken away while a pattern over it is highlighted: unfolded at the next idle moment",
    { over_it, typed("<Ignore>")[1], typed("<F2>")[1] },
    { "=vim: " .. all .. " | n 1", "<Ignore>: 13..14 | n 1", "<F2>: " .. all .. " | n 1" }
  )
  -- (carried out without having been unfolded as it was typed: the limit
  -- is held to there too, and a limit of 0 is none there too)
  fresh({ search = { limit = 2 } })
  session.lua("vim.o.incsearch = false")
  check(
    "a pattern on more lines than the limit, carried out with nothing typed under 'incsearch': the visit",
    typed("/vim<CR>", "gg", "<F2>"),
    {
      "/vim<CR>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  fresh({ search = { limit = 0 } })
  check("and with a limit of 0, unfolded", typed("/e<CR>", "<F2>"), {
    "/e<CR>: 13..14 | n 2",
    "<F2>: " .. all .. " | n 2",
  })
  session.lua("vim.o.incsearch = true")
  -- (the limit as it is where none is given: 1000 lines)
  local many = { "top" }
  for _ = 1, 1000 do
    many[#many + 1] = "    hit"
  end
  many[#many + 1] = "end"
  fresh({}, many)
  local within = sought("hit")
  table.insert(many, 2, "    hit")
  fresh({}, many)
  check(
    "no limit given: a pattern on 1000 lines is unfolded, one on 1001 is not",
    { within, sought("hit") },
    { "=hit:  | n 1", "=hit: 2..1002 | n 1" }
  )
  -- (a pattern on far more lines than the limit: its lines are not all
  -- asked for. They are asked for a stretch of the file at a time, the
  -- limit and one line long: 1000 of them in the first, the file's first
  -- line having none, and the second is the last.)
  for _ = 1, 2000 do
    table.insert(many, 2, "    hit")
  end
  fresh({}, many)
  session.lua([[
    local search = require("crease.search")
    Asked, Matched = 0, search.matched
    search.matched = function()
      Asked = Asked + 1
      return Matched()
    end
  ]])
  check(
    "a pattern on three times the limit: nothing unfolded, and its lines asked for no further than past the limit",
    { sought("hit"), session.lua("return Asked") },
    { "=hit: 2..3002 | n 1", 2001 }
  )
  -- (and none is asked for twice: a pattern on fewer lines than the
  -- limit, in a closed fold longer than a stretch, is unfolded)
  for l = 2, 3002 do
    many[l] = l % 4 == 0 and "    hit" or "    x"
  end
  fresh({}, many)
  session.lua("Asked = 0")
  check(
    "a pattern on fewer lines than the limit, all in one closed fold longer than the limit: unfolded, each line asked for once",
    { sought("hit"), session.lua("return Asked") },
    { "=hit:  | n 1", 750 }
  )
  session.lua("require('crease.search').matched = Matched")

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
      local unfolded = false
      for _, pattern in ipairs(patterns) do
        unfolded = make(pattern):find(": " .. whole .. " |", 1, true) == nil
      end
      typed("<F2>")
      local last = typed("gg")[1] .. " " .. session.lua("return Holders()")
      after[#after + 1] = (unfolded and last == "gg: " .. whole .. " | n 1 ") and "as it was"
        or (table.concat(patterns, ", ") .. ": " .. (unfolded and "" or "nothing unfolded, ") .. last)
    end
    return after
  end
  local as_it_was = {}
  for _ = 1, #sequences do
    as_it_was[#as_it_was + 1] = "as it was"
  end
  check(
    "one search after another through the chains, typed and carried out, then ended: as it was each time",
    through(function(pattern)
      return typed("/" .. pattern .. "<CR>")[1]
    end),
    as_it_was
  )
  check(
    "the same by no search motion, and a jump to a match before the end: unfolded each time, and as it was after",
    through(function(pattern)
      local seen = sought(pattern)
      typed("n")
      return seen
    end),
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
  session.lua([[
    Server.ranges = Moved(1)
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
      "7..9 " .. three1 .. " | n 2 ",
      { "<F2>: 3..15 4..13 4..6 7..13 7..11 7..9 12..13 16..18 " .. three1 .. " | n 2" },
      "",
    }
  )
  -- (the answer is seen to be in: it has the second chain no more, and
  -- the fold round that is closed still, alone)
  chain()
  typed("/vim<CR>")
  session.lua([[
    Server.ranges =
      dofile(Here .. "/server.lua").ranges({ { 1, 12 }, { 2, 3 }, { 4, 8 }, { 5, 6 }, { 9, 10 }, { 14, 15 }, { 17, 22 } })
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
    Server.ranges = dofile(Here .. "/server.lua").ranges({
      { 1, 13 },
      { 2, 4 },
      { 5, 9 },
      { 6, 7 },
      { 10, 11 },
      { 15, 16 },
      { 18, 23 },
      { 19, 20 },
      { 21, 22 },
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
      "7..9 " .. three1 .. " | n 5 ",
      {
        "<F2>: 7..9 16..18 " .. three1 .. " | n 5",
        "gg: 6..13 16..18 " .. three1 .. " | n 1",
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
      dofile(Here .. "/server.lua").ranges({ { 1, 12 }, { 2, 3 }, { 5, 6 }, { 14, 15 }, { 17, 22 }, { 18, 19 }, { 20, 21 } })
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
      dofile(Here .. "/server.lua").ranges({ { 1, 12 }, { 2, 3 }, { 5, 6 }, { 14, 15 }, { 17, 22 }, { 18, 19 }, { 20, 21 } })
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
      dofile(Here .. "/server.lua").ranges({ { 1, 12 }, { 2, 3 }, { 4, 8 }, { 5, 6 }, { 9, 10 }, { 14, 15 }, { 17, 22 } })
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

  -- a file its syntax tree folds, changed while a search is highlighted:
  -- its regions are read again
  fresh({}, {
    "local function one()",
    "  local vim_here = 1",
    "end",
    "local function two()",
    "  return 2",
    "end",
    "local vim_last = 3",
  }, "tree.lua")
  typed("/vim_<CR>")
  session.lua("vim.api.nvim_buf_set_lines(0, 4, 5, false, { '  return 2 + 2', '  -- more' })")
  check("a file its syntax tree folds, changed while a search is highlighted and read again: the same", {
    session.lua("vim.wait(400, function() return false end); return Seen()"),
    typed("<F2>"),
  }, { "4..7 | n 8", { "<F2>: 1..3 4..7 | n 8" } })

  session.typed("<Esc>")
  session.forget()
  session.stop()
end)
