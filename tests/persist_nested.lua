-- Folds kept inside closed folds. In the order of the suite: closed again
-- inside them as their file is shown, whichever of them the file names
-- first, three deep, and lines kept that are no fold left waiting
-- (indentation's folds); a fold of the stand-in server's alone, which
-- comes after the fold around it is closed; a line that changes hands as
-- a fold is closed, and the folds closed before it closed once more; not
-- while text is typed; kept from a window as they lie in it, each before
-- the fold that holds it, a search's visited folds among them, and closed
-- as they were left when the file is shown again; found again where the
-- fold around them is, once lines have moved; two folds on the very same
-- lines; a window that folds another way, looked into at no save and
-- nothing opened in it; a save while text is typed. (Among them one fold
-- kept that is not inside another: it waits for a fold, no server about,
-- and is staged as the rest are.)
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local ranges = require("crease.ranges")
  local folds = require("crease.window.folds")
  local persist = require("crease.persist")
  local applying = require("crease.persist.apply")
  local options = require("crease.window.options")
  require("crease").setup()
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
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
  --- Where what is kept for a file is written.
  local function state_of(file)
    return vim.fn.stdpath("state") .. "/crease/" .. file:gsub("[/\\:]", "%%") .. ".json"
  end
  --- What is kept for the file.
  local function kept(file)
    if vim.fn.filereadable(state_of(file)) == 0 then
      return "nothing"
    end
    return spans(vim.json.decode(table.concat(vim.fn.readfile(state_of(file)), "\n")))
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
  --- order.
  local function file_kept(name, text, named)
    local file = dir .. "/" .. name
    vim.fn.writefile(text, file)
    local saved = {}
    for _, r in ipairs(named) do
      saved[#saved + 1] = entry_of(text, r[1], r[2])
    end
    vim.fn.mkdir(vim.fn.fnamemodify(state_of(file), ":h"), "p")
    vim.fn.writefile({ vim.json.encode(saved) }, state_of(file))
    return file
  end
  --- The same with nothing kept for it.
  local function file_new(name, text)
    local file = file_kept(name, text, {})
    vim.fn.delete(state_of(file))
    return file
  end
  --- The file shown.
  local function show(file)
    vim.cmd.edit(vim.fn.fnameescape(file))
  end
  --- And its folds kept given the time to be closed again.
  local function show_kept(file)
    show(file)
    t.wait(400)
  end
  --- The window's folds made by hand, by this command: it folds another
  --- way than the plugin's from here on.
  local function fold_by_hand(command)
    vim.cmd("setlocal foldmethod=manual")
    vim.cmd("normal! zE")
    vim.cmd(command)
  end
  --- And undone: the folds made by hand deleted, the window folding the
  --- plugin's way again.
  local function unfold_by_hand()
    vim.cmd("normal! zE")
    vim.cmd("setlocal foldmethod=expr")
  end

  -- A fold kept inside another, the outer one named first: that one is
  -- closed first, and opened again for the inner one. (No server here:
  -- indentation folds.)
  local nested_text = { "a", "\tb", "\t\tc", "\t\td", "\te", "f" }
  local nested = file_kept("nested.txt", nested_text, { { 2, 5 }, { 3, 4 } })
  show_kept(nested)
  check("kept with the outer fold first: the outer fold is closed", closed(), "2..5")
  check("and the inner one inside it: the outer one was opened for it", closed(true), "2..5 3..4")
  vim.cmd("normal! 2Gzo")
  check("the outer one opened, the inner one shows closed", closed(), "3..4")
  persist.save(0)
  check("it is kept once, as a closed fold", kept(nested), "3..4")
  vim.cmd("normal! zR")
  persist.save(0)
  check("and opened, it is no longer kept", kept(nested), "nothing")
  vim.cmd("bwipeout!")
  -- written inner first, both are closed again
  file_kept("nested.txt", nested_text, { { 3, 4 }, { 2, 5 } })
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
  local none = file_kept("none.txt", nested_text, { { 2, 5 }, { 4, 5 } })
  show_kept(none)
  check("lines kept that are no fold, inside a closed fold: that one is closed again, and nothing else", {
    closed(),
    closed(true),
  }, { "2..5", "2..5" })
  persist.save(0)
  check("and they go on waiting", kept(none), "4..5 2..5")
  vim.cmd("bwipeout!")

  -- A fold kept that has no fold yet, closed by hand once it has one and
  -- before it is closed for its file. (Indented by four columns: no fold
  -- while 'shiftwidth' is 8.)
  local late = file_kept("late.txt", { "a", "    b", "    c", "d" }, { { 2, 3 } })
  show(late)
  assert(vim.fn.foldlevel(2) == 0, "a fold from the start")
  vim.bo.shiftwidth = 4
  vim.cmd("normal! zx")
  vim.cmd("normal! 2Gzc")
  persist.save(0)
  check("a fold kept that had nothing to close, then closed by hand: kept once, as a closed fold", {
    closed(),
    kept(late),
  }, { "2..3", "2..3" })
  vim.cmd("bwipeout!")

  -- A fold of the server's alone, kept inside a fold that is there before
  -- the server answers: that one is closed by then, and is opened for it.
  -- (By its indentation the file has 2..5; the server names it, and 3..4
  -- inside it. The stand-in's ranges count lines from 0, the folds kept
  -- from 1.)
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
  vim.cmd("bwipeout!")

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
  vim.cmd("bwipeout!")
  -- And one closed in plain sight, then covered by the next: 13..15, the
  -- branch of an inner chain, then 11..15, that chain. 4..6, a branch of
  -- the chain around, is closed after them, and its claim has what holds
  -- both worked out again: 13..15, hidden by then, comes out of that open,
  -- and is closed once more as well.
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
  vim.cmd("bwipeout!")

  -- While text is typed no fold is opened for one that it hides: a fold
  -- with no line of its own would not close again before the typing ends.
  -- In a Neovim of its own, the keys really typed, and `apply` called as
  -- the closing of a file's folds calls it (the folds kept are switched
  -- off there: the closing is the check's own).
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
    -- (inside closed folds too once no text is typed: the plugin itself looks into none while it is)
    for _, fold in ipairs(require("crease.window.folds").closed(0, vim.api.nvim_get_mode().mode == "n")) do
      closed[#closed + 1] = fold.start .. ".." .. fold.stop
    end
    return { vim.api.nvim_get_mode().mode, applied[1] == true, table.concat(closed, " ") }
  ]]
  restoring.typed("i")
  check(
    "while text is typed a fold kept that a closed fold hides waits, and nothing is opened",
    restoring.lua(asked, entry_of(nested_text, 3, 4)),
    { "i", false, "2..5" }
  )
  restoring.typed("<Esc>")
  check(
    "asked again once the typing is over, it is closed inside the fold that hides it",
    restoring.lua(asked, entry_of(nested_text, 3, 4)),
    { "n", true, "2..5 3..4" }
  )

  -- What is closed inside a closed fold is kept too, each fold before the
  -- one that holds it and the rest in the file's order; and looking for
  -- it leaves the window as it was.
  local saved = file_new("saved.txt", { "a", "\tb", "\t\tc", "\t\t\td", "\t\t\te", "\t\tf", "\tg", "h", "\ti", "\tj" })
  show(saved)
  vim.cmd("normal! zR")
  vim.cmd("normal! 4Gzc")
  vim.cmd("normal! 3Gzc")
  vim.cmd("normal! 2Gzc")
  vim.cmd("normal! 9Gzc")
  local view = vim.fn.winsaveview()
  persist.save(0)
  check(
    "folds closed inside closed folds are kept, each before the fold that holds it",
    kept(saved),
    "4..5 3..6 2..7 9..10"
  )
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
    kept(saved),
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
  show(moved)
  vim.cmd("normal! zR")
  vim.cmd("normal! 8Gzc")
  vim.cmd("normal! 11Gzc")
  vim.cmd("normal! 7Gzc")
  persist.save(0)
  assert(kept(moved) == "8..9 11..12 7..13", "not kept: " .. kept(moved))
  local kept_before = vim.fn.readfile(state_of(moved))
  vim.cmd("bwipeout!")
  --- The file shown again with `lines` in it and the same folds kept:
  --- what is closed, and what is kept at a save then.
  local function shown_with(lines)
    vim.fn.writefile(kept_before, state_of(moved))
    vim.fn.writefile(lines, moved)
    show_kept(moved)
    local found = closed(true)
    persist.save(0)
    local again = kept(moved)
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
    kept(waits),
  }, { "6..9", "8..9 6..9" })
  vim.cmd("normal! zR")
  vim.cmd("bwipeout!")

  -- two folds on the very same lines, both closed: the look inside them
  -- as their file's folds are kept leaves both closed
  local twins = file_new("twins.txt", { "a", "\t\tb", "\t\tc", "d" })
  show(twins)
  vim.cmd("normal! zR")
  vim.cmd("normal! 2Gzc")
  vim.cmd("normal! 2Gzc")
  persist.save(0)
  local opens = 0
  while vim.fn.foldclosed(2) ~= -1 and opens < 9 do
    vim.cmd("normal! 2Gzo")
    opens = opens + 1
  end
  check("two folds on the same lines, both closed: kept as one, and both closed still", { kept(twins), opens }, {
    "2..3",
    2,
  })
  vim.cmd("bwipeout!")

  -- A window that does not fold the plugin's way is not looked into: a
  -- fold with no line of its own (made by hand over two open ones) would
  -- not close again.
  local hand = file_new("hand.txt", { "a", "b", "c", "d", "e", "f", "g", "h", "i" })
  show(hand)
  fold_by_hand("2,4fold | 2foldopen | 5,8fold | 5foldopen | 2,8fold")
  assert(closed() == "2..8", "not made by hand: " .. closed())
  persist.save(0)
  check("folds made by hand, one with no line of its own closed: a save leaves it closed, and keeps it", {
    closed(),
    kept(hand),
  }, { "2..8", "2..8" })
  unfold_by_hand()
  vim.cmd("bwipeout!")
  -- Nor is a closed fold opened there for a fold kept that it hides: the
  -- fold kept waits, and the fold that hides it stays closed. (`apply`
  -- called as the closing of a file's folds calls it.)
  local letters = { "a", "b", "c", "d", "e", "f", "g", "h", "i" }
  -- (2..8, a fold with no line of its own, closed over 6..7)
  local hidden = "2,4fold | 2foldopen | 5,8fold | 5foldopen | 6,7fold | 6foldopen | 2,8fold"
  local byhand = file_new("byhand.txt", letters)
  show(byhand)
  fold_by_hand(hidden)
  assert(closed() == "2..8", "not made by hand: " .. closed())
  local reached = {}
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  applying.apply(buf, win, { entry_of(letters, 6, 7) }, reached)
  check(
    "in a window that folds another way no closed fold is opened for a fold kept: it waits, the fold stays closed",
    { reached[1] == true, closed() },
    { false, "2..8" }
  )
  unfold_by_hand()
  vim.cmd("bwipeout!")
  -- And as its file is shown, the fold that hides it named first: the
  -- fold kept waits, and stays kept. (The file has no folds until they are
  -- made by hand; they are closed again a moment later. A window that does
  -- fold the plugin's way is the current one by then: the closing is done
  -- in the file's window, whichever is current.)
  local beside = file_new("beside.txt", { "a", "\tb", "\tc", "d" })
  local shownhand = file_kept("shownhand.txt", letters, { { 2, 8 }, { 6, 7 } })
  show(beside)
  vim.cmd("split " .. vim.fn.fnameescape(shownhand))
  fold_by_hand(hidden)
  vim.cmd("wincmd p")
  assert(options.ours(), "the window beside does not fold the plugin's way")
  t.wait(400)
  vim.cmd("wincmd p")
  assert(vim.fn.expand("%:t") == "shownhand.txt", "not back in the file's window: " .. vim.fn.expand("%:t"))
  local left = closed()
  persist.save(0)
  check(
    "the same as its file is shown: the fold that hides it is closed still, and the fold kept is kept, waiting",
    { left, kept(shownhand) },
    { "2..8", "6..7 2..8" }
  )
  unfold_by_hand()
  vim.cmd("bwipeout!") -- (the file's buffer, then the one beside it)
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
