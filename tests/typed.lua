-- A search being typed: the pattern in what is typed so far, cut where
-- Vim cuts it. Held against Vim itself: each line is carried out as a
-- search, and what Vim then has for the last pattern is the pattern.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check
  require("crease").setup({ persist = { enabled = false } })
  local search = require("crease.search")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a/b [x] c?d", "foo bar", "a]b a-b", "v|w" })
  --- What Vim takes for the pattern of a line typed after `/` or `?`:
  --- "" where it takes the pattern there was.
  local function vims(line, delim, from)
    vim.fn.setreg("/", "WAS")
    vim.api.nvim_win_set_cursor(0, { from or 1, 0 })
    -- (one that finds nothing raises, with its pattern kept all the same)
    pcall(vim.cmd, "silent normal! " .. delim .. line .. "\r")
    local kept = vim.fn.getreg("/")
    return kept == "WAS" and "" or kept
  end
  --- (`from`: the line the search begins on, the first where none is given)
  local function held(delim, lines, from)
    local ours, theirs = {}, {}
    for _, line in ipairs(lines) do
      vim.api.nvim_win_set_cursor(0, { from or 1, 0 })
      ours[#ours + 1] = line .. " -> " .. tostring(search.pattern(line, delim))
      theirs[#theirs + 1] = line .. " -> " .. vims(line, delim, from)
    end
    return ours, theirs
  end
  local forward = {
    "foo",
    "foo/e",
    "foo/e+1",
    "foo/;/bar",
    "foo/e+1;?bar?e",
    "foo/;/bar/;/a]b",
    "foo/;//",
    "foo/;x",
    "foo/e;",
    "zzz/;/bar",
    "/e",
    "//",
    [[a\/b]],
    [[a\/b/e]],
    [[a\\/b]],
    "[/]x",
    "[/]x/e",
    "[^/]x/s",
    "[]/]x/b",
    "[a-/]x/e",
    "[^]/]x/e",
    [[[a-\]/]x/e]],
    "[[=\195\169=]/]x/e", -- (a character of two bytes)
    [[[\]/]x/e]],
    [[[\n/]x/e]],
    [[[\x/]y/e]],
    "[[:alpha:]/]x/e",
    "[[:alpha/]x/e",
    "[[:nope:]/]x/e",
    "[[=a=]/]x/e",
    "[[.a.]/]x/e",
    "[[=a]/]x/e",
    "[/x",
    [[\[/]x/e]],
    [[\V[/]x/e]],
    [[\V\[/]x/e]],
    [[\v[/]x/e]],
    [[\M[/]x/e]],
    [[\Va\v[/]x/e]],
    "a?b/e",
    [[a\?b/e]],
    "\195\169[/\195\169]x/e",
    [[foo\]],
  }
  local ours, theirs = held("/", forward)
  check("the pattern of a line typed after /: cut where Vim cuts it", ours, theirs)
  ours, theirs =
    held("?", { "foo", "foo?e", [[a\?b]], [[a\?b?e]], [[a\\?b]], "[?]x?e", "a/b?e", "?e", [[\?]], [[a\?\?b?]] })
  check("the pattern of a line typed after ?: cut at a ?, and \\? is a ?", ours, theirs)
  vim.o.magic = false
  ours, theirs = held("/", { "[/]x/e", [[\[/]x/e]], [[\v[/]x/e]], [[\m[/]x/e]], "foo/e" })
  check("with 'magic' off a [ begins nothing: cut where Vim cuts it", ours, theirs)
  vim.o.magic = true
  vim.opt.cpoptions:append("l")
  ours, theirs = held("/", { [[[\n/]x/e]], [[[\]/]x/e]], [[[\e/]x/e]] })
  check(
    "with l in 'cpoptions' a backslash in a [] is itself but before ], ^, -, n and \\: cut where Vim cuts it",
    ours,
    theirs
  )
  vim.opt.cpoptions:remove("l")
  -- (a search after a `;` is gone on to only where the one before it is
  -- found: begun below its only match, that is with 'wrapscan' and not
  -- without)
  local below = { "foo/;/bar", "zzz/;/bar" }
  local wrapping = { held("/", below, 3) }
  vim.o.wrapscan = false
  local stopping = { held("/", below, 3) }
  vim.o.wrapscan = true
  -- (the first pattern's only match where the search begins is not the
  -- next one; and a search backwards finds what is above)
  local back = { "foo?;/bar", "bar?;?foo", "zzz?;/bar", "foo?;/bar/;/a]b", "foo?;/a]b/;?bar" }
  local on_it, backwards = {}, {}
  for _, wrap in ipairs({ true, false }) do
    vim.o.wrapscan = wrap
    local ours, theirs = held("/", { "a]b/;/foo" }, 3)
    on_it[#on_it + 1] = { ours, theirs }
    ours, theirs = held("?", back, 3)
    backwards[#backwards + 1] = { ours, theirs }
  end
  vim.o.wrapscan = true
  check(
    "a search after a ;, the one before it begun on its only match: gone on to with 'wrapscan', and not without",
    { on_it[1][1], on_it[2][1] },
    { on_it[1][2], on_it[2][2] }
  )
  check(
    "a search after a ; in a search backwards: gone on to where the one before it is found above",
    { backwards[1][1], backwards[2][1] },
    { backwards[1][2], backwards[2][2] }
  )
  check(
    "a search after a ;, the one before it found only above the cursor: gone on to with 'wrapscan', and not without",
    { wrapping[1], stopping[1] },
    { wrapping[2], stopping[2] }
  )
  check("and they differ: without 'wrapscan' the pattern is the first one still", stopping[1], {
    "foo/;/bar -> foo",
    "zzz/;/bar -> zzz",
  })
  -- what Vim lights nothing for: no pattern, or one that ends in a bar
  -- (the same lines are typed on a screen further down, and what Vim
  -- lights there is held against this)
  local typed_lines = {
    "",
    "foo",
    [[foo\|]],
    [[foo\|\c]],
    [[\vfoo|]],
    [[\vfoo\|]],
    "foo|",
    [[\v]],
    [[foo\|bar]],
    [[\Vfoo\|]],
    "/",
    "x/e",
  }
  local lights = {
    " -> false",
    "foo -> true",
    [[foo\| -> false]],
    [[foo\|\c -> false]],
    [[\vfoo| -> false]],
    [[\vfoo\| -> true]],
    "foo| -> true",
    [[\v -> false]],
    [[foo\|bar -> true]],
    [[\Vfoo\| -> true]],
    "/ -> true",
    "x/e -> true",
  }
  local nothing = {}
  for _, line in ipairs(typed_lines) do
    nothing[#nothing + 1] = line .. " -> " .. tostring(search.pattern(line, "/") ~= nil)
  end
  check("no pattern, or one that ends in a bar that is a bar: Vim lights nothing while it is typed", nothing, lights)

  -- On the screen. A session of the library's has no screen, and what is
  -- to be seen here is on one: after each key of a search being typed,
  -- the folds drawn as they are at that key, and every match lit still.
  -- So a Neovim in a terminal of its own (a pseudo-terminal), spoken to
  -- over a socket; its screen is read cell by cell.
  local root = here:match("^(.*)/[^/]*$")
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h") .. "/screen"
  vim.fn.mkdir(dir, "p")
  local init = ([[
    vim.opt.runtimepath:prepend(%q)
    vim.o.swapfile, vim.o.shiftwidth, vim.o.ignorecase = false, 4, true
    vim.o.incsearch, vim.o.hlsearch, vim.o.laststatus, vim.o.ruler = true, true, 0, false
    -- (one colour for a match, the one the cursor is at too)
    vim.cmd("highlight! link IncSearch Search | highlight! link CurSearch Search")
    require("crease").setup({ persist = { enabled = false } })
    -- folds by indentation: 3..7 holding 5..6, 9..11, 13..14
    vim.fn.writefile({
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
    }, "screen.txt")
    vim.cmd.edit("screen.txt")
    -- the colour of a match on this screen, learnt from a search carried out
    vim.fn.setreg("/", "top")
    vim.v.hlsearch = 1
    vim.cmd("redraw")
    Lit = vim.fn.screenattr(1, 1)
    vim.cmd("nohlsearch")
    vim.fn.setreg("/", "")
    vim.cmd("normal! zM")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.cmd("redraw")
    -- The lines on the screen, all of them, the cells in a match's colour
    -- in brackets; the last is the command line, with Vim's count of the
    -- matches after a search carried out ("[1/2]": brackets of its own).
    function Frame()
      local rows = {}
      for row = 1, vim.o.lines do
        local text, lit = "", false
        for col = 1, vim.o.columns do
          local on = vim.fn.screenattr(row, col) == Lit
          if on ~= lit then
            text, lit = text .. (on and "[" or "]"), on
          end
          text = text .. vim.fn.screenstring(row, col)
        end
        text = vim.trim(text .. (lit and "]" or "")):gsub("  +", " ")
        if text ~= "~" and text ~= "" then
          rows[#rows + 1] = text
        end
      end
      return table.concat(rows, " / ")
    end
    -- Whether a cell of the text is in a match's colour.
    function Any()
      for row = 1, vim.o.lines - 1 do
        for col = 1, vim.o.columns do
          if vim.fn.screenattr(row, col) == Lit then
            return true
          end
        end
      end
      return false
    end
  ]]):format(root)
  vim.fn.writefile(vim.split(init, "\n"), dir .. "/init.lua")
  -- (a socket's path may not be long)
  local socket = #(dir .. "/s") < 100 and dir .. "/s" or vim.fn.tempname()
  local terminal = vim.fn.jobstart(
    { vim.v.progpath, "--clean", "-u", dir .. "/init.lua", "--listen", socket },
    { pty = true, width = 40, height = 18, cwd = dir, env = { TERM = "xterm-256color" } }
  )
  vim.wait(10000, function()
    return vim.uv.fs_stat(socket) ~= nil
  end, 20)
  local screen = vim.fn.sockconnect("pipe", socket, { rpc = true })
  vim.wait(10000, function()
    local ok, lit = pcall(vim.rpcrequest, screen, "nvim_exec_lua", "return Lit", {})
    return ok and lit ~= nil and lit ~= vim.NIL
  end, 20)
  --- A moment for what follows keys given to that Neovim; its screen is
  --- read when that is over (Vim lights a search being typed again when
  --- the step that drew meanwhile has returned). The moment is waited
  --- for here and not there: where that Neovim has stopped on a message
  --- it wants read (an error it had to say), nothing asked of it is
  --- answered. It is given the key it waits for, and the suite ends there
  --- with what it said.
  local function settled(ms)
    vim.wait(ms, function()
      return false
    end)
    if vim.rpcrequest(screen, "nvim_get_mode").blocking then
      for _ = 1, 5 do
        vim.rpcrequest(screen, "nvim_input", "<CR>")
        vim.wait(50, function()
          return false
        end)
        if not vim.rpcrequest(screen, "nvim_get_mode").blocking then
          break
        end
      end
      local said = vim.rpcrequest(screen, "nvim_exec_lua", "return vim.trim(vim.fn.execute('messages'))", {})
      error("the Neovim on the screen stopped on a message: " .. said, 0)
    end
  end
  local function frames(...)
    local seen = {}
    for _, keys in ipairs({ ... }) do
      vim.rpcrequest(screen, "nvim_input", keys)
      settled(120)
      seen[#seen + 1] = keys .. ": " .. vim.rpcrequest(screen, "nvim_exec_lua", "return Frame()", {})
    end
    return seen
  end
  local got = frames("/", "v", "i", "m", "<BS><BS>", "<BS>", "in", "<CR>", ":nohlsearch<CR>", "gg")
  local closed = "top / fn one / a one ... / fn two / d ... / fn three / f ... / end vim"
  local inner = "top / fn one / a one / [in]ner / vim here ... / c / fn two / d ... / fn three / f ... / end vim"
  check("on the screen, key by key: the folds as they are at that key, every match lit", got, {
    "/: " .. closed .. " / /",
    "v: top / fn one / a one / inner / [v]im here / b / c / fn two / d / [V]im there / e / fn three / f ... / end [v]im / /v",
    "i: top / fn one / a one / inner / [vi]m here / b / c / fn two / d / [Vi]m there / e / fn three / f ... / end [vi]m / /vi",
    "m: top / fn one / a one / inner / [vim] here / b / c / fn two / d / [Vim] there / e / fn three / f ... / end [vim] / /vim",
    "<BS><BS>: top / fn one / a one / inner / [v]im here / b / c / fn two / d / [V]im there / e / fn three / f ... / end [v]im / /v",
    "<BS>: " .. closed .. " / /",
    "in: " .. inner .. " / /in",
    "<CR>: " .. inner .. " / /in [1/1]",
    -- (the cursor's fold open still: closed when the cursor leaves it)
    ":nohlsearch<CR>: " .. (inner:gsub("[%[%]]", "")) .. " / :nohlsearch",
    "gg: " .. closed .. " / :nohlsearch",
  })
  -- (a search that lands in no fold: no fold is opened for the cursor,
  -- and what is open is open for what is lit)
  local one = "top / fn [one] / a [one] / inner / vim here ... / c / fn two / d ... / fn three / f ... / end vim"
  check(
    "a search that lands in no fold, its other match in one: that fold drawn open as it is typed and carried out, closed at the end",
    frames("/one", "<CR>", ":nohlsearch<CR>"),
    {
      "/one: " .. one .. " / /one",
      "<CR>: " .. one .. " / /one [1/2]",
      ":nohlsearch<CR>: " .. closed .. " / :nohlsearch",
    }
  )
  -- (typed over a search that is highlighted. At its first key the other
  -- search is lit still; a pattern on no line, and no pattern at all,
  -- light nothing, and nothing is unfolded but the cursor's folds; given
  -- up, the other search is lit again, and unfolded again)
  local vim3 =
    "top / fn one / a one / inner / [vim] here / b / c / fn two / d / [Vim] there / e / fn three / f ... / end [vim]"
  local none = "top / fn one / a one / inner / vim here / b / c / fn two / d ... / fn three / f ... / end vim"
  check(
    "typed over a search that is highlighted, to a pattern on no line and back to none: unfolded as it is lit at each key",
    frames("/vim", "<CR>", "/", "x", "<BS>", "<Esc>", ":nohlsearch<CR>", "gg"),
    {
      "/vim: " .. vim3 .. " / /vim",
      "<CR>: " .. vim3 .. " / /vim [1/3]",
      "/: " .. vim3 .. " / /",
      "x: " .. none .. " / /x",
      "<BS>: " .. none .. " / /",
      "<Esc>: " .. vim3,
      ":nohlsearch<CR>: " .. none .. " / :nohlsearch",
      "gg: " .. closed .. " / :nohlsearch",
    }
  )

  -- What Vim lights nothing for, on the screen: each line typed after
  -- `/` in a file with two matches for every pattern among them (the last
  -- pattern, for the line that has none before its separator, is `bar`).
  -- The match the cursor would go to is marked whatever the pattern, and
  -- has a look of its own here: what is asked is what 'hlsearch' lights,
  -- the matches all.
  vim.rpcrequest(
    screen,
    "nvim_exec_lua",
    [[
      vim.api.nvim_set_hl(0, "IncSearch", { underline = true })
      vim.fn.writefile({ "foo bar", "foo| x", "foo| x bar" }, "lit.txt")
      vim.cmd.edit("lit.txt")
      vim.fn.setreg("/", "bar")
      vim.cmd("nohlsearch")
      vim.cmd("redraw")
    ]],
    {}
  )
  local on_screen, between = {}, {}
  for _, line in ipairs(typed_lines) do
    between[#between + 1] = vim.rpcrequest(screen, "nvim_exec_lua", "return Any()", {})
    vim.rpcrequest(screen, "nvim_input", "/" .. line)
    settled(120)
    on_screen[#on_screen + 1] = line .. " -> " .. tostring(vim.rpcrequest(screen, "nvim_exec_lua", "return Any()", {}))
    vim.rpcrequest(screen, "nvim_input", "<Esc>")
    settled(60)
  end
  check("on the screen: Vim lights nothing for those lines, and something for the others", on_screen, lights)
  check("and nothing was lit before any of them was typed", vim.tbl_contains(between, true), false)

  -- The Neovim on that screen is to have said nothing, caught no error
  -- and left cleanly, as a session of the library's. One line is its own
  -- and no word of the plugin's: where no terminal answers when it asks
  -- for the background colour at startup, Neovim says so.
  local said = vim.rpcrequest(
    screen,
    "nvim_exec_lua",
    [[
      local lines, caught = {}, {}
      for _, line in ipairs(vim.split(vim.fn.execute("messages"), "\n")) do
        if vim.trim(line) ~= "" and not line:find("^E1568: Terminal did not respond to DSR request") then
          lines[#lines + 1] = line
        end
      end
      for what, err in pairs(require("crease.guard").errors) do
        caught[#caught + 1] = what .. ": " .. tostring(err):match("^[^\n]*")
      end
      table.sort(caught)
      -- (an error in an exit autocommand stops the ones after it: the
      -- last one leaves a mark, and with it what the plugin caught as
      -- that Neovim left: it says so later, and by then there is no later)
      vim.api.nvim_create_autocmd("VimLeave", {
        callback = function()
          local lines = { "left" }
          for what in pairs(require("crease.guard").errors) do
            lines[#lines + 1] = what
          end
          vim.fn.writefile(lines, "left")
        end,
      })
      return { table.concat(lines, " / "), table.concat(caught, " / ") }
    ]],
    {}
  )
  pcall(vim.rpcnotify, screen, "nvim_command", "qa!")
  local status = vim.fn.jobwait({ terminal }, 3000)[1]
  check("the Neovim on that screen said nothing, caught no error, and left cleanly", {
    said[1],
    said[2],
    status,
    vim.fn.filereadable(dir .. "/left") == 1 and vim.fn.readfile(dir .. "/left") or "no mark",
  }, { "", "", 0, { "left" } })
  pcall(vim.fn.jobstop, terminal)
end)
