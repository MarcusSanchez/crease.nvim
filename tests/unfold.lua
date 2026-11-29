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
      function Seen()
        vim.wait(60, function()
          return false
        end)
        return Closed() .. " | " .. vim.api.nvim_get_mode().mode .. " " .. vim.api.nvim_win_get_cursor(0)[1]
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
  fresh({ search = { unfold = false } })
  check("switched off: the fold landed in only, for the visit", typed("/vim<CR>", "n", "<F2>", "gg"), {
    "/vim<CR>: 9..11 13..14 | n 5",
    "n: 3..7 5..6 13..14 | n 10",
    "<F2>: 3..7 5..6 13..14 | n 10",
    "gg: " .. all .. " | n 1",
  })
  fresh()
  typed("/vim<CR>")
  session.lua("require('crease').setup({ persist = { enabled = false }, search = { unfold = false } })")
  check("switched off while a search is highlighted: folded as it was, the cursor's fold the visit's", {
    session.lua("return Closed()"),
    typed("gg"),
  }, { "9..11 13..14", { "gg: " .. all .. " | n 1" } })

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
    Server = standin.new()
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

  -- a file where two folds share a line (the chain of an if and its
  -- else): nothing is unfolded there yet, a known limit; the visit as ever
  session.typed("<Esc>")
  session.lua([[
    vim.cmd("silent only | silent %bwipeout!")
    vim.cmd("nohlsearch")
    Server.ranges = dofile(Here .. "/server.lua").ranges({ { 0, 7 }, { 1, 2 }, { 3, 4 }, { 5, 6 }, { 9, 10 } })
    vim.fn.writefile({ "fn check {", "  if a {", "    x vim", "  } else if b {", "    y", "  } else {", "    z vim", "  }", "}", "fn two {", "  vim", "}" }, "chain.txt")
    vim.cmd.edit("chain.txt")
    Server.attach(vim.api.nvim_get_current_buf())
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    vim.cmd("normal! zM")
    vim.api.nvim_win_set_cursor(0, { 9, 0 })
  ]])
  local chain = session.lua("return Closed()")
  check("a file with a chain (known limit): the fold landed in only, for the visit, and closed behind the cursor", {
    chain,
    typed("/vim<CR>", "<F2>", "gg"),
  }, {
    "1..9 2..8 2..4 5..8 5..6 7..8 10..12",
    {
      "/vim<CR>: 1..9 2..8 2..4 5..8 5..6 7..8 | n 11",
      "<F2>: 1..9 2..8 2..4 5..8 5..6 7..8 | n 11",
      "gg: " .. chain .. " | n 1",
    },
  })

  session.typed("<Esc>")
  session.forget()
  session.stop()
end)
