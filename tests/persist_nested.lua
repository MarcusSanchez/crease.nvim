-- Folds kept inside closed folds: closed again inside them when their
-- file is shown, whichever of them the file names first and wherever
-- their lines have got to, and kept from a window as they lie in it. On
-- indentation's folds mostly; on the stand-in server where a fold is the
-- server's alone and comes after the fold around it is closed. (With them
-- one fold kept that waits for a fold with no server about.)
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local ranges = require("crease.ranges")
  local folds = require("crease.window.folds")
  local persist = require("crease.persist")
  require("crease").setup()
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local state ---@type string the file that holds what is kept for the file last staged
  local server = standin.new()
  vim.filetype.add({ extension = { sfx = "standinft" } })
  server.enable({ "standinft" })

  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local function known()
    return ranges.has(0) and spans(ranges.ranges(0)) or "none"
  end
  --- What is kept for the file.
  local function kept()
    if vim.fn.filereadable(state) == 0 then
      return "nothing"
    end
    return spans(vim.json.decode(table.concat(vim.fn.readfile(state), "\n")))
  end
  --- Let the server answer, and wait for its folds.
  local function answer()
    server.held = false
    vim.wait(2000, function()
      server.release()
      return ranges.has(0)
    end, 10)
    t.wait(30)
  end
  local function done()
    answer()
    vim.cmd("bwipeout!")
  end
  --- What is closed in the window: with `deep`, inside closed folds too.
  local function closed(deep)
    return spans(folds.closed(0, deep))
  end
  --- A fold kept as its file holds one: these lines of `text`.
  local function entry_of(text, start, stop)
    return {
      start = start,
      stop = stop,
      head = text[start],
      hash = vim.fn.sha256(table.concat(text, "\n", start, stop)),
    }
  end
  --- A file of its own with this text, its folds kept as named, in that
  --- order. What `kept` tells of is this file's from here on.
  local function file_kept(name, text, named)
    local file = dir .. "/" .. name
    vim.fn.writefile(text, file)
    local saved = {}
    for _, r in ipairs(named) do
      saved[#saved + 1] = entry_of(text, r[1], r[2])
    end
    state = vim.fn.stdpath("state") .. "/crease/" .. file:gsub("[/\\:]", "%%") .. ".json"
    vim.fn.mkdir(vim.fn.fnamemodify(state, ":h"), "p")
    vim.fn.writefile({ vim.json.encode(saved) }, state)
    return file
  end
  --- The same with nothing kept for it.
  local function file_new(name, text)
    local file = file_kept(name, text, {})
    vim.fn.delete(state)
    return file
  end
  --- The file shown, and its folds kept given the time to be closed again.
  local function show_kept(file)
    vim.cmd.edit(vim.fn.fnameescape(file))
    t.wait(400)
  end

  -- A fold kept inside another, the outer one named first: that one is
  -- closed first, and opened again for the inner one. (No server here:
  -- indentation folds.)
  local lines = { "a", "\tb", "\t\tc", "\t\td", "\te", "f" }
  local nested = file_kept("nested.txt", lines, { { 2, 5 }, { 3, 4 } })
  show_kept(nested)
  check("kept with the outer fold first: the outer fold is closed", closed(), "2..5")
  check("and the inner one inside it: the outer one was opened for it", closed(true), "2..5 3..4")
  vim.cmd("normal! 2Gzo")
  check("the outer one opened, the inner one shows closed", closed(), "3..4")
  persist.save(0)
  check("it is kept once, as a closed fold", kept(), "3..4")
  vim.cmd("normal! zR")
  persist.save(0)
  check("and opened, it is no longer kept", kept(), "nothing")
  vim.cmd("bwipeout!")
  -- written inner first, both are closed again
  file_kept("nested.txt", lines, { { 3, 4 }, { 2, 5 } })
  show_kept(nested)
  vim.cmd("normal! 2Gzo")
  check("written inner first, the inner one is closed inside the outer one", closed(), "3..4")
  vim.cmd("bwipeout!")

  -- three deep, the outermost named first: each fold around is opened for
  -- the next one, and closed again
  local three = file_kept(
    "three.txt",
    { "a", "\tb", "\t\tc", "\t\t\td", "\t\t\te", "\t\tf", "\tg", "h" },
    { { 2, 7 }, { 3, 6 }, { 4, 5 } }
  )
  show_kept(three)
  check("three deep, the outermost first: all three are closed again", {
    closed(),
    closed(true),
  }, { "2..7", "2..7 3..6 4..5" })
  vim.cmd("normal! 2Gzo")
  vim.cmd("normal! 3Gzo")
  check("and opened one by one, the innermost shows closed", closed(), "4..5")
  vim.cmd("bwipeout!")
  -- text kept that is found inside a closed fold, with no fold of exactly
  -- its lines: the fold around it is closed again, and that is all
  local none = file_kept("none.txt", { "a", "\tb", "\t\tc", "\t\td", "\te", "f" }, { { 2, 5 }, { 4, 5 } })
  show_kept(none)
  check("lines kept that are no fold, inside a closed fold: that one is closed again, and nothing else", {
    closed(),
    closed(true),
  }, { "2..5", "2..5" })
  persist.save(0)
  check("and they go on waiting", kept(), "4..5 2..5")
  vim.cmd("bwipeout!")

  -- A fold kept that has no fold yet, closed by hand once it has one and
  -- before it is closed for its file. (Indented by four columns: no fold
  -- while 'shiftwidth' is 8.)
  local late = file_kept("late.txt", { "a", "    b", "    c", "d" }, { { 2, 3 } })
  vim.cmd.edit(vim.fn.fnameescape(late))
  assert(vim.fn.foldlevel(2) == 0, "a fold from the start")
  vim.bo.shiftwidth = 4
  vim.cmd("normal! zx")
  vim.cmd("normal! 2Gzc")
  persist.save(0)
  check("a fold kept that had nothing to close, then closed by hand: kept once, as a closed fold", {
    closed(),
    kept(),
  }, { "2..3", "2..3" })
  vim.cmd("bwipeout!")

  -- A fold of the server's alone, kept inside a fold that is there before
  -- the server answers: that one is closed by then, and is opened for it.
  -- (By its indentation the file has 2..5; the server names it, and 3..4
  -- inside it.)
  server.ranges = standin.ranges({ { 1, 4 }, { 2, 3 } })
  server.held = true
  local inside = file_kept("inside.sfx", { "a", "\tb", "\tc", "\td", "\te", "f" }, { { 3, 4 }, { 2, 5 } })
  show_kept(inside)
  check("before the server answers the outer fold is closed, and the inner one has no fold", {
    known(),
    closed(true),
  }, { "none", "2..5" })
  answer()
  check("the server answers: its fold kept inside a closed one is closed inside it", {
    known(),
    closed(),
    closed(true),
  }, { "2..5 3..4", "2..5", "2..5 3..4" })
  vim.cmd("normal! 2Gzo")
  check("and shows closed once the outer one is opened", closed(), "3..4")
  done()

  -- Two folds of the server's kept inside one closed fold, the second with
  -- a line it shares with its neighbour (the branches of an if and its
  -- else): that line changes hands as it is closed, and the folds around
  -- are worked out again. The first stays closed.
  server.ranges = standin.ranges({ { 0, 14 }, { 1, 13 }, { 1, 3 }, { 3, 6 }, { 6, 12 }, { 8, 11 } })
  server.held = true
  local chain = file_kept("chain.sfx", {
    "fn f() {",
    "\tif a {",
    "\t\tone",
    "\t} else if b {",
    "\t\ttwo",
    "\t\tmore",
    "\t} else {",
    "\t\tthree",
    "\t\tif c {",
    "\t\t\tx",
    "\t\t\ty",
    "\t\t}",
    "\t}",
    "\tafter",
    "}",
  }, { { 9, 12 }, { 4, 7 } })
  show_kept(chain)
  vim.cmd("normal! 2Gzc")
  assert(known() == "none" and closed(true) == "2..14", "not staged: " .. known())
  answer()
  check("the server answers: both are closed inside it, the second having claimed its line", {
    closed(),
    closed(true),
  }, { "2..14", "2..14 4..7 9..12" })
  done()
  -- And one closed in plain sight, then covered by the next: the branch of
  -- an inner chain, then that chain. A branch of the chain around is
  -- closed after them, and its claim has what holds both worked out
  -- again: the first, hidden by then, comes out of that open, and is
  -- closed once more as well.
  server.ranges = standin.ranges({
    { 0, 17 },
    { 1, 3 },
    { 3, 5 },
    { 5, 16 },
    { 6, 15 },
    { 7, 9 },
    { 10, 12 },
    { 12, 14 },
    { 10, 14 },
  })
  server.held = true
  local covered = file_kept("covered.sfx", {
    "fn f() {",
    "\tif a {",
    "\t\tone",
    "\t} else if b {",
    "\t\ttwo",
    "\t} else {",
    "\t\tif c {",
    "\t\t\tif d {",
    "\t\t\t\tx",
    "\t\t\t}",
    "\t\t\tif e {",
    "\t\t\t\ty",
    "\t\t\t} else {",
    "\t\t\t\tz",
    "\t\t\t}",
    "\t\t}",
    "\t}",
    "}",
  }, { { 13, 15 }, { 11, 15 }, { 4, 6 } })
  show_kept(covered)
  answer()
  check("a fold closed, covered by the next, and opened by a third one's claim is closed once more", {
    closed(),
    closed(true),
  }, { "4..6 11..15", "4..6 11..15 13..15" })
  done()

  -- While text is typed no fold is opened for one that it hides: a fold
  -- with no line of its own would not close again before the typing ends.
  -- In a Neovim of its own, the keys really typed, and the closing asked
  -- for as a file's folds are closed again.
  local restoring = lib.child({ init = 'require("crease").setup({ persist = { enabled = false } })' })
  restoring.lua(
    [[
      vim.cmd.edit(...)
      vim.cmd("normal! 2Gzc")
      vim.cmd("normal! 6G")
    ]],
    nested
  )
  local asked = [[
    local applied = {}
    local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
    require("crease.persist.apply").apply(buf, win, { ... }, applied)
    local closed = {}
    for _, fold in ipairs(require("crease.window.folds").closed(0, vim.api.nvim_get_mode().mode == "n")) do
      closed[#closed + 1] = fold.start .. ".." .. fold.stop
    end
    return { vim.api.nvim_get_mode().mode, applied[1] == true, table.concat(closed, " ") }
  ]]
  restoring.typed("i")
  check(
    "while text is typed a fold kept that a closed fold hides waits, and nothing is opened",
    restoring.lua(asked, entry_of(lines, 3, 4)),
    { "i", false, "2..5" }
  )
  restoring.typed("<Esc>")
  check(
    "asked again once the typing is over, it is closed inside the fold that hides it",
    restoring.lua(asked, entry_of(lines, 3, 4)),
    { "n", true, "2..5 3..4" }
  )

  -- What is closed inside a closed fold is kept too, each fold before the
  -- one that holds it and the rest in the file's order; and looking for
  -- it leaves the window as it was.
  local saved = file_new("saved.txt", { "a", "\tb", "\t\tc", "\t\t\td", "\t\t\te", "\t\tf", "\tg", "h", "\ti", "\tj" })
  vim.cmd.edit(vim.fn.fnameescape(saved))
  vim.cmd("normal! zR")
  vim.cmd("normal! 4Gzc")
  vim.cmd("normal! 3Gzc")
  vim.cmd("normal! 2Gzc")
  vim.cmd("normal! 9Gzc")
  local view = vim.fn.winsaveview()
  persist.save(0)
  check("folds closed inside closed folds are kept, each before the fold that holds it", kept(), "4..5 3..6 2..7 9..10")
  check("and the window is as it was: the same folds closed, the same view", {
    closed(),
    closed(true),
    vim.deep_equal(vim.fn.winsaveview(), view),
  }, { "2..7 9..10", "2..7 3..6 4..5 9..10", true })
  vim.cmd("bwipeout!")
  show_kept(saved)
  check("the file shown again, they are closed as they were left", closed(true), "2..7 3..6 4..5 9..10")
  vim.cmd("normal! 2Gzo")
  check("the outermost opened, the next shows closed", closed(), "3..6 9..10")
  -- a fold that a search has opened for the moment counts as closed, and
  -- is listed with the search's folds, not where it lies: the order
  -- written is the same
  vim.cmd("normal! zR")
  vim.cmd("normal! 3Gzc")
  local visiting = folds.visiting
  folds.visiting = function()
    return { { start = 2, stop = 7 }, { start = 4, stop = 5 } }
  end
  persist.save(0)
  folds.visiting = visiting
  check(
    "with folds that only count as closed among them, each is still before the fold that holds it",
    kept(),
    "4..5 3..6 2..7"
  )
  vim.cmd("normal! zR")
  vim.cmd("bwipeout!")

  -- A fold kept inside another, and text like its own earlier in the file
  -- (a short block that two functions have): lines put above them while
  -- the file was away. It is found where the fold around it is found, not
  -- at the first text like it.
  local alike =
    { "a", "\tx", "\t\ty", "\t\ty", "\tz", "b", "\tw", "\t\ty", "\t\ty", "\tv", "\t\ty", "\t\ty", "\tz", "c" }
  local moved = file_new("moved.txt", alike)
  vim.cmd.edit(vim.fn.fnameescape(moved))
  vim.cmd("normal! zR")
  vim.cmd("normal! 8Gzc")
  vim.cmd("normal! 11Gzc")
  vim.cmd("normal! 7Gzc")
  persist.save(0)
  assert(kept() == "8..9 11..12 7..13", "not kept: " .. kept())
  local entries = vim.fn.readfile(state)
  vim.cmd("bwipeout!")
  --- The file shown again with `lines` in it and the same folds kept:
  --- what is closed, and what is kept at a save then.
  local function shown_with(lines)
    vim.fn.writefile(entries, state)
    vim.fn.writefile(lines, moved)
    show_kept(moved)
    local found = closed(true)
    persist.save(0)
    local again = kept()
    vim.cmd("normal! zR")
    vim.cmd("bwipeout!")
    return { found, again }
  end
  local above = vim.list_extend({ "new" }, alike)
  check(
    "two folds kept inside another, lines put above: each closed inside it, none at the text like it",
    shown_with(above),
    {
      "8..14 9..10 12..13",
      "9..10 12..13 8..14",
    }
  )
  local changed = vim.deepcopy(alike)
  changed[13] = "\tz changed"
  check(
    "the fold around them changed and not found: they are not found either, and nothing is closed",
    shown_with(changed),
    {
      "",
      "nothing",
    }
  )
  check(
    "the fold around them changed and lines put above: nothing is closed, at the text like them neither",
    shown_with(vim.list_extend({ "new" }, changed)),
    { "", "nothing" }
  )
  -- and one kept inside another that has no fold of its own lines, and
  -- waits: it is written again where the fold around it is now
  local waits = file_kept("waits.txt", { "p", "\t\td", "\te", "a", "\tb", "\t\tc", "\t\td", "\te", "f" }, {
    { 7, 8 },
    { 5, 8 },
  })
  vim.fn.writefile({ "new", "p", "\t\td", "\te", "a", "\tb", "\t\tc", "\t\td", "\te", "f" }, waits)
  show_kept(waits)
  persist.save(0)
  check("a fold kept inside another that still waits, lines put above: written where it lies now", {
    closed(true),
    kept(),
  }, { "6..9", "8..9 6..9" })
  vim.cmd("normal! zR")
  vim.cmd("bwipeout!")

  -- two folds on the very same lines, both closed: the look inside them
  -- as their file's folds are kept leaves both closed
  local twins = file_new("twins.txt", { "a", "\t\tb", "\t\tc", "d" })
  vim.cmd.edit(vim.fn.fnameescape(twins))
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.cmd("normal! 2Gzc")
  persist.save(0)
  local opens = 0
  while vim.fn.foldclosed(2) ~= -1 and opens < 9 do
    vim.cmd("normal! 2Gzo")
    opens = opens + 1
  end
  check("two folds on the same lines, both closed: kept as one, and both closed still", { kept(), opens }, {
    "2..3",
    2,
  })
  vim.cmd("bwipeout!")

  -- A window that does not fold the plugin's way is not looked into: a
  -- fold with no line of its own (made by hand over two open ones) would
  -- not close again.
  local hand = file_new("hand.txt", { "a", "b", "c", "d", "e", "f", "g", "h", "i" })
  vim.cmd.edit(vim.fn.fnameescape(hand))
  vim.cmd("setlocal foldmethod=manual")
  vim.cmd("normal! zE")
  vim.cmd("2,4fold | 2foldopen | 5,8fold | 5foldopen | 2,8fold")
  assert(closed() == "2..8", "not made by hand: " .. closed())
  persist.save(0)
  check("folds made by hand, one with no line of its own closed: a save leaves it closed, and keeps it", {
    closed(),
    kept(),
  }, { "2..8", "2..8" })
  vim.cmd("normal! zE")
  vim.cmd("setlocal foldmethod=expr")
  vim.cmd("bwipeout!")
  -- Nor is a closed fold opened there for a fold kept that it hides: the
  -- fold kept waits, and the fold that hides it stays closed. (The closing
  -- asked for as a file's folds are closed again.)
  local letters = { "a", "b", "c", "d", "e", "f", "g", "h", "i" }
  local byhand = file_new("byhand.txt", letters)
  vim.cmd.edit(vim.fn.fnameescape(byhand))
  vim.cmd("setlocal foldmethod=manual")
  vim.cmd("normal! zE")
  vim.cmd("2,4fold | 2foldopen | 5,8fold | 5foldopen | 6,7fold | 6foldopen | 2,8fold")
  assert(closed() == "2..8", "not made by hand: " .. closed())
  local reached = {}
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  require("crease.persist.apply").apply(buf, win, { entry_of(letters, 6, 7) }, reached)
  check(
    "in a window that folds another way no closed fold is opened for a fold kept: it waits, the fold stays closed",
    { reached[1] == true, closed() },
    { false, "2..8" }
  )
  vim.cmd("normal! zE")
  vim.cmd("setlocal foldmethod=expr")
  vim.cmd("bwipeout!")
  -- And as its file is shown, the fold that hides it named first: the
  -- fold kept waits, and stays kept. (The file has no folds until they are
  -- made by hand; they are closed again a moment later, and a window that
  -- does fold the plugin's way is the current one by then.)
  local beside = file_new("beside.txt", { "a", "\tb", "\tc", "d" })
  local shownhand = file_kept("shownhand.txt", letters, { { 2, 8 }, { 6, 7 } })
  vim.cmd.edit(vim.fn.fnameescape(beside))
  vim.cmd("split " .. vim.fn.fnameescape(shownhand))
  vim.cmd("setlocal foldmethod=manual")
  vim.cmd("normal! zE")
  vim.cmd("2,4fold | 2foldopen | 5,8fold | 5foldopen | 6,7fold | 6foldopen | 2,8fold")
  vim.cmd("wincmd p")
  assert(require("crease.window.options").ours(), "the window beside does not fold the plugin's way")
  t.wait(400)
  vim.cmd("wincmd p")
  assert(vim.fn.expand("%:t") == "shownhand.txt", "not back in the file's window: " .. vim.fn.expand("%:t"))
  local left = closed()
  persist.save(0)
  check(
    "the same as its file is shown: the fold that hides it is closed still, and the fold kept is kept, waiting",
    { left, kept() },
    { "2..8", "6..7 2..8" }
  )
  vim.cmd("normal! zE")
  vim.cmd("setlocal foldmethod=expr")
  vim.cmd("bwipeout!")
  vim.cmd("bwipeout!")

  -- A save while text is typed opens no fold to look into it either: a
  -- fold with no line of its own (the chain of an if and its else) would
  -- not close again before the typing ends. The folds in plain sight
  -- alone are kept then, and what is closed inside them again at the next
  -- save. In a Neovim of its own, the keys really typed.
  local saving = lib.child({ init = 'require("crease").setup()' })
  saving.lua(
    [[
      local here, file = ...
      local standin = dofile(here .. "/helpers/server.lua")
      local text = { "fn g() {", "  y", "}", "", "fn f() {", "  if a {", "    one", "  } else if b {", "    two" }
      vim.list_extend(text, { "    more", "  } else {", "    three", "    if c { x }", "  }", "  after", "}" })
      vim.fn.writefile(text, file)
      vim.cmd.edit(file)
      local server = standin.new()
      server.ranges = standin.ranges({ { 0, 1 }, { 4, 14 }, { 5, 6 }, { 7, 9 }, { 10, 12 } })
      server.attach(0)
      vim.wait(2000, function()
        return require("crease.ranges").has(0)
      end, 10)
      vim.cmd("normal! zR")
      local folds = require("crease.window.folds")
      vim.api.nvim_win_set_cursor(0, { 9, 0 })
      require("crease.ranges").close() -- (the branch, by the plugin's own command: it claims its shared line)
      assert(folds.close_exact(6, 14) and folds.close_exact(1, 3), "the chain did not close")
      vim.cmd("normal! 4G")
      --- The mode; what is closed in plain sight; what is kept for the file after a save.
      function Saved()
        require("crease.persist").save(0)
        local closed, kept = {}, {}
        for _, fold in ipairs(folds.closed(0)) do
          closed[#closed + 1] = fold.start .. ".." .. fold.stop
        end
        local file = require("crease.persist.file").state_file(0)
        for _, fold in ipairs(vim.json.decode(table.concat(vim.fn.readfile(file), "\n"))) do
          kept[#kept + 1] = fold.start .. ".." .. fold.stop
        end
        return { vim.api.nvim_get_mode().mode, table.concat(closed, " "), table.concat(kept, " ") }
      end
    ]],
    here,
    dir .. "/typed.txt"
  )
  check("a branch closed inside its closed chain is kept, before the chain", saving.lua("return Saved()"), {
    "n",
    "1..3 6..14",
    "1..3 8..11 6..14",
  })
  saving.typed("A")
  check(
    "a save while text is typed opens no fold: the chain stays closed, and the folds in plain sight alone are kept",
    saving.lua("return Saved()"),
    { "i", "1..3 6..14", "1..3 6..14" }
  )
  saving.typed("<Esc>")
  check("the typing over, a save keeps what is closed inside them again", saving.lua("return Saved()"), {
    "n",
    "1..3 6..14",
    "1..3 8..11 6..14",
  })
end)
