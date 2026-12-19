-- A search's matches unfolded: while its matches are highlighted every
-- closed fold that hides one is open and the others stay closed; when
-- the highlighting ends the window is as it was, but for the folds the
-- cursor is in, which close as it leaves them. Keys are typed into a
-- session of its own; the folds are read as Vim has them.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check
  local with = dofile(here .. "/helpers/unfold_session.lua").open(lib, here)
  local session, typed, fresh, sought = with.session, with.typed, with.fresh, with.sought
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

  -- a buffer written anew is no edit of a fold whose lines read as they
  -- did: by a filter, by a formatter that sets every line, or by one edit
  -- of the whole text. (Each takes away the marks of what the search has
  -- open: they are set again where the lines read the same.)
  fresh()
  check(
    "the buffer filtered while a search is highlighted, its text as it was: the folds are closed again at the end",
    typed("/vim<CR>", ":silent %!cat<CR>", "<F2>"),
    { "/vim<CR>: 13..14 | n 5", ":silent %!cat<CR>: 13..14 | n 1", "<F2>: " .. all .. " | n 1" }
  )
  local function anew(how)
    fresh()
    typed("/vim<CR>", "gg")
    session.lua(how)
    return typed("<F2>")[1]
  end
  check("every line set at once; the whole text handed over as one edit: closed again at the end too", {
    anew("vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.api.nvim_buf_get_lines(0, 0, -1, false))"),
    anew([[
      local buf = vim.api.nvim_get_current_buf()
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      local whole = { start = { line = 0, character = 0 }, ["end"] = { line = #lines, character = 0 } }
      vim.lsp.util.apply_text_edits({ { range = whole, newText = table.concat(lines, "\n") .. "\n" } }, buf, "utf-8")
    ]]),
  }, { "<F2>: " .. all .. " | n 1", "<F2>: " .. all .. " | n 1" })
  -- (the folds the cursor is in when the highlighting ends are the visit's
  -- from there: read as it takes them up, and closed when the cursor
  -- leaves them though the buffer was written anew meanwhile)
  fresh()
  check(
    "the search ended with the cursor in its folds, the buffer filtered: they are closed as the cursor leaves them",
    typed("/vim<CR>", "<F2>", ":silent %!cat<CR>"),
    { "/vim<CR>: 13..14 | n 5", "<F2>: 9..11 13..14 | n 5", ":silent %!cat<CR>: " .. all .. " | n 1" }
  )
  -- (after a fold key the folds are noted afresh: those are read too)
  fresh()
  check(
    "filtered after a fold key opened a fold with no match: the search's folds are closed again at the end",
    typed("/vim<CR>", "13G", "zo", "gg", ":silent %!cat<CR>", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "13G: 13..14 | n 13",
      "zo:  | n 13",
      "gg:  | n 1",
      ":silent %!cat<CR>:  | n 1",
      "<F2>: 3..7 5..6 9..11 | n 1",
    }
  )
  -- (and a fold a key closed while the search is highlighted is closed
  -- still after it)
  fresh()
  check(
    "filtered after a fold key closed one of the search's folds: that one is closed still, and all are at the end",
    typed("/vim<CR>", "n", "zc", "gg", ":silent %!cat<CR>", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "zc: 9..11 13..14 | n 9",
      "gg: 9..11 13..14 | n 1",
      ":silent %!cat<CR>: 9..11 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  fresh()
  typed("/vim<CR>", "gg")
  session.lua([[
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    lines[10] = "    Vim there, and more"
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  ]])
  check("written anew with a line of one fold changed: that fold stays open, as one edited in", typed("<F2>"), {
    "<F2>: 3..7 5..6 13..14 | n 1",
  })
  -- (a fold given up at one change is not looked at again at the next:
  -- written anew twice in one go, as two edits at a save are)
  fresh()
  typed("/vim<CR>", "gg")
  session.lua([[
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    lines[10] = "    Vim there, and more"
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  ]])
  check("written anew twice in one go, a line of one fold changed: the same, and no error is kept", {
    typed("<F2>")[1],
    session.lua("return vim.tbl_count(require('crease.guard').errors)"),
  }, { "<F2>: 3..7 5..6 13..14 | n 1", 0 })
  -- (lines that went are not lines written anew: a fold deleted, with one
  -- that reads the same come into its place, is not taken for that one,
  -- which was open before the search and is left open)
  fresh({}, { "top", "fn a", "    vim x", "    y", "fn a", "    vim x", "    y", "end" }, "twice.txt")
  session.lua("vim.cmd('6foldopen')")
  typed("/vim<CR>", "gg")
  session.lua("vim.api.nvim_buf_set_lines(0, 2, 5, false, {})")
  check("a fold of the search's deleted, its like below come into its place: that one is left open", typed("<F2>"), {
    "<F2>:  | n 1",
  })

  -- the file read again by hand while its search is highlighted, and a tab
  -- page split off it: each window is folded as it was when the
  -- highlighting ends
  fresh()
  check(
    "the file read again by hand while a search is highlighted: folded as it was at the end",
    typed("/vim<CR>", ":silent edit!<CR>", "<F2>", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      ":silent edit!<CR>: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh()
  check(
    "a tab page split off while a search is highlighted: each of the two is folded as it was at the end",
    typed("/vim<CR>", ":tab split<CR>", "<F2>", "gg", "gt", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      ":tab split<CR>: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
      "gt: 9..11 13..14 | n 5",
      "gg: " .. all .. " | n 1",
    }
  )
  session.typed(":silent tabonly<CR>")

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

  -- (a fold the search has open, closed by a command that is no key with
  -- the cursor in it: closed since, it is closed still at the end, and is
  -- none of the folds held open for the visit)
  fresh()
  check(
    "a fold of the search closed by a command with the cursor in it: closed still when the highlighting ends",
    typed("/vim<CR>", ":5foldclose<CR>", "<F2>"),
    {
      "/vim<CR>: 13..14 | n 5",
      ":5foldclose<CR>: 5..6 13..14 | n 5",
      "<F2>: 5..6 9..11 13..14 | n 5",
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
  -- (and no fold a command closed is taken for closed by hand at such a
  -- key: it is opened for its match when the text changes, as before)
  fresh()
  typed("/vim<CR>", "gg")
  session.lua("vim.cmd('9foldclose')")
  check(
    "zz after a command closed a fold of the search: not closed by hand, and opened again when the text changes",
    typed("zz", "x"),
    { "zz: 9..11 13..14 | n 1", "x: 13..14 | n 1" }
  )
  -- (a mapping of `n` that ends in `zv`, as some have it: into a fold a
  -- fold key closed it is the visit's all the same)
  fresh()
  session.lua("vim.keymap.set('n', 'n', \"'Nn'[v:searchforward].'zv'\", { expr = true })")
  check(
    "n mapped to end in zv, into a fold that a fold key closed: open while the cursor is there, closed behind it and when the text changes",
    typed("/vim<CR>", "n", "zc", "gg", "n", "n", "gg", "x"),
    {
      "/vim<CR>: 13..14 | n 5",
      "n: 13..14 | n 10",
      "zc: 9..11 13..14 | n 9",
      "gg: 9..11 13..14 | n 1",
      "n: 9..11 13..14 | n 5",
      "n: 13..14 | n 10",
      "gg: 9..11 13..14 | n 1",
      "x: 9..11 13..14 | n 1",
    }
  )
  session.lua("vim.keymap.del('n', 'n')")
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
  -- (the window left for another and read from there: its folds are
  -- closed as the cursor leaves the buffer, and opened again at once)
  fresh()
  typed("/vim<CR>", "gg")
  searched = session.lua("return vim.api.nvim_get_current_win()")
  session.lua("vim.cmd('new')")
  check(
    "the window gone back to and left again: unfolded still, seen from the other",
    { typed("<C-w>p", "<C-w>p"), session.lua("return Closed(...)", searched) },
    { { "<C-w>p: 13..14 | n 1", "<C-w>p:  | n 1" }, "13..14" }
  )
  -- (another buffer in the window and the window left, in one command:
  -- no idle moment comes between the two)
  check(
    "another buffer in the window and the window left in one command: the first buffer is unfolded when it is back, and as it was at the end",
    typed("<C-w>p", ":bnext | wincmd p<CR>", ":wincmd p | buffer #<CR>", "<F2>"),
    {
      "<C-w>p: 13..14 | n 1",
      ":bnext | wincmd p<CR>:  | n 1",
      ":wincmd p | buffer #<CR>: 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  session.lua("vim.cmd('silent only')")
  -- (A window closed while a search has its folds open, and its buffer
  -- shown afterwards in a window that never showed it, the highlighting
  -- ended meanwhile. Vim keeps a closing window's folds for its buffer
  -- and brings them back with it: the search's are put back as the
  -- window closes. Beside it the same with no search.)
  local function closed_and_shown(search)
    fresh()
    session.lua("vim.cmd('new')")
    local seen = typed("<C-w>p", search and "/vim<CR>" or "5G", ":quit<CR>", "<F2>", ":buffer unfold.txt<CR>")
    session.lua("vim.cmd('silent only')")
    return { seen[1], seen[3], seen[5] }
  end
  check(
    "a window closed while a search is highlighted, its buffer shown afterwards in a window new to it: as with no search",
    { closed_and_shown(false), closed_and_shown(true) },
    {
      { "<C-w>p: " .. all .. " | n 1", ":quit<CR>:  | n 1", ":buffer unfold.txt<CR>: " .. all .. " | n 3" },
      { "<C-w>p: " .. all .. " | n 1", ":quit<CR>:  | n 1", ":buffer unfold.txt<CR>: " .. all .. " | n 3" },
    }
  )
  -- (closed by a call, from another window: the cursor leaves nothing)
  fresh()
  typed("/vim<CR>")
  searched = session.lua("return vim.api.nvim_get_current_win()")
  session.lua("vim.cmd('new')")
  session.lua("vim.api.nvim_win_close(..., false)", searched)
  check(
    "a window closed by a call from another, while a search has its folds open: its buffer comes back folded as it was",
    typed("<F2>", ":buffer unfold.txt<CR>"),
    { "<F2>:  | n 1", ":buffer unfold.txt<CR>: " .. all .. " | n 3" }
  )
  session.lua("vim.cmd('silent only')")
  -- (a window split off by a call, which says so before the window it
  -- is made from is left; and one split off after a fold key)
  fresh()
  typed("/vim<CR>", "gg")
  searched = session.lua("return vim.api.nvim_get_current_win()")
  session.lua("vim.api.nvim_open_win(0, true, { split = 'below' })")
  check(
    "a window split off by a call, not a command: unfolded as the one it came from, both as they were at the end",
    { typed("<Ignore>", "<F2>"), session.lua("return Closed(...)", searched) },
    { { "<Ignore>: 13..14 | n 1", "<F2>: " .. all .. " | n 1" }, all }
  )
  session.lua("vim.cmd('silent only')")
  fresh()
  typed("/vim<CR>", "n", "zc", "gg")
  session.lua("vim.cmd('split')")
  check(
    "a window split off after a fold key closed a fold of the search: closed there too when the text changes",
    typed("<Ignore>", "x", "<F2>"),
    {
      "<Ignore>: 9..11 13..14 | n 1",
      "x: 9..11 13..14 | n 1",
      "<F2>: " .. all .. " | n 1",
    }
  )
  session.lua("vim.cmd('silent only')")
  -- (Two windows on the buffer, and another buffer in one of them. Back
  -- in it the buffer is folded as it was: with a search highlighted, the
  -- folds of its matches open while it is, and at the end as with none.)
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
          ":buffer #<CR>: " .. all .. " | n 1",
          "<F2>: " .. all .. " | n 1",
        },
        all,
      },
      {
        { "<Ignore>: 13..14 | n 1", ":enew<CR>:  | n 1", ":buffer #<CR>: 13..14 | n 1", "<F2>: " .. all .. " | n 1" },
        all,
      },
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
  -- (the same text as a search typed before it, and another search:
  -- Vim holds the typed one to 'smartcase' and this one not)
  fresh()
  session.lua("vim.o.smartcase = true")
  check(
    "* on a word after a typed search of the very same text: a search made anew, unfolded for what is lit now",
    typed("/\\<lt>Vim\\><CR>", "*", "/\\<lt>Vim\\><CR>", "<F2>", "gg"),
    {
      "/\\<lt>Vim\\><CR>: 3..7 5..6 13..14 | n 10",
      "*: 13..14 | n 15",
      -- (and typed again: held to 'smartcase' again)
      "/\\<lt>Vim\\><CR>: 3..7 5..6 13..14 | n 10",
      "<F2>: 3..7 5..6 13..14 | n 10",
      "gg: " .. all .. " | n 1",
    }
  )
  fresh()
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
  -- (and a window closed while it is: what is kept as its buffer leaves
  -- is what is kept with no search, the folds closed in plain sight and
  -- the one closed inside the first of them)
  local function kept_at_closing(search, dir)
    session.typed("<Esc>")
    session.lua("Fresh({ persist = { enabled = true, dir = vim.fn.getcwd() .. ... } })", "/" .. dir)
    session.lua("vim.cmd('new')")
    typed("<C-w>p", search and "/vim<CR>" or "5G", ":quit<CR>")
    local found = session.lua(
      [[
      local out = {}
      local file = vim.fn.glob(vim.fn.getcwd() .. ... .. "/*.json")
      for _, f in ipairs(file ~= "" and vim.json.decode(table.concat(vim.fn.readfile(file), "")) or {}) do
        out[#out + 1] = f.start .. ".." .. f.stop
      end
      table.sort(out, function(a, b)
        return tonumber(a:match("^%d+")) < tonumber(b:match("^%d+"))
      end)
      return table.concat(out, " ")
    ]],
      "/" .. dir
    )
    typed("<F2>")
    session.lua("vim.cmd('silent only')")
    return found
  end
  check(
    "a window closed while it is highlighted: what is kept of its file is what is kept with no search",
    { kept_at_closing(false, "kept2"), kept_at_closing(true, "kept3") },
    { "3..7 5..6 9..11 13..14", "3..7 5..6 9..11 13..14" }
  )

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
    session.lua("return Closed() .. ' ' .. require('crease.ranges.expr').source(0)"),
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
    local standin = dofile(Here .. "/helpers/server.lua")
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
  -- (typed and given up where the visit had a fold open for the cursor
  -- before the search was begun: as it was is with that fold open, and
  -- the visit's)
  fresh()
  check(
    "a search typed and given up where the visit had a fold open for the cursor: open again, and the visit's",
    typed("/vim<CR>", "<F2>", "/th", "e", "<Esc>", "gg"),
    {
      "/vim<CR>: 13..14 | n 5",
      "<F2>: 9..11 13..14 | n 5",
      "/th: 13..14 | c 10",
      "e: 3..7 5..6 13..14 | c 10",
      "<Esc>: 9..11 13..14 | n 5",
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
  -- (while the lines are listed the cursor is put by Vim's own function,
  -- where the search begins, after each match, and at a match that goes
  -- on over lines: the API's works the window's top line out at every
  -- call, in a long file a cost at each key. Its calls are counted. The
  -- view is as it was after it.)
  check(
    "a typed pattern's lines are listed with no call of the API's function that puts the cursor",
    session.lua([[
    local put, set = 0, vim.api.nvim_win_set_cursor
    vim.api.nvim_win_set_cursor = function(...)
      put = put + 1
      return set(...)
    end
    local matches = require("crease.search.matches")
    local view = vim.fn.winsaveview()
    local found = { matches.matches_typed("vim"), matches.matches_typed("fn two\\n    d") }
    vim.api.nvim_win_set_cursor = set
    return { found, put, vim.deep_equal(view, vim.fn.winsaveview()) }
  ]]),
    { { { 5, 10, 15 }, { 8, 9 } }, 0, true }
  )
  -- (the lines are listed within a time. A search being typed gives them
  -- up when all of them take longer than a key may; the search made before
  -- the command that lists a search's lines keeps to no time for all of
  -- them, only for each. With a clock that runs fast: each asking of the
  -- time comes 80 ms after the last, where a file would have to be huge.)
  local hurried = session.lua([[
    local clock, now = vim.uv.hrtime, 0
    vim.uv.hrtime = function()
      now = now + 8e7
      return now
    end
    local matches = require("crease.search.matches")
    vim.fn.setreg("/", "vim")
    local ok, found = pcall(function()
      return {
        matches.matches_typed("vim") or "none",
        matches.matches_typed("vim", true) or "none",
        matches.matches("vim") or "none",
      }
    end)
    vim.uv.hrtime = clock
    vim.fn.setreg("/", "")
    return ok and found or tostring(found)
  ]])
  check("a typed pattern whose lines take longer than a key may, all together: none of them", hurried[1], "none")
  check("a search carried out has no time to keep to for all its lines together: every one is listed", {
    hurried[2],
    hurried[3],
  }, { { 5, 10, 15 }, { 5, 10, 15 } })
  -- (a match at the very start of a line, on the line after one with a
  -- match: the search for it begins on that line's first character)
  check(
    "matches at the start of two lines running, the second in a closed fold: that fold is open",
    typed("/^\\(fn three\\|    f\\)", "<Esc>"),
    { "/^\\(fn three\\|    f\\): 3..7 5..6 9..11 | c 12", "<Esc>: " .. all .. " | n 1" }
  )
  -- (a pattern Vim cannot search for in the time a key may take: the
  -- lines found before it gave up are not all of them, and nothing is
  -- unfolded for a part)
  -- (With the engine that tries every way: a run of letters that is to
  -- end the line, on a line where another letter follows it. Typed
  -- without the line's end first, which is found at once. Carried out,
  -- it is not looked for again: the command that lists a search's lines
  -- has no time to keep to, and would hold the editor. As Vim's own count
  -- of the matches does, which is switched off for this.)
  fresh({}, { "top", "fn one", "    aa", "    c", "fn two", "    " .. ("a"):rep(34) .. "b", "    d" })
  -- (asked for outright first, as a search carried out asks before the
  -- command that has no time to keep to: none, though a line was found
  -- before Vim gave the search up. Were the lines found taken for all of
  -- them, that command would be run, and would hold the editor.)
  check(
    "such a pattern's lines, asked for as a search carried out asks: none, not those found before Vim gave it up",
    session.lua([[return require("crease.search.matches").matches_typed("\\%#=1\\(a\\+\\)\\+$", true) or "none"]]),
    "none"
  )
  session.lua("vim.opt.shortmess:append('S')")
  check(
    "a pattern that takes too long on a later line: nothing is unfolded for the lines found before it, nor when it is carried out",
    typed("/\\%#=1\\(a\\+\\)\\+", "$", "<CR>", "<F2>", "gg"),
    {
      "/\\%#=1\\(a\\+\\)\\+:  | c 3",
      "$: 3..4 6..7 | c 3",
      -- (the fold landed in, for the visit)
      "<CR>: 6..7 | n 3",
      "<F2>: 6..7 | n 3",
      "gg: 3..4 6..7 | n 1",
    }
  )
  -- (nor at any step after: the text changed with the pattern highlighted
  -- still, and the highlighting ended and brought back by `n`)
  check(
    "such a pattern highlighted, and the text changed; ended, and brought back by n: never looked for by the command that has no time to keep to",
    typed("/<CR>", "gg", "x", "<F2>", "n", "gg", "<F2>"),
    {
      "/<CR>: 6..7 | n 3",
      "gg: 3..4 6..7 | n 1",
      "x: 3..4 6..7 | n 1",
      "<F2>: 3..4 6..7 | n 1",
      "n: 6..7 | n 3",
      "gg: 3..4 6..7 | n 1",
      "<F2>: 3..4 6..7 | n 1",
    }
  )
  session.lua("vim.opt.shortmess:remove('S')")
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
  -- (A pattern on far more lines than the limit is told so by search()
  -- before the command is run at all: none of its lines is asked for.
  -- Where search() and Vim differ, the command tells: after `*` Vim does
  -- not hold a pattern to 'smartcase', and search() does. The file's
  -- first line has the word with a capital, the others without: for
  -- search() it is on one line, for Vim on all. The command is given
  -- the file a stretch at a time, the limit and one line long, and no
  -- more of it once the lines are too many.)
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
    "a pattern on three times the limit: nothing unfolded, and none of its lines asked for",
    { sought("hit"), session.lua("return Asked") },
    { "=hit: 2..3002 | n 1", 0 }
  )
  -- (Two folds now, the second begun inside the first stretch: the
  -- cursor lands in the first, which is opened for the visit; the second
  -- hides matches too, and stays closed, the pattern being on more lines
  -- than may be unfolded.)
  many[1], many[302] = "Hit", "mid"
  fresh({}, many)
  session.lua("vim.o.smartcase, Asked = true, 0")
  check(
    "and where only Vim finds it on that many (after *): asked for no further than past the limit, and nothing unfolded",
    { typed("*", "<F2>", "gg"), session.lua("return Asked") },
    { { "*: 303..3002 | n 2", "<F2>: 303..3002 | n 2", "gg: 2..301 303..3002 | n 1" }, 2001 }
  )
  many[1], many[302] = "top", "    hit"
  -- (and none is asked for twice: a pattern on fewer lines than the
  -- limit, in a closed fold longer than a stretch, is unfolded)
  for l = 2, 3002 do
    many[l] = l % 4 == 0 and "    hit" or "    x"
  end
  for _, l in ipairs({ 1001, 1002, 2002, 2003 }) do -- (the last and the first lines of stretches)
    many[l] = "    hit"
  end
  fresh({}, many)
  session.lua("Asked = 0")
  check(
    "a pattern on fewer lines than the limit, all in one closed fold longer than the limit: unfolded, each line asked for once",
    { sought("hit"), session.lua("return Asked") },
    { "=hit:  | n 1", 754 }
  )
  session.lua("require('crease.search').matched = Matched")
  -- (the command that lists the lines ended from outside, as an interrupt
  -- ends it: said once, and nothing left as the command had it)
  fresh()
  session.lua([[
    Cmd = vim.cmd
    vim.cmd = setmetatable({}, {
      __call = function(_, c)
        if type(c) == "string" and c:find("global//", 1, true) then
          error("Keyboard interrupt", 0)
        end
        return Cmd(c)
      end,
      __index = Cmd,
    })
  ]])
  local cut_short = sought("vim")
  local left_as = session.lua([[
    vim.cmd = Cmd
    local guard = require("crease.guard")
    local caught = vim.tbl_keys(guard.errors)
    guard.errors, guard.counts = {}, {}
    return { vim.wo.foldenable, caught }
  ]])
  -- (all the session has said so far, in the whole of this suite)
  local said = session.messages()
  session.lua("vim.cmd('messages clear')")
  check(
    "the command that lists a search's lines interrupted: said, folding on still, and the window unfolded at the next idle moment",
    { cut_short, left_as, said, typed("<Ignore>", "<F2>") },
    {
      "=vim: " .. all .. " | n 1",
      { true, { "a search's matches unfolded" } },
      -- (the first line is Vim's, of the search an operator was given)
      "7 lines yanked\ncrease: a search's matches unfolded failed, and will not say so again: Keyboard interrupt",
      { "<Ignore>: 13..14 | n 1", "<F2>: " .. all .. " | n 1" },
    }
  )
  -- (an error at one of the lines: the command says nothing of it)
  fresh()
  -- (as the command asks: where a search is asked for with a time to
  -- keep to, it is another's)
  session.lua([[
    local real = vim.fn.searchpos
    vim.fn.searchpos = function(...)
      if select("#", ...) == 2 then
        error("no place", 0)
      end
      return real(...)
    end
  ]])
  local at_a_line = sought("fn two\\n    d")
  local said_of_it = session.lua([[
    vim.fn.searchpos = nil
    local guard = require("crease.guard")
    local caught = vim.tbl_keys(guard.errors)
    guard.errors, guard.counts = {}, {}
    return caught
  ]])
  said = session.messages()
  session.lua("vim.cmd('messages clear')")
  check(
    "an error at a line of the command that lists a search's lines: said, not swallowed",
    { at_a_line, said_of_it, said, typed("<F2>") },
    {
      "=fn two\\n    d: " .. all .. " | n 1",
      { "a search's lines listed" },
      "crease: a search's lines listed failed, and will not say so again: no place",
      { "<F2>: " .. all .. " | n 1" },
    }
  )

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
  -- (and from first to last the session has said nothing else: a search
  -- that goes round the end of the file, a pattern that is not found and
  -- a file written are no words that are kept)
  -- A fold command whose keys another plugin read first is a fold
  -- command all the same. One that shows what may follow a key (which-key)
  -- takes the `z` for itself, asks for the next key, and hands both on to
  -- Vim: the key it asked for is nobody's command, though it is the `m`
  -- that sets a mark or the `r` that replaces a character and takes the
  -- next key with it.
  local stepped = { "/vim<CR>", "zr", "gg", "x", "<F2>" }
  fresh()
  local plain = typed(unpack(stepped))
  check(
    "a level opened while a search is highlighted: the fold it leaves closed is closed still when the text changes",
    plain,
    {
      "/vim<CR>: 13..14 | n 5",
      "zr: 5..6 | n 5",
      "gg: 5..6 | n 1",
      "x: 5..6 | n 1",
      "<F2>: 3..7 5..6 9..11 | n 1",
    }
  )
  session.lua([[
    -- (what the plugin is told of fold commands, from here on: asked for
    -- after every setup, which sets who is told)
    function Listen()
      Told = {}
      local folds = require("crease.window.folds")
      local told = folds.fold_read
      folds.fold_read = function(win, key)
        Told[#Told + 1] = key
        return told(win, key)
      end
    end
    -- (as such a plugin does it)
    vim.keymap.set("n", "z", function()
      vim.api.nvim_feedkeys("z" .. vim.fn.getcharstr(), "nit", false)
    end)
  ]])
  fresh()
  check(
    "the same with the z read first by a mapping that asks for the next key: the same",
    typed(unpack(stepped)),
    plain
  )
  fresh()
  session.lua("Listen()")
  typed("4G", "zm", "zr", "zc", "zo")
  -- (and a command a script runs, by a function of Vim's or by keys it
  -- has Vim take as typed: carried out, each of them, and told)
  session.lua([[vim.fn.execute("normal! zm")]])
  session.lua([[vim.api.nvim_feedkeys("zr", "xt", false)]])
  session.lua([[vim.fn.feedkeys("zm", "xt")]])
  check(
    "each fold command read first by that mapping is told once, by its own key",
    session.lua("return Told"),
    { "m", "r", "c", "o", "m", "r", "m" }
  )
  -- (the same asked for by the API's own way of calling a function of
  -- Vim's)
  session.lua([[
    Told = {}
    vim.keymap.set("n", "z", function()
      vim.api.nvim_feedkeys("z" .. vim.api.nvim_call_function("getcharstr", {}), "nit", false)
    end)
  ]])
  typed("zm", "zr")
  check("and where the mapping asks by the API's calling function", session.lua("return Told"), { "m", "r" })
  session.lua([[vim.keymap.del("n", "z")]])
  -- CTRL-G and CTRL-T while a search is typed go from match to match: the
  -- folds of all are open, so each is seen as it is come to
  fresh()
  check(
    "CTRL-G and CTRL-T while a search is typed: no fold closes or opens as the cursor goes from match to match",
    typed("/vim", "<C-g>", "<C-g>", "<C-t>", "<CR>"),
    {
      "/vim: 13..14 | c 5",
      "<C-g>: 13..14 | c 10",
      "<C-g>: 13..14 | c 15",
      "<C-t>: 13..14 | c 10",
      "<CR>: 13..14 | n 10",
    }
  )
  typed("<F2>", "gg")
  check("the session has nothing to say for itself", session.messages(), "")
  session.stop()
end, 100000) -- (a long suite: it takes some forty seconds, and more on a busy machine)
