-- Closed folds survive leaving Neovim, anchored to the text they hide. Each
-- session here is a Neovim of its own, started on the file the way someone
-- starts theirs; they share this suite's state directory.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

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

  -- a window that is not the user's view of the file: what is closed in
  -- it is not what is kept. Which windows those are is for the options to
  -- say; a floating window by default.
  leave_closed(file("skip.txt"), "one")
  local skip = lib.child({
    init = [[require("crease").setup({ persist = { skip_window = function(win)
      return vim.w[win].preview == true
    end } })]],
    args = { "skip.txt" },
  })
  check("a fold kept is closed again", restored(skip, "one"), true)
  -- (a split starts with the folds of the window it was split from)
  local load = [[require("crease.persist").load(0, vim.api.nvim_get_current_win())]]
  local save = [[require("crease.persist").save(0, vim.api.nvim_get_current_win())]]
  skip.lua([[vim.cmd("split | normal! zR") vim.w.preview = true
]] .. load)
  t.wait(400)
  check("a window the options name: nothing is closed in it", closed(skip, "one"), false)
  skip.lua(save)
  check("a window the options name: what is open in it is not what is kept", kept("skip.txt"), true)
  skip.lua("vim.w.preview = nil\n" .. load)
  check("the same window, no longer named: the fold is closed in it", restored(skip, "one"), true)
  skip.lua('vim.cmd("normal! zR")\n' .. save)
  check("the same window, no longer named: nothing closed in it, nothing kept", kept("skip.txt"), false)
  skip.lua([[vim.cmd("close")]])
  local float = [[vim.api.nvim_open_win(0, true, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
    vim.cmd("normal! zR")
  ]]
  skip.lua(save)
  assert(kept("skip.txt"), "the first window's fold was not kept")
  skip.lua(float .. load)
  check(
    "a floating window counts where the options do not name it: the fold is closed in it",
    restored(skip, "one"),
    true
  )
  skip.lua('vim.cmd("normal! zR")\n' .. save)
  check("and with nothing closed in it, nothing is kept", kept("skip.txt"), false)
  skip.lua([[vim.cmd("close")]])
  skip.stop()
  leave_closed(file("float.txt"), "one")
  local default = session("float.txt")
  check("a fold kept is closed again (default options)", restored(default, "one"), true)
  default.lua(float .. load)
  t.wait(400)
  default.lua(save)
  check(
    "a floating window is not the user's view by default",
    { closed(default, "one"), kept("float.txt") },
    { false, true }
  )
  default.lua([[vim.cmd("close")]])
  default.stop()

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
    check(("someone's failing %s: the folds are kept all the same"):format(event), kept(name), true)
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
  check("a session whose saving fails leaves cleanly", (pcall(own.stop)), true)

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
  vim.fn.writefile({ vim.json.encode(junk) }, state_of("junk.txt"))
  local odd = session("junk.txt")
  check("entries that are none are passed over, the one that is one is used", {
    restored(odd, "one"),
    odd.messages(),
  }, { true, "" })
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
end)
