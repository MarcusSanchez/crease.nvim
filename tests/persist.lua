-- Closed folds survive leaving Neovim, anchored to the text they hide. Each
-- session here is a Neovim of its own, started on the file the way someone
-- starts theirs; they share this suite's state directory.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check

  --- A Neovim with the plugin set up, started on `file`.
  local function session(file)
    return lib.child({ init = 'require("crease").setup()', args = { file } })
  end
  --- Wait until the Lua `code` says true in the child, or five seconds.
  local function settled(child, code)
    vim.wait(5000, function()
      return child.lua(code)
    end, 20)
  end
  -- (in a child) the first indented line of the block named
  local block = [[
    local function block(name)
      return vim.fn.search("^block " .. name .. "$", "nw") + 1
    end
  ]]

  -- Three indented blocks. The first session closes blocks one and three
  -- and leaves. Then lines are put before them (everything moves down) and
  -- a line inside block three is changed. The second session is to find
  -- block one closed at its new place, block three open (its text
  -- changed), block two untouched.
  local lines = {}
  for _, name in ipairs({ "one", "two", "three" }) do
    lines[#lines + 1] = "block " .. name
    for i = 1, 9 do
      lines[#lines + 1] = "\t" .. name .. " line " .. i
    end
  end
  vim.fn.writefile(lines, "folds.txt")

  local first = session("folds.txt")
  local closed = first.lua(block .. [[
    vim.cmd(("normal! %dGzc"):format(block("one")))
    vim.cmd(("normal! %dGzc"):format(block("three")))
    return { vim.fn.foldclosed(block("one")) ~= -1, vim.fn.foldclosed(block("three")) ~= -1 }
  ]])
  check("first session: block one closed", closed[1], true)
  check("first session: block three closed", closed[2], true)
  first.stop()

  local moved = { "new header", "another", "third" }
  for _, line in ipairs(lines) do
    moved[#moved + 1] = line == "\tthree line 5" and "\tthree line 5 EDITED" or line
  end
  assert(#moved == #lines + 3 and not vim.deep_equal(vim.list_slice(moved, 4), lines), "the file was not changed")
  vim.fn.writefile(moved, "folds.txt")

  local second = session("folds.txt")
  settled(second, block .. [[return vim.fn.foldclosed(block("one")) ~= -1]])
  local now = second.lua(block .. [[
    local one = block("one")
    return {
      vim.fn.foldclosed(one) - one,
      vim.fn.foldclosedend(one) - one,
      vim.fn.foldclosed(block("two")),
      vim.fn.foldclosed(block("three")),
      vim.fn.foldclosed(1),
    }
  ]])
  check("second session: block one closed at its shifted position", now[1], 0)
  check("second session: block one fold spans its 9 lines", now[2], 8)
  check("second session: block two still open", now[3], -1)
  check("second session: block three open (edited, not re-folded)", now[4], -1)
  check("second session: prepended lines unfolded", now[5], -1)
  second.stop()

  -- Past this point each case has a file of its own, of the same three
  -- blocks.
  local function file(name)
    vim.fn.writefile(lines, name)
    return name
  end
  --- (in a child) close the block named; whether it is closed
  local close = block
    .. [[
    vim.cmd(("normal! %dGzc"):format(block(...)))
    return vim.fn.foldclosed(block(...)) ~= -1
  ]]
  --- Whether the block named is closed in the child's current window.
  local function closed(child, name)
    return child.lua(block .. [[return vim.fn.foldclosed(block(...)) ~= -1]], name)
  end
  --- The same, once it has had the time to be closed again.
  local function restored(child, name)
    vim.wait(5000, function()
      return closed(child, name)
    end, 20)
    return closed(child, name)
  end
  --- Where a file of this directory has its folds kept, unless the
  --- options say otherwise.
  local function state_of(name, dir)
    local path = vim.uv.cwd() .. "/" .. name
    return (dir or (vim.fn.stdpath("state") .. "/crease")) .. "/" .. path:gsub("[/\\:]", "%%") .. ".json"
  end
  local function kept(name, dir)
    return vim.fn.filereadable(state_of(name, dir)) == 1
  end
  --- What is kept for a file, as "2..10 12..20", by the lines.
  local function spans_kept(name)
    if not kept(name) then
      return "nothing"
    end
    local list = vim.json.decode(table.concat(vim.fn.readfile(state_of(name)), "\n"))
    table.sort(list, function(a, b)
      return a.start < b.start
    end)
    return table.concat(
      vim.tbl_map(function(fold)
        return fold.start .. ".." .. fold.stop
      end, list),
      " "
    )
  end
  --- A session on the file that closes the block named and leaves.
  local function leave_closed(name, block_name, init)
    local child = lib.child({ init = init or 'require("crease").setup()', args = { name } })
    assert(child.lua(close, block_name), name .. ": block " .. block_name .. " did not close")
    child.stop()
  end

  check("the folds of a file are kept in a file named by its path", kept("folds.txt"), true)

  -- the directory is the user's to choose, and may name a variable
  vim.env.CREASE_KEPT = vim.uv.cwd() .. "/kept"
  leave_closed(file("dir.txt"), "one", 'require("crease").setup({ persist = { dir = "$CREASE_KEPT/state" } })')
  check("the directory of the options is where folds are kept, a variable in it read", {
    kept("dir.txt", vim.env.CREASE_KEPT .. "/state"),
    kept("dir.txt"),
    vim.fn.isdirectory("$CREASE_KEPT"),
  }, { true, false, 0 })

  -- switched off: nothing is put back, and nothing is kept or forgotten
  leave_closed(file("off.txt"), "one")
  local off = lib.child({ init = 'require("crease").setup({ persist = { enabled = false } })', args = { "off.txt" } })
  t.wait(400)
  check("switched off, a fold kept earlier is not closed again", closed(off, "one"), false)
  off.lua(close, "two")
  off.stop()
  local on = session("off.txt")
  check("switched off, what was kept stays as it was", { restored(on, "one"), closed(on, "two") }, { true, false })
  on.stop()

  -- A window that is not the user's view of the file: what is closed in
  -- it is not what is kept, and nothing kept is closed in it. Which
  -- windows those are is for the options to say; a floating window by
  -- default. (A window made on a file that is shown already starts as a
  -- copy of the one that shows it, and is taken up as it is made.)
  local load = [[require("crease.persist").load(0, vim.api.nvim_get_current_win())]]
  local save = [[require("crease.persist").save(0, vim.api.nvim_get_current_win())]]
  leave_closed(file("skip.txt"), "one")
  local skip = lib.child({
    init = [[require("crease").setup({ persist = { skip_window = function(win)
      return vim.w[win].preview == true
    end } })]],
    args = { "skip.txt" },
  })
  check("a fold kept is closed again", restored(skip, "one"), true)
  skip.lua([[vim.cmd("split")]])
  check("a split starts as a copy of its window: the fold is closed in it", closed(skip, "one"), true)
  -- (as a copy: what was opened by hand in that window is open in the
  -- split, and is not closed from what is kept)
  skip.lua([[
    vim.cmd("close")
    vim.cmd("normal! zR")
    vim.cmd("split")
  ]])
  t.wait(400)
  check("opened by hand, then split: it is open in the split too", closed(skip, "one"), false)
  skip.lua(close, "one")
  -- named after it was taken up: what is open in it is not what is kept
  skip.lua('vim.cmd("normal! zR")\nvim.w.preview = true\n' .. save)
  check("a window the options name: what is open in it is not what is kept", kept("skip.txt"), true)
  -- no longer named, it is a window on the file like any other
  skip.lua("vim.w.preview = nil\n" .. save)
  check("the same window, no longer named: nothing closed in it, nothing kept", kept("skip.txt"), false)
  skip.lua([[vim.cmd("close")]])
  skip.stop()

  -- A window that comes to show a file another window shows. What is kept
  -- of the file is from the last time it was left; the window that shows
  -- it has had folds opened and closed since. Nothing is closed in the
  -- new window from what is kept: it has what Vim hands it of the file's
  -- folds, as a split has.
  file("beside.txt")
  local function comes(...)
    leave_closed(file("live.txt"), "one")
    local child = session("live.txt")
    local was = restored(child, "one")
    child.lua(block .. [[vim.cmd(("normal! %dGzo"):format(block("one")))]])
    child.lua(close, "two")
    for _, command in ipairs({ ... }) do
      child.lua("vim.cmd(...)", command)
    end
    t.wait(700)
    local seen = { was, vim.fn.fnamemodify(child.lua("return vim.api.nvim_buf_get_name(0)"), ":t") }
    seen[3], seen[4] = closed(child, "one"), closed(child, "two")
    child.stop()
    return seen
  end
  check(
    "a fold kept closed and opened since, one closed since: the file comes into another window as it is, not as it is kept",
    {
      comes("vsplit beside.txt", "buffer live.txt"),
      comes("vsplit beside.txt", "sbuffer live.txt"),
      comes("vsplit beside.txt", "split live.txt"),
      comes("tabnew beside.txt", "buffer live.txt"),
    },
    {
      { true, "live.txt", false, true },
      { true, "live.txt", false, true },
      { true, "live.txt", false, true },
      { true, "live.txt", false, true },
    }
  )

  -- a picker's preview: a file that is shown nowhere else, in a floating
  -- window, for a moment
  local preview = [[
    local buf = vim.fn.bufadd(...)
    vim.fn.bufload(buf)
    vim.api.nvim_open_win(buf, true, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
    return vim.fn.expand("%:t")
  ]]
  leave_closed(file("float.txt"), "one")
  local default = session(file("front.txt"))
  check("a file shown in a floating window", default.lua(preview, "float.txt"), "float.txt")
  t.wait(400)
  check(
    "a floating window is not the user's view by default: nothing kept is closed in it",
    closed(default, "one"),
    false
  )
  default.lua([[vim.cmd("close")]])
  check("and its leaving, with nothing closed in it, leaves what is kept", kept("float.txt"), true)
  default.stop()
  -- (and the file brought into a window of the user's while the floating
  -- one shows it still: that one is no window to be a copy of, and what
  -- is kept is closed)
  leave_closed(file("peeked.txt"), "one")
  local peeked = session(file("front2.txt"))
  peeked.lua(preview, "peeked.txt")
  peeked.lua("vim.cmd('wincmd p')")
  peeked.lua("vim.cmd('buffer peeked.txt')")
  check(
    "a file shown in a floating window only, brought into a window of the user's: what is kept is closed there",
    restored(peeked, "one"),
    true
  )
  peeked.lua("vim.cmd('only')")
  peeked.stop()
  local counted = lib.child({
    init = [[require("crease").setup({ persist = { skip_window = function()
      return false
    end } })]],
    args = { "front.txt" },
  })
  counted.lua(preview, "float.txt")
  check(
    "a floating window counts where the options do not name it: the fold is closed in it",
    restored(counted, "one"),
    true
  )
  counted.lua([[
    vim.cmd("normal! zR")
    vim.cmd("close")
  ]])
  check("and with nothing closed in it as it leaves, nothing is kept", kept("float.txt"), false)
  counted.stop()

  -- A window with folding switched off: Vim keeps which folds are closed
  -- and shows none of them. The folds kept are closed in it all the same,
  -- to show when folding is switched on, and what is closed in it is kept.
  leave_closed(file("zn.txt"), "one")
  local zn = lib.child({ init = 'vim.o.foldenable = false\nrequire("crease").setup()', args = { "zn.txt" } })
  check("folding switched off: nothing shows as closed", { zn.lua("return vim.wo.foldenable"), closed(zn, "one") }, {
    false,
    false,
  })
  zn.lua("vim.wo.foldenable = true")
  check("switched on again, the fold kept is closed", closed(zn, "one"), true)
  zn.lua(close, "two")
  zn.lua("vim.wo.foldenable = false")
  zn.stop()
  local zn_after = session("zn.txt")
  check("what was closed in a window left with folding switched off is kept", {
    restored(zn_after, "one"),
    restored(zn_after, "two"),
  }, { true, true })
  zn_after.stop()

  -- a window whose folds have not come yet (here they never do: nothing
  -- is left to fold by) has nothing closed, and that is not what is kept
  leave_closed(file("early.txt"), "one")
  local early = lib.child({
    init = 'require("crease").setup({ sources = { indent = false } })',
    args = { "early.txt" },
  })
  early.lua(save)
  check("a window still waiting for its folds: what is kept stays", {
    early.lua("return vim.fn.foldlevel(2)"),
    kept("early.txt"),
  }, { 0, true })
  early.stop()
  check("and it stays when that window is left", kept("early.txt"), true)

  -- set up after the file is shown, as a plugin loaded late is
  local late = [[vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = function()
      vim.schedule(function()
        require("crease").setup()
        vim.g.late = true
      end)
    end })]]
  local function late_session(name)
    local child = lib.child({ init = late, args = { name } })
    vim.wait(5000, function()
      return child.lua("return vim.g.late == true")
    end, 20)
    return child
  end
  local later = late_session(file("late.txt"))
  later.lua(close, "two")
  later.stop()
  check("set up after the file is shown: its folds are kept", kept("late.txt"), true)
  later = late_session("late.txt")
  check("set up after the file is shown: its folds are closed again", restored(later, "two"), true)
  -- (and a second setup() does not put back what has been opened since)
  later.lua([[vim.cmd("normal! zR") require("crease").setup()]])
  t.wait(400)
  check("a second setup() leaves an opened fold open", closed(later, "two"), false)
  later.stop()

  -- a fold closed in a window of another tab page than the one left from
  local tabs = session(file("tab.txt"))
  tabs.lua(close, "one")
  tabs.lua([[vim.cmd("tabnew")]])
  tabs.stop()
  check("a file shown in another tab page: its folds are kept", kept("tab.txt"), true)

  -- An error in someone's exit autocommand stops every exit autocommand
  -- after it, where Neovim is left from Lua or by a remote call (as these
  -- sessions are). What is closed is kept all the same.
  for _, event in ipairs({ "VimLeavePre", "BufWinLeave" }) do
    local name = file(event .. ".txt")
    local child = lib.child({
      init = ([[vim.api.nvim_create_autocmd(%q, { callback = function()
          error("someone else's")
        end })
        require("crease").setup()]]):format(event),
      args = { name },
    })
    child.lua(close, "three")
    local clean, why = pcall(child.stop)
    check(("someone's failing %s: the session did not leave cleanly"):format(event), {
      clean,
      (tostring(why):gsub(":.*", "")),
    }, { false, "a child Neovim did not quit cleanly" })
    check(("someone's failing %s: the folds are kept all the same"):format(event), spans_kept(name), "22..30")
  end

  -- and saving that fails stops nobody else's exit autocommand: it is
  -- said once and kept for :checkhealth. (The directory cannot be made:
  -- a file is in its way.)
  vim.fn.writefile({ "in the way" }, "blocked")
  local own = lib.child({
    init = ([[require("crease").setup({ persist = { dir = %q } })]]):format(vim.uv.cwd() .. "/blocked/state"),
    args = { file("own.txt") },
  })
  own.lua(close, "one")
  own.lua([[vim.api.nvim_exec_autocmds("BufWritePost", { buffer = 0 })]])
  t.wait(100)
  check("saving that fails is said once and kept", {
    own.lua([[return vim.tbl_keys(require("crease.guard").errors)]]),
    (own.messages():gsub("failed, and will not say so again:.*", "failed")),
  }, { { "keeping the closed folds" }, "crease: keeping the closed folds failed" })
  own.lua([[vim.api.nvim_exec_autocmds("BufWritePost", { buffer = 0 }) vim.cmd("messages clear")]])
  t.wait(100)
  check("and not said a second time", own.messages(), "")
  check("the error kept is the directory's", {
    own.lua(
      [[return require("crease.guard").errors["keeping the closed folds"]:match("E%d+: Cannot create directory")]]
    ),
  }, { "E739: Cannot create directory" })
  check("a session whose saving fails leaves cleanly, with that failure and no other", {
    pcall(own.stop, { ["keeping the closed folds"] = "E739: Cannot create directory" }),
  }, { true, 0 })

  -- a state file that is not what this plugin wrote: what can be read of
  -- it is used, the rest is passed over without a word
  leave_closed(file("junk.txt"), "one")
  local good = vim.json.decode(table.concat(vim.fn.readfile(state_of("junk.txt")), "\n"))
  assert(#good == 1 and good[1].start == 2 and good[1].stop == 10, "not the entry expected")
  local junk = { 1, "x", vim.NIL, {}, { start = "a", stop = 2, head = "h", hash = "x" } }
  vim.list_extend(
    junk,
    { { start = 5, stop = 2, head = "h", hash = "x" }, { start = 2.5, stop = 4, head = "h", hash = "x" } }
  )
  vim.list_extend(junk, { { start = 2, stop = 4 }, { start = 0, stop = 4, head = "h", hash = "x" }, good[1] })
  -- (and three that would close block two, were they taken for entries:
  -- its first line and its hash are right)
  local head, hash = lines[12], vim.fn.sha256(table.concat(lines, "\n", 12, 20))
  vim.list_extend(junk, {
    { start = 12.5, stop = 20.5, head = head, hash = hash },
    { start = 12.5, stop = 20, head = head, hash = hash },
    { start = 12, stop = 20.5, head = head, hash = hash },
    { start = 0, stop = 8, head = head, hash = hash },
    { start = 12, stop = 20, head = 5, hash = hash },
  })
  vim.fn.writefile({ vim.json.encode(junk) }, state_of("junk.txt"))
  local odd = session("junk.txt")
  t.wait(300)
  check("entries that are none are passed over, the one that is one is used", {
    restored(odd, "one"),
    closed(odd, "two"),
    odd.messages(),
  }, { true, false, "" })
  -- (`load` by hand, the buffer given as 0: the current one)
  odd.lua('vim.cmd("normal! zR")\n' .. load)
  check("load, with 0 for the buffer, closes the current buffer's folds", restored(odd, "one"), true)
  for _, text in ipairs({ "not json", "3", "null", '{"a":1}', '"folds"', "" }) do
    vim.fn.writefile({ text }, state_of("junk.txt"))
    odd.lua('vim.cmd("normal! zR")\n' .. load)
    t.wait(50)
    check(("a state file that reads %q closes nothing and says nothing"):format(text), {
      closed(odd, "one"),
      odd.messages(),
    }, { false, "" })
  end
  odd.lua([[vim.cmd("normal! zR")]])
  odd.stop()

  -- `:edit!` reads the file again, and stock Vim opens every fold. What is
  -- closed is kept as the buffer is unloaded, and closed again after.
  local again = session(file("again.txt"))
  again.lua(close, "two")
  again.lua([[vim.cmd("edit!")]])
  check(
    "after :edit!, what was closed is closed again",
    { restored(again, "two"), closed(again, "one") },
    { true, false }
  )
  again.stop()

  -- a window in diff mode: what is closed there is diff's doing (the lines
  -- that are the same), and is not what is kept for the file
  leave_closed(file("diff.txt"), "one")
  local before = vim.fn.readfile(state_of("diff.txt"))
  local other = vim.deepcopy(lines)
  other[1] = "block ONE"
  vim.fn.writefile(other, "other.txt")
  local diff = session("diff.txt")
  assert(restored(diff, "one"), "the fold kept was not closed again")
  check(
    "in diff mode the lines that are the same are folded away",
    diff.lua([[
    vim.cmd("diffsplit other.txt")
    vim.cmd("wincmd p")
    return { vim.fn.expand("%:t"), vim.wo.diff, vim.fn.foldclosed(vim.fn.line("$")) ~= -1 }
  ]]),
    { "diff.txt", true, true }
  )
  diff.stop()
  check("left in diff mode: what is kept for the file is as it was", {
    vim.deep_equal(vim.fn.readfile(state_of("diff.txt")), before),
    kept("other.txt"),
  }, { true, false })

  -- A file is known by the name its buffer has. Neovim follows a link in
  -- the directories that lead to a file, and not one to the file itself.
  vim.fn.mkdir("real", "p")
  leave_closed(file("real/linked.txt"), "one")
  assert(vim.uv.fs_symlink(vim.uv.cwd() .. "/real", vim.uv.cwd() .. "/by_dir"))
  assert(vim.uv.fs_symlink(vim.uv.cwd() .. "/real/linked.txt", vim.uv.cwd() .. "/by_file.txt"))
  local by_dir = session("by_dir/linked.txt")
  check("reached through a linked directory, a file has its folds", restored(by_dir, "one"), true)
  by_dir.stop()
  local by_file = session("by_file.txt")
  t.wait(400)
  check("reached by a link to the file itself, it has folds of its own", {
    closed(by_file, "one"),
    by_file.lua("return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t')"),
  }, { false, "by_file.txt" })
  by_file.stop()
  check("and what is kept for the file itself stays", kept("real/linked.txt"), true)

  -- A window made by a split is a window on the file like the first: when
  -- that one is gone, its folds are the file's.
  local parted = session(file("split.txt"))
  parted.lua([[vim.cmd("split | wincmd j | close")]])
  parted.lua(close, "two")
  parted.stop()
  check("closed in a split whose first window was closed: kept", spans_kept("split.txt"), "12..20")
  parted = session("split.txt")
  check("and closed again", restored(parted, "two"), true)
  parted.lua([[
    vim.cmd("split | wincmd j | close")
    vim.cmd("normal! zR")
  ]])
  parted.stop()
  check("opened in such a split: no longer kept", spans_kept("split.txt"), "nothing")

  -- a tab page closed from another one
  local tabbed = session(file("tabonly.txt"))
  tabbed.lua(close, "two")
  tabbed.lua([[vim.cmd("tabnew | tabonly")]])
  check("a tab page closed from another: its file's folds are kept as it goes", spans_kept("tabonly.txt"), "12..20")
  tabbed.stop()

  -- two windows on a file, each with folds of its own closed: the file's
  -- are those of the window it is written from, or left from
  local per_window = [[
    local out = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local spans = {}
      for _, fold in ipairs(require("crease.window.folds").closed(win)) do
        spans[#spans + 1] = fold.start .. ".." .. fold.stop
      end
      out[#out + 1] = table.concat(spans, " ")
    end
    return out
  ]]
  local two = session(file("two.txt"))
  two.lua([[vim.cmd("split")]])
  two.lua(close, "one")
  two.lua([[vim.cmd("wincmd j")]])
  two.lua(close, "two")
  check("two windows on the file, a fold closed in each", two.lua(per_window), { "2..10", "12..20" })
  two.lua([[vim.cmd("silent write")]])
  check("written from the lower one: its folds are the file's", spans_kept("two.txt"), "12..20")
  -- `:edit!` in one of them: Vim opens every fold in both
  two.lua([[vim.cmd("edit!")]])
  vim.wait(5000, function()
    return vim.deep_equal(two.lua(per_window), { "2..10", "12..20" })
  end, 20)
  check("after :edit! each of the two windows has its own closed again", two.lua(per_window), { "2..10", "12..20" })
  two.lua([[vim.cmd("wincmd k")]])
  two.stop()
  check("left from the upper one: its folds are the file's", spans_kept("two.txt"), "2..10")

  -- a state file none of whose folds is in the text any more (the file
  -- was changed elsewhere): nothing waits for them
  vim.fn.writefile(
    { vim.json.encode({ { start = 1, stop = 2, head = "nope", hash = "abc" } }) },
    state_of(file("stale.txt"))
  )
  local stale = session("stale.txt")
  stale.lua(close, "one")
  stale.lua([[vim.cmd("silent write")]])
  check("folds kept that are nowhere in the text: what is closed now is kept at once", spans_kept("stale.txt"), "2..10")
  stale.stop()

  -- switched off while a fold kept was still waiting for folds to come
  leave_closed(file("waited.txt"), "one")
  local stopping = lib.child({
    init = 'require("crease").setup({ sources = { indent = false } })',
    args = { "waited.txt" },
  })
  stopping.lua([[
    require("crease").setup({ persist = { enabled = false } })
    vim.cmd("normal! zx")
  ]])
  t.wait(700)
  check("switched off while a fold kept waited for folds: they come, and it is not closed", {
    stopping.lua("return vim.fn.foldlevel(2)"),
    closed(stopping, "one"),
  }, { 1, false })
  stopping.stop()

  -- two paths that the plain name of a state file would not tell apart
  vim.fn.mkdir("pct/a", "p")
  leave_closed(file("pct/a%b.txt"), "one")
  local slashed = session(file("pct/a/b.txt"))
  t.wait(400)
  check("a `%` where another path has a `/`: the other file has none of its folds", closed(slashed, "one"), false)
  slashed.lua(close, "two")
  slashed.stop()
  local percent = session("pct/a%b.txt")
  check("and each keeps its own", { restored(percent, "one"), closed(percent, "two") }, { true, false })
  percent.stop()
  -- (and two that both hold a `%`: told apart by the whole path)
  vim.fn.mkdir("pct/c%d", "p")
  vim.fn.mkdir("pct/c/d%e", "p")
  leave_closed(file("pct/c%d/e.txt"), "one")
  local both = session(file("pct/c/d%e.txt"))
  t.wait(400)
  check("two paths with a `%` each, alike but for where it stands: each has its own folds", closed(both, "one"), false)
  both.stop()
  -- (a `:` is a character of a name here, and a separator on Windows)
  if vim.fn.has("win32") == 0 then
    vim.fn.mkdir("col/a", "p")
    leave_closed(file("col/a:b.txt"), "one")
    local under = session(file("col/a/b.txt"))
    t.wait(400)
    check("a `:` where another path has a `/`: the other file has none of its folds", closed(under, "one"), false)
    under.stop()
  end

  -- a path longer than a file's name may be
  local deep = "deep"
  for _ = 1, 5 do
    deep = deep .. "/" .. ("d"):rep(50)
  end
  vim.fn.mkdir(deep, "p")
  local long = file(deep .. "/long.txt")
  assert(#(vim.uv.cwd() .. "/" .. long) > 255, "the path is not long enough")
  local far = session(long)
  far.lua(close, "one")
  check("a file with a very long path: the session leaves cleanly", (pcall(far.stop)), true)
  far = session(long)
  check("a file with a very long path: its folds are closed again", restored(far, "one"), true)
  far.stop()

  -- Neovim ended from outside, by a signal (its terminal closed, a kill)
  -- or by the program it runs in going away (its channel closed: no
  -- signal then, and nothing in Neovim says that it is dying): its buffers
  -- are unloaded before their windows are left, their folds there still
  -- and their text gone. Nothing is kept then: what was kept for the file
  -- the last time stays. (A Neovim started here, not a session of the
  -- library's: one that is ended so says nothing as it goes. A hangup is
  -- no signal of Windows'.)
  local endings = vim.fn.has("win32") == 1 and { "channel" } or { "sighup", "sigterm", "channel" }
  for _, ending in ipairs(endings) do
    local how = ending == "channel" and "the program it runs in going away" or ending
    local name = file(ending .. ".txt")
    local init = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h") .. "/" .. ending .. ".lua"
    vim.fn.writefile({
      ("vim.o.runtimepath = %q .. ',' .. vim.o.runtimepath"):format((vim.env.CREASE_ROOT:gsub(",", "\\,"))),
      "vim.o.swapfile = false",
      'require("crease").setup()',
    }, init)
    local job = vim.fn.jobstart(
      { vim.v.progpath, "--clean", "--embed", "--headless", "-u", init, name },
      { rpc = true }
    )
    assert(job > 0, "could not start a Neovim")
    vim.wait(10000, function()
      return vim.rpcrequest(job, "nvim_get_vvar", "vim_did_enter") == 1
    end, 10)
    assert(vim.rpcrequest(job, "nvim_exec_lua", close, { "one" }), "the block did not close")
    vim.rpcrequest(job, "nvim_command", "silent write")
    local before = vim.fn.readfile(state_of(name))
    assert(#before == 1 and before[1]:find('"head"', 1, true), "nothing kept at the write: " .. table.concat(before))
    if ending == "channel" then
      vim.fn.chanclose(job)
    else
      vim.uv.kill(vim.rpcrequest(job, "nvim_call_function", "getpid", {}), ending)
    end
    local gone = vim.fn.jobwait({ job }, 5000)[1] ~= -1
    if not gone then
      vim.fn.jobstop(job)
    end
    check("Neovim ended by " .. how .. ": what was kept for its file stays as it was", {
      gone,
      vim.fn.filereadable(state_of(name)) == 1 and vim.fn.readfile(state_of(name)) or "no file",
    }, { true, before })
    local again = session(name)
    check("and its fold is closed again when the file is next opened", restored(again, "one"), true)
    again.stop()
  end
end)
