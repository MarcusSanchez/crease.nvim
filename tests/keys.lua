-- The keys setup() maps: Vim's fold keys to the commands that choose a
-- region, the caret's keys on a fold line. Which are mapped, how each can
-- be given another key or none, what happens to a key somebody holds
-- already, and that a key through its mapping is the key itself where
-- the caret has no part.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check
  local crease = require("crease")
  local keys = require("crease.keys")
  --- The plugin's mappings in a mode, as "key" or "key=what it runs" for
  --- the ones that say, sorted.
  local function ours(mode)
    local found = {}
    for _, m in ipairs(vim.api.nvim_get_keymap(mode or "n")) do
      if (m.desc or ""):find("^crease: ") then
        -- (the bar by one name: a later Neovim spells it out)
        local key = vim.fn.keytrans(vim.api.nvim_replace_termcodes(m.lhs, true, true, true))
        found[#found + 1] = key == "<Bar>" and "|" or key
      end
    end
    table.sort(found)
    return table.concat(found, " ")
  end
  --- What a key is mapped to in Normal mode: its description, and what it
  --- runs where that is text.
  local function mapping(lhs)
    local m = vim.fn.maparg(lhs, "n", false, true)
    return { m.desc, m.rhs, m.expr == 1 }
  end
  local folds = "zA zC za zc"
  local every = "$ 0 <BS> <End> <Home> <Left> <Right> <Space> B E W X ^ _ b e gE ge h l r v w x " .. folds .. " |"

  crease.setup()
  check("set up: the four fold keys and the caret's twenty-five, in Normal mode and no other", {
    ours("n"),
    ours("x"),
    ours("o"),
    ours("i"),
  }, { every, "", "", "" })
  check("a fold key runs its command, with what the key is for as its description", mapping("zc"), {
    "crease: close the region here, or the one around the closed fold",
    "<Cmd>lua require('crease.keys').fold(\"close\")<CR>",
    false,
  })
  check("a motion's key is an expression, and so are r and v; x and X call the caret", {
    mapping("l")[3],
    mapping("<Left>")[1],
    mapping("x")[2],
    mapping("X")[2],
    mapping("r")[3],
    mapping("v")[3],
  }, {
    true,
    "crease: <Left> along a fold line",
    "<Cmd>lua require('crease.caret').edit(\"x\")<CR>",
    "<Cmd>lua require('crease.caret').edit(\"X\")<CR>",
    true,
    true,
  })

  -- the table: no key at all, none of the caret's, one key for another
  crease.setup({ keys = false })
  check("keys = false: nothing is mapped, and what was is taken back", ours(), "")
  crease.setup({ keys = { caret = false } })
  check("keys.caret = false: the fold keys alone", ours(), folds)
  crease.setup({ caret = { enabled = false } })
  check("the caret switched off: its keys are not mapped", ours(), folds)
  crease.setup({ keys = { toggle = ",d", close = false, close_all = { "zC", "<F6>" } } })
  check("a command given another key, none, or two", {
    mapping(",d")[2],
    mapping("za")[1],
    mapping("zc")[1],
    mapping("<F6>")[2],
    mapping("zC")[2],
  }, {
    "<Cmd>lua require('crease.keys').fold(\"toggle\")<CR>",
    nil,
    nil,
    "<Cmd>lua require('crease.keys').fold(\"close_all\")<CR>",
    "<Cmd>lua require('crease.keys').fold(\"close_all\")<CR>",
  })
  -- the caret's: a key off, another key for a motion, a motion that does
  -- not open the dots it meets
  crease.setup({
    keys = {
      caret = {
        w = false,
        ["<S-h>"] = "_",
        e = { cross = true },
        Q = { "W", cross = false },
        gQ = { key = "W", cross = false },
        gW = { key = "W" },
      },
    },
  })
  local function runs(lhs) -- what the expression gives on a closed fold
    vim.cmd("enew!")
    vim.o.shiftwidth = 4
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "top", "    a", "    b", "end" })
    vim.wo[0][0].foldmethod = "indent"
    vim.cmd("normal! zR")
    vim.cmd("normal! 2Gzc")
    local m = vim.fn.maparg(lhs, "n", false, true)
    return m.callback and m.callback() or m.rhs
  end
  check("a caret key off, a key that stands for another, and cross said for a key", {
    mapping("w")[1],
    runs("<S-h>"),
    runs("e"),
    runs("Q"),
    runs("gQ"),
    runs("gW"),
    runs("h"),
  }, {
    nil,
    "<Cmd>lua require('crease.caret').motion(\"_\")<CR>",
    "<Cmd>lua require('crease.caret').motion(\"e\", nil, true)<CR>",
    "<Cmd>lua require('crease.caret').motion(\"W\", nil, false)<CR>",
    "<Cmd>lua require('crease.caret').motion(\"W\", nil, false)<CR>",
    "<Cmd>lua require('crease.caret').motion(\"W\")<CR>",
    "<Cmd>lua require('crease.caret').motion(\"h\")<CR>",
  })
  check(
    "a key named by its name reaches the caret by its name",
    runs("<Left>"),
    "<Cmd>lua require('crease.caret').motion(\"<lt>Left>\")<CR>"
  )
  -- where the caret has no part the expression is the key itself: the
  -- cursor's line open, and the nearest line with text above and below
  local function gives(lines, closed, lnum)
    vim.cmd("enew!")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.wo[0][0].foldmethod = "indent"
    vim.cmd("normal! zR")
    if closed then
      vim.cmd(("normal! %dGzc"):format(closed))
    end
    vim.api.nvim_win_set_cursor(0, { lnum, 0 })
    local given = vim.fn.maparg("h", "n", false, true).callback()
    return given == "h" and "the key" or (given:find("motion", 1, true) and "the caret's" or given)
  end
  local file = { "top", "    a", "    b", "end", "", "last" }
  check("a motion's key gives Vim the key where no fold is closed near, and the caret's function where one is", {
    gives(file, nil, 4),
    gives(file, 2, 1), -- (the fold is the line below)
    gives(file, 2, 4), -- (the line above)
    gives(file, 2, 6), -- (an empty line above, and an open line with text beyond it)
    gives({ "top", "    a", "    b", "", "last" }, 2, 5), -- (an empty line above, and the fold beyond it)
    gives(file, 2, 2),
  }, { "the key", "the caret's", "the caret's", "the key", "the caret's", "the caret's" })
  vim.cmd("enew!")

  -- a key somebody holds already is left alone, unless it was asked for
  crease.setup({ keys = false })
  vim.keymap.set("n", "zc", "<Nop>", { desc = "mine" })
  vim.keymap.set("n", "w", "b")
  vim.g.mapleader = " "
  crease.setup()
  local left = {}
  for _, l in ipairs(keys.left_alone) do
    left[#left + 1] = l.lhs .. ": " .. l.by
  end
  table.sort(left)
  check("default keys that are mapped already, and the leader key, are left alone and listed", {
    mapping("zc")[1],
    mapping("w")[2],
    mapping("<Space>")[1],
    left,
  }, { "mine", "b", nil, { "<Space>: the leader key", "w: b", "zc: mine" } })
  lib.health()
  local health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  vim.cmd("silent bwipeout!")
  check("the health check says which, and what holds each", {
    health:find("`zc` is left alone: it is mine", 1, true) ~= nil,
    health:find("`<Space>` is left alone: it is the leader key", 1, true) ~= nil,
    health:find("No key conflicts", 1, true),
  }, { true, true, nil })
  -- (a key somebody's mapping holds is a warning: the caret cannot be
  -- walked with it. The leader is nobody's default: said, and no warning.)
  local function level(text)
    for _, line in ipairs(vim.split(health, "\n")) do
      if line:find(text, 1, true) then
        return line:find("WARNING", 1, true) and "a warning" or "no warning"
      end
    end
  end
  check("a key held by a mapping is a warning in it, the leader key is not", {
    level("`zc` is left alone"),
    level("`w` is left alone"),
    level("`<Space>` is left alone"),
  }, { "a warning", "a warning", "no warning" })
  crease.setup({ keys = { close = "zc", caret = { w = true, ["<Space>"] = true } } })
  check("a key asked for by name is mapped whatever held it", {
    mapping("zc")[1],
    mapping("w")[3],
    mapping("<Space>")[3],
    #keys.left_alone,
  }, { "crease: close the region here, or the one around the closed fold", true, true, 0 })
  vim.g.mapleader = nil
  -- a mapping for one buffer only does not hold the key: the plugin's is
  -- mapped for every buffer, and that one's own wins where it is
  crease.setup({ keys = false })
  vim.keymap.set("n", "zc", "<Nop>", { buffer = 0, desc = "this buffer's" })
  crease.setup()
  local here_map = vim.fn.maparg("zc", "n", false, true).desc
  vim.cmd("new")
  local there_map = vim.fn.maparg("zc", "n", false, true).desc
  vim.cmd("bwipeout!")
  vim.keymap.del("n", "zc", { buffer = 0 })
  check("a key mapped for one buffer only: the plugin's is mapped all the same, and that buffer keeps its own", {
    here_map,
    there_map,
    #keys.left_alone,
  }, { "this buffer's", "crease: close the region here, or the one around the closed fold", 0 })
  -- a later setup() takes back what an earlier one mapped, and nothing else
  vim.keymap.set("n", "l", "h", { desc = "mine, made after" })
  crease.setup({ keys = false })
  check("a later setup() takes its own keys back, and leaves a key somebody mapped since", {
    ours(),
    mapping("l")[1],
    mapping("zc")[1],
  }, { "", "mine, made after", nil })
  vim.keymap.del("n", "l")
  crease.setup({ keys = false })
  lib.health()
  health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  vim.cmd("silent bwipeout!")
  check("the health check says when no key is mapped", health:find("No key is mapped", 1, true) ~= nil, true)

  -- what is no key table is an error, and changes nothing
  crease.setup()
  local function refused(opts)
    local ok, err = pcall(crease.setup, opts)
    return ok and "taken" or err
  end
  check("keys that are no keys are errors, each saying what was wanted", {
    refused({ keys = "za" }),
    refused({ keys = { toggel = "za" } }),
    refused({ keys = { toggle = 3 } }),
    refused({ keys = { toggle = {} } }),
    refused({ keys = { caret = "h" } }),
    refused({ keys = { caret = { h = 3 } } }),
    refused({ keys = { caret = { h = { cross = "no" } } } }),
    refused({ keys = { caret = { "h" } } }),
  }, {
    'crease: `keys` is to be a table or false, not "za"',
    "crease: `keys.toggel` is not an option",
    "crease: `keys.toggle` is to be a key, a list of keys, or false, not a number",
    "crease: `keys.toggle` is to be a key, a list of keys, or false, not a table",
    'crease: `keys.caret` is to be a table or false, not "h"',
    'crease: `keys.caret["h"]` is to be true, false, a key, or { key, cross = true or false }, not a number',
    'crease: `keys.caret["h"]` is to be true, false, a key, or { key, cross = true or false }, not a table',
    "crease: `keys.caret` is to be a table from a key to what it does, not a table",
  })
  check("and after them every key is as it was", ours(), every)

  -- In a session of its own, with the keys typed.
  local session = lib.child({
    init = [[
      vim.o.shiftwidth = 4
      require("crease").setup()
      function Fresh(lnum, col)
        vim.cmd("silent bwipeout!")
        vim.fn.writefile({ "top", "    abc def ghi", "        deep", "        deeper", "    tail", "end" }, "keys.txt")
        vim.cmd.edit("keys.txt")
        vim.cmd("normal! zR")
        vim.api.nvim_win_set_cursor(0, { lnum, col })
      end
      function Seen()
        local c, seen = vim.api.nvim_win_get_cursor(0), {}
        for _ = 1, 9 do
          local s = vim.fn.foldclosed(3)
          if s == -1 then
            break
          end
          seen[#seen + 1] = s .. ".." .. vim.fn.foldclosedend(3)
          vim.cmd("3foldopen")
        end
        return { c[1] .. ":" .. c[2], table.concat(seen, " ") }
      end
    ]],
  })
  local function typing(keys, lnum, col)
    session.lua("vim.api.nvim_input('<Esc>')")
    session.lua("return 1")
    session.lua("Fresh(...)", lnum, col)
    for _, k in ipairs(type(keys) == "table" and keys or { keys }) do
      session.lua("vim.api.nvim_input(...)", k)
      session.lua("return 1")
      t.wait(40)
    end
    return session.lua("return Seen()")
  end
  check("typed: zc, zc again, 2zc, zC, za on it, zA twice (a file folded by its indent: Vim's own counts)", {
    typing("zc", 3, 0)[2],
    typing({ "zc", "zc" }, 3, 0)[2],
    typing("2zc", 3, 0)[2],
    typing("zC", 3, 0)[2],
    typing({ "zC", "za" }, 3, 0)[2],
    typing({ "zA", "zA" }, 3, 0)[2],
  }, { "3..4", "2..5 3..4", "2..5 3..4", "2..5 3..4", "3..4", "" })
  session.lua("vim.api.nvim_input('<Esc>')")
  session.lua("return 1")
  session.lua("Fresh(...)", 2, 0)
  session.lua("vim.api.nvim_input('zc')")
  session.lua("return 1")
  check(
    "typed: a fold closed by its key has the caret at once",
    session.lua("return require('crease.caret').state(vim.api.nvim_get_current_win()) ~= nil"),
    true
  )
  -- on a closed fold the caret's keys walk the fold line as it is drawn
  local function caret(keys)
    session.lua("vim.api.nvim_input('<Esc>')")
    session.lua("return 1")
    session.lua("Fresh(...)", 2, 0)
    session.lua("vim.api.nvim_input('zc')")
    session.lua("return 1")
    session.lua("vim.api.nvim_input(...)", keys)
    session.lua("return 1")
    t.wait(40)
    return session.lua([[
      local st = require("crease.caret").state(vim.api.nvim_get_current_win())
      return { st and st.cell or 0, vim.fn.foldclosed(2), vim.fn.getline(2) }
    ]])
  end
  check("typed, on a fold closed by zc: l three times, 3l, w, and x act on the fold line as it is drawn", {
    caret("lll"),
    caret("3l"),
    caret("w"),
    caret("5lx"),
  }, {
    { 4, 2, "    abc def ghi" },
    { 4, 2, "    abc def ghi" },
    { 5, 2, "    abc def ghi" },
    { 6, 2, "    ac def ghi" },
  })
  -- off a fold a key through its mapping is the key: a macro that goes on
  -- until l fails stops there, and a count is the key's own
  session.lua("Fresh(...)", 6, 0)
  session.lua("vim.fn.setreg('a', 'r_l@a')")
  session.lua("vim.api.nvim_input('@a')")
  session.lua("return 1")
  t.wait(40)
  local stopped = session.lua("return vim.fn.getline(6)")
  check("typed, off a fold: a macro that calls itself until l fails stops; 2l and $ are the keys' own", {
    stopped,
    typing("2l", 6, 0)[1],
    typing("$", 2, 0)[1],
  }, { "___", "6:2", "2:14" })
  -- a counted motion reaches further than the lines beside the cursor: it
  -- is the caret's, as it is where a key is mapped to the function by hand
  local function counted(keys)
    session.lua("vim.api.nvim_input('<Esc>')")
    session.lua("return 1")
    session.lua(
      [[
      vim.cmd("silent bwipeout!")
      vim.fn.writefile({ "one two", "three", "    a b", "    c", "end", "last" }, "far.txt")
      vim.cmd.edit("far.txt")
      vim.cmd("normal! zR")
      vim.cmd("normal! 3Gzc")
      vim.api.nvim_win_set_cursor(0, { ... })
    ]],
      keys:find("b") and 6 or 1,
      0
    )
    session.lua("vim.api.nvim_input(...)", keys)
    session.lua("return 1")
    t.wait(40)
    return session.lua(
      "local c = vim.api.nvim_win_get_cursor(0) return c[1] .. ':' .. c[2] .. ' fold ' .. vim.fn.foldclosed(3)"
    )
  end
  local reach = { "3w", "5w", "6w", "2b" }
  local by_default, by_hand, own = {}, {}, {}
  for i, keys in ipairs(reach) do
    by_default[i] = counted(keys)
  end
  session.lua([[vim.keymap.set("n", "w", function() require("crease.caret").motion("w") end)]])
  session.lua([[vim.keymap.set("n", "b", function() require("crease.caret").motion("b") end)]])
  for i, keys in ipairs(reach) do
    by_hand[i] = counted(keys)
  end
  session.lua([[vim.keymap.del("n", "w")]])
  session.lua([[vim.keymap.del("n", "b")]])
  for i, keys in ipairs(reach) do
    own[i] = counted(keys)
  end
  -- (Forwards Vim's own key comes to the same places: the caret arrives on
  -- the word of the fold line that the key found. Backwards from two
  -- lines under the fold it does not: the caret's motion steps onto the
  -- dots, which opens what they hide, and Vim's own leaves the fold
  -- closed.)
  check(
    "typed: a counted w from two lines above a closed fold, a counted b from two lines under it: the caret's motion, by default as by hand; Vim's own b leaves the fold closed",
    {
      vim.deep_equal(by_default, by_hand),
      by_default,
      own,
    },
    {
      true,
      { "3:4 fold 3", "6:0 fold 3", "6:3 fold 3", "4:4 fold -1" }, -- (3w: the first word of the fold line as it is drawn)
      { "3:4 fold 3", "6:0 fold 3", "6:3 fold 3", "3:0 fold 3" },
    }
  )
  session.stop()

  -- What was asked for is what is mapped, however the key is written.
  local function desc(lhs)
    return vim.fn.maparg(lhs, "n", false, true).desc or ""
  end
  local crease = require("crease")
  local toggles = "crease: open the closed fold here, or close the region"
  crease.setup({ keys = { toggle = "<Space>" } })
  local one = desc("<Space>")
  crease.setup({ keys = { toggle = { "za", "x" } } })
  check("a command given a key that is one of the caret's by default keeps it", { one, desc("x"), desc("za") }, {
    toggles,
    toggles,
    toggles,
  })
  crease.setup({ keys = { caret = { ["<space>"] = false, ["|"] = false, ["<bs>"] = false, [" "] = false } } })
  local off = { desc("<Space>"), desc("<Bar>"), desc("<BS>"), desc("l") }
  crease.setup({ keys = { caret = { ["<left>"] = "w", ["|"] = "$", ["<home>"] = { cross = true } } } })
  check("a caret key written another way than the defaults write it is that key: off, and standing for another", {
    off,
    {
      desc("<Left>"),
      desc("<Bar>"),
      desc("<Home>"),
      #vim.tbl_filter(function(m)
        return (m.desc or ""):find("^crease: ") ~= nil
      end, vim.api.nvim_get_keymap("n")),
    },
  }, {
    { "", "", "", "crease: l along a fold line" },
    { "crease: w along a fold line", "crease: $ along a fold line", "crease: <Home> along a fold line", 29 },
  })
  -- the leader of a buffer's own mappings is nobody's default either
  vim.g.maplocalleader = "h"
  crease.setup()
  local keys = require("crease.keys")
  check(
    "the local leader key is left alone too, and listed",
    { desc("h"), vim.deep_equal(keys.left_alone, {
      { lhs = "h", by = "the leader key", leader = true },
    }) },
    { "", true }
  )
  -- (a leader that a mapping holds as well is the mapping's: not marked)
  vim.keymap.set("n", "h", "<Nop>", { desc = "mine" })
  crease.setup()
  check(
    "a leader key that a mapping holds too is listed as the mapping's",
    keys.left_alone,
    { { lhs = "h", by = "mine" } }
  )
  vim.keymap.del("n", "h")
  vim.g.maplocalleader = nil
  local function said(opts)
    crease.setup(opts)
    lib.health()
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd("bwipeout!")
    return vim.tbl_map(
      function(line)
        return (line:gsub("^.-OK ", ""))
      end,
      -- (what it finds well about the keys: the options given and the
      -- headings speak of keys too)
      vim.tbl_filter(function(line)
        return line:find("key", 1, true) ~= nil and line:find(" OK ", 1, true) ~= nil
      end, lines)
    )
  end
  check("the health check distinguishes conflicts from mappings disabled or replaced by the user", {
    said(),
    said({ keys = { close = ",c", caret = { w = false } } }),
    said({ keys = { caret = false } }),
    said({ caret = { enabled = false } }),
    said({ keys = false }),
  }, {
    { "No key conflicts at setup" },
    { "No key conflicts at setup" },
    { "No key conflicts at setup. Caret mappings are disabled." },
    { "No key conflicts at setup. Caret mappings are disabled." },
    { "No key is mapped (`keys = false`)" },
  })
  local function refused(opts)
    local ok, err = pcall(crease.setup, opts)
    return ok and "taken" or err
  end
  check("a table of keys that is no list, and a key that is no text, are errors", {
    refused({ keys = { toggle = { x = "za" } } }),
    refused({ keys = { toggle = { "za", x = "zx" } } }),
    refused({ keys = { caret = { w = "" } } }),
    refused({ keys = { caret = { w = { "" } } } }),
    refused({ keys = { caret = { w = { key = "" } } } }),
    refused({ keys = { caret = { w = { key = 3 } } } }),
    refused({ keys = { caret = { w = { "W", key = "B" } } } }),
  }, {
    "crease: `keys.toggle` is to be a key, a list of keys, or false, not a table",
    "crease: `keys.toggle` is to be a key, a list of keys, or false, not a table",
    'crease: `keys.caret["w"]` is to be true, false, a key, or { key, cross = true or false }, not ""',
    'crease: `keys.caret["w"]` is to be true, false, a key, or { key, cross = true or false }, not a table',
    'crease: `keys.caret["w"]` is to be true, false, a key, or { key, cross = true or false }, not a table',
    'crease: `keys.caret["w"]` is to be true, false, a key, or { key, cross = true or false }, not a table',
    'crease: `keys.caret["w"]` is to be true, false, a key, or { key, cross = true or false }, not a table',
  })
  crease.setup()
  -- (what a motion key asks first fails: the key is Vim's own then, and
  -- the fault is kept)
  do
    local guard, caret = require("crease.guard"), require("crease.caret")
    local plain, told = caret.plain, vim.notify
    vim.notify = function() end
    caret.plain = function()
      error("staged, at a motion key")
    end
    local keyed = { pcall(vim.fn.maparg("l", "n", false, true).callback) }
    caret.plain = plain
    vim.wait(20, function()
      return false
    end)
    vim.notify = told
    check("an error in what a motion key asks first: the key is Vim's own, and the fault is kept", {
      keyed,
      (guard.errors["choosing between Vim's motion key and the caret's"] or ""):find("staged", 1, true) ~= nil,
    }, { { true, "l" }, true })
    guard.errors["choosing between Vim's motion key and the caret's"], guard.counts["choosing between Vim's motion key and the caret's"] =
      nil, nil
  end
  -- (a fault of the plugin's own inside what a key runs: the fold
  -- commands, a motion, an edit and its repeat, Visual mode begun, a
  -- search key. Each is kept under its name and raises nothing to the
  -- mapping; the key fails as a key of Vim's fails. A `run` of the user's
  -- own that raises is raised to them)
  do
    local guard, caret = require("crease.guard"), require("crease.caret")
    local folds, search = require("crease.window.folds"), require("crease.search")
    local acting, told, fail, failed = folds.acting, vim.notify, guard.fail, 0
    local current, termcodes = vim.api.nvim_get_current_win, vim.api.nvim_replace_termcodes
    vim.notify = function() end
    guard.fail = function()
      failed = failed + 1
    end
    vim.cmd("enew!")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one two three" })
    -- (an edit made, for `.` to have one to repeat)
    local made = pcall(caret.edit, "x")
    local staged = function()
      error("staged, in a key")
    end
    folds.acting = staged
    local folded = { pcall(require("crease.ranges").toggle), pcall(require("crease.ranges").close_all) }
    folds.acting = acting
    vim.api.nvim_replace_termcodes = staged
    local moved = { pcall(caret.motion, "l"), pcall(search.motion, "n") }
    vim.api.nvim_replace_termcodes = termcodes
    vim.api.nvim_get_current_win = staged
    local edited = { pcall(caret.edit, "x"), pcall(caret.again), pcall(caret.visual) }
    vim.api.nvim_get_current_win = current
    local theirs = {
      pcall(caret.motion, "w", function()
        error("the user's own motion")
      end),
    }
    guard.fail = fail
    vim.wait(20, function()
      return false
    end)
    vim.notify = told
    local kept = {}
    for _, name in ipairs({
      "the fold command za",
      "the fold command zC",
      "the caret's motion by l",
      "the search key n",
      "the caret's edit by x",
      "the caret's edit repeated",
      "Visual mode begun from the caret",
      "the caret's motion by w",
    }) do
      kept[#kept + 1] = (guard.errors[name] or ""):find("staged, in a key", 1, true) ~= nil
      guard.errors[name], guard.counts[name] = nil, nil
    end
    check("a fault of the plugin's own in what a key runs: kept under its name, nothing raised, the key failed", {
      made,
      folded,
      moved,
      edited,
      failed,
      kept,
      theirs[1],
      tostring(theirs[2]):find("the user's own motion", 1, true) ~= nil,
    }, {
      true,
      { true, true },
      { true, true },
      { true, true, true },
      7,
      { true, true, true, true, true, true, true, false },
      false,
      true,
    })
    vim.cmd("enew!")
  end
  -- (what is no fault of the plugin's: `r` given up with CTRL-C while its
  -- character is awaited, which Vim says by raising; and an error of
  -- Vim's own for a key that is run, said as Vim says it. Nothing is
  -- raised to the mapping, nothing is kept, and the guard fails no key)
  do
    local guard, caret = require("crease.guard"), require("crease.caret")
    local getcharstr, say, told, fail = vim.fn.getcharstr, guard.say, vim.notify, guard.fail
    local said, failed = {}, 0
    vim.notify = function() end
    guard.fail = function()
      failed = failed + 1
    end
    guard.say = function(err)
      said[#said + 1] = tostring(err):match("E%d+") or tostring(err)
    end
    vim.fn.getcharstr = function()
      error("Keyboard interrupt", 0)
    end
    local given_up = { pcall(caret.edit, "r") }
    vim.fn.getcharstr = getcharstr
    vim.fn.setreg("/", "")
    local refused = { pcall(caret.motion, "n") }
    guard.say, guard.fail = say, fail
    vim.wait(20, function()
      return false
    end)
    vim.notify = told
    check("r given up with CTRL-C, and an error of Vim's own for a key run: nothing raised, nothing kept", {
      given_up,
      refused,
      said,
      guard.errors["the caret's edit by r"] == nil and guard.errors["the caret's motion by n"] == nil,
      failed,
    }, { { true }, { true }, { "E35" }, true, 0 })
    guard.errors["the caret's edit by r"], guard.errors["the caret's motion by n"] = nil, nil
    guard.counts["the caret's edit by r"], guard.counts["the caret's motion by n"] = nil, nil
  end
end)
