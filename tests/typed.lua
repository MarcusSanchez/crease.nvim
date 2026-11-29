-- A search being typed: the pattern in what is typed so far, cut where
-- Vim cuts it. Held against Vim itself: each line is carried out as a
-- search, and what Vim then has for the last pattern is the pattern.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

lib.run(function(t)
  local check = t.check
  require("crease").setup({ persist = { enabled = false } })
  local search = require("crease.search")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a/b [x] c?d", "foo bar", "a]b a-b", "v|w" })
  --- What Vim takes for the pattern of a line typed after `/` or `?`:
  --- "" where it takes the pattern there was.
  local function vims(line, delim)
    vim.fn.setreg("/", "WAS")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    -- (one that finds nothing raises, with its pattern kept all the same)
    pcall(vim.cmd, "silent normal! " .. delim .. line .. "\r")
    local kept = vim.fn.getreg("/")
    return kept == "WAS" and "" or kept
  end
  local function held(delim, lines)
    local ours, theirs = {}, {}
    for _, line in ipairs(lines) do
      ours[#ours + 1] = line .. " -> " .. tostring(search.pattern(line, delim))
      theirs[#theirs + 1] = line .. " -> " .. vims(line, delim)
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
  -- what Vim lights nothing for: no pattern, or one that ends in a bar
  local nothing = {}
  for _, line in ipairs({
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
  }) do
    nothing[#nothing + 1] = line .. " -> " .. tostring(search.pattern(line, "/") ~= nil)
  end
  check("no pattern, or one that ends in a bar that is a bar: Vim lights nothing while it is typed", nothing, {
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
  })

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
    -- The lines on the screen, the cells in a match's colour in brackets.
    function Frame()
      local rows = {}
      for row = 1, 15 do
        local text, lit = "", false
        for col = 1, 30 do
          local on = vim.fn.screenattr(row, col) == Lit
          if on ~= lit then
            text, lit = text .. (on and "[" or "]"), on
          end
          text = text .. vim.fn.screenstring(row, col)
        end
        text = vim.trim(text .. (lit and "]" or ""))
        if text ~= "~" and text ~= "" then
          rows[#rows + 1] = text
        end
      end
      return table.concat(rows, " / ")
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
  local function frames(...)
    local seen = {}
    for _, keys in ipairs({ ... }) do
      vim.rpcrequest(screen, "nvim_input", keys)
      -- (a moment for what follows the key; the screen is read when that
      -- is over, in a request of its own: Vim lights a search being typed
      -- again when the step that drew meanwhile has returned)
      vim.rpcrequest(screen, "nvim_exec_lua", "vim.wait(120, function() return false end)", {})
      seen[#seen + 1] = keys .. ": " .. vim.rpcrequest(screen, "nvim_exec_lua", "return Frame()", {})
    end
    return seen
  end
  local got = frames("/", "v", "i", "m", "<BS><BS>", "<BS>", "in", "<CR>", ":nohlsearch<CR>")
  local closed = "top / fn one / a one ... / fn two / d ... / fn three / f ... / end vim"
  local inner = "top / fn one / a one / [in]ner / vim here ... / c / fn two / d ... / fn three / f ... / end vim"
  check("on the screen, key by key: the folds as they are at that key, every match lit", got, {
    "/: " .. closed,
    "v: top / fn one / a one / inner / [v]im here / b / c / fn two / d / [V]im there / e / fn three / f ... / end [v]im",
    "i: top / fn one / a one / inner / [vi]m here / b / c / fn two / d / [Vi]m there / e / fn three / f ... / end [vi]m",
    "m: top / fn one / a one / inner / [vim] here / b / c / fn two / d / [Vim] there / e / fn three / f ... / end [vim]",
    "<BS><BS>: top / fn one / a one / inner / [v]im here / b / c / fn two / d / [V]im there / e / fn three / f ... / end [v]im",
    "<BS>: " .. closed,
    "in: " .. inner,
    "<CR>: " .. inner,
    -- (the cursor's fold open still: closed when the cursor leaves it)
    ":nohlsearch<CR>: " .. (inner:gsub("[%[%]]", "")),
  })
  pcall(vim.rpcnotify, screen, "nvim_command", "qa!")
  vim.fn.jobwait({ terminal }, 3000)
  pcall(vim.fn.jobstop, terminal)
end)
