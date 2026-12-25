-- Which windows fold the plugin's way, in Neovims started as people start
-- theirs: setup() in the init or called late, buffers shown before it,
-- sessions from before the plugin, and the windows that are to be left
-- alone.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local check = t.check
  local ours = require("crease.window.options").foldexpr
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local function write(name, lines)
    vim.fn.writefile(lines, dir .. "/" .. name)
  end
  write("a.lua", { "local function f(a)", "  if a then", "    return 1", "  end", "  return 2", "end" })
  write("b.txt", { "one", "  two", "  three", "four" })
  write("c.txt", { "one", "  two", "  three", "four" })
  write("marked.txt", { "top", "one {{{", "two", "}}}", "bottom", "vim: fdm=marker" })
  write("d.md", { "# Title", "", "text", "", "## Part", "", "more" })
  write("left.txt", { "same", "same", "same", "same", "same", "same", "same", "same", "left" })
  write("right.txt", { "same", "same", "same", "same", "same", "same", "same", "same", "right" })

  -- how the current window of a child folds, and how a buffer opened in it
  -- later would
  local folding = [[
    local function window()
      return table.concat({ vim.wo.foldmethod, vim.wo.foldexpr, vim.wo.foldlevel }, " | ")
    end
    return { now = window(), later = table.concat({ vim.go.foldmethod, vim.go.foldexpr, vim.go.foldlevel }, " | ") }
  ]]
  local plugins = "expr | " .. ours .. " | 99"
  local setup = "require('crease').setup()\n"

  -- setup() in the init ----------------------------------------------------------------

  local child = lib.child({ cwd = dir, init = setup, args = { "a.lua" } })
  check("setup() in the init: a file from the command line folds the plugin's way", child.lua(folding).now, plugins)
  check("a Lua file's function is a fold there", child.lua("return vim.fn.foldlevel(2) > 0"), true)
  child.lua("vim.cmd('edit b.txt')")
  check("so does a file opened afterwards", child.lua(folding).now, plugins)
  child.lua("vim.cmd('help help')")
  check(
    "a help window is left as Neovim made it",
    child.lua("return { vim.bo.buftype, vim.wo.foldmethod }"),
    { "help", "manual" }
  )
  child.lua("vim.cmd('helpclose')")
  child.stop()

  child = lib.child({ cwd = dir, init = setup })
  local empty = child.lua(folding).now
  child.typed("ione<Esc>")
  check(
    "setup() in the init, no file: the empty window Neovim starts with is taken when text comes into it",
    { empty, child.lua(folding).now },
    { "manual | 0 | 0", plugins }
  )
  child.stop()

  -- setup() called late -------------------------------------------------------------------

  -- a Lua file on the command line: Neovim's own filetype plugin has given
  -- its window a fold expression of its own before the plugin is there
  child = lib.child({ cwd = dir, args = { "a.lua" } })
  check(
    "before a late setup(): Vim's manual folding, Neovim's expression for Lua",
    child.lua(folding).now,
    "manual | v:lua.vim.treesitter.foldexpr() | 0"
  )
  child.lua("require('crease').setup()")
  check("a late setup() takes that window over", child.lua(folding).now, plugins)
  check("and its function is a fold", child.lua("return vim.fn.foldlevel(2) > 0"), true)
  child.stop()

  -- a buffer shown before setup(), hidden, and shown again: Vim remembers
  -- the options a buffer's window had
  child = lib.child({ cwd = dir, init = "vim.o.hidden = true\n", args = { "b.txt" } })
  child.lua("vim.cmd('edit c.txt') require('crease').setup() vim.cmd('buffer b.txt')")
  check(
    "a buffer hidden before a late setup() folds the plugin's way when shown again",
    child.lua(folding).now,
    plugins
  )
  child.lua("vim.cmd('tabnew a.lua') vim.cmd('tabfirst')")
  child.stop()

  -- two tab pages before a late setup()
  child = lib.child({ cwd = dir, args = { "b.txt" } })
  child.lua("vim.cmd('tabnew c.txt') vim.cmd('tabfirst') require('crease').setup() vim.cmd('tabnext')")
  check("a late setup() reaches a window in another tab page", child.lua(folding).now, plugins)
  child.stop()

  -- a session saved before the plugin -----------------------------------------------------

  child = lib.child({ cwd = dir, args = { "b.txt" } })
  child.lua("vim.cmd('mksession! before.vim')")
  child.stop()
  child = lib.child({ cwd = dir, init = setup, args = { "-S", "before.vim" } })
  check("a session from before the plugin: its window folds the plugin's way", child.lua(folding).now, plugins)
  child.lua("vim.cmd('edit c.txt')")
  check("and a file opened in it afterwards is not closed up", child.lua(folding).now, plugins)
  child.stop()

  -- the same session loaded into a Neovim that is already running
  child = lib.child({ cwd = dir, init = setup })
  child.lua("vim.cmd('silent source before.vim')")
  check("a session loaded later is taken over as well", child.lua(folding).now, plugins)
  child.stop()

  -- windows that are left alone ---------------------------------------------------------------

  child = lib.child({ cwd = dir, init = "vim.o.modeline = true\n" .. setup, args = { "marked.txt" } })
  check(
    "a modeline asking for marker folds gets them, closed as Vim would have them",
    child.lua("return { vim.wo.foldmethod, vim.wo.foldlevel, vim.fn.foldclosed(2) }"),
    { "marker", 0, 2 }
  )
  child.lua("vim.cmd('edit b.txt') vim.cmd('setlocal foldexpr=Mine()') vim.cmd('edit')")
  check(
    "a fold expression set in one window survives the file being read again",
    child.lua(folding).now,
    "expr | Mine() | 99"
  )
  child.lua("vim.bo.filetype = 'python'")
  check("and a change of filetype", child.lua(folding).now, "expr | Mine() | 99")
  child.stop()

  -- a filetype plugin asked to fold its own way (Neovim's Markdown one does
  -- when g:markdown_folding is set)
  child = lib.child({ cwd = dir, init = "vim.g.markdown_folding = 1\n" .. setup, args = { "d.md" } })
  check(
    "a filetype plugin's own fold expression is left to it",
    child.lua("return { vim.wo.foldmethod, vim.wo.foldexpr }"),
    { "expr", "MarkdownFold()" }
  )
  child.stop()

  -- diff mode, then a late setup()
  child = lib.child({ cwd = dir, args = { "-d", "left.txt", "right.txt" } })
  local before = child.lua("return { vim.wo.foldmethod, vim.wo.foldlevel, vim.fn.foldclosed(1) }")
  child.lua("require('crease').setup()")
  check(
    "windows in diff mode keep their folds, closed over what is the same",
    child.lua("return { vim.wo.foldmethod, vim.wo.foldlevel, vim.fn.foldclosed(1) }"),
    before
  )
  check("(which were diff folds, closed)", { before[1], before[3] }, { "diff", 1 })
  child.stop()

  -- a window the plugin has stays as its user left it ------------------------------------------

  -- a Lua file: Neovim's filetype plugin replaces the fold expression at
  -- every FileType, which is every time the file is read
  child = lib.child({ cwd = dir, init = "vim.o.autoread = true\n" .. setup, args = { "a.lua" } })
  child.lua("vim.cmd('normal! zM')")
  local shut = "expr | " .. ours .. " | 0"
  check(
    "`zM` in a Lua file closes its folds",
    { child.lua(folding).now, child.lua("return vim.fn.foldclosed(1)") },
    { shut, 1 }
  )
  child.lua("vim.cmd('edit')")
  check("and they stay closed when the file is read again", child.lua(folding).now, shut)
  child.lua("vim.cmd('edit!')")
  check("or read again by force", child.lua(folding).now, shut)
  child.lua("vim.bo.filetype = 'lua'")
  check("or its filetype is set again", child.lua(folding).now, shut)
  child.lua(
    "vim.fn.writefile({ 'local x = 1', 'local function g()', '  return x', 'end' }, 'a.lua') vim.cmd('silent checktime')"
  )
  check("or it changes on disk", { child.lua("return vim.fn.line('$')"), child.lua(folding).now }, { 4, shut })
  child.stop()
  write("a.lua", { "local function f(a)", "  if a then", "    return 1", "  end", "  return 2", "end" })

  -- (diff mode switched on and off puts back what the window had before
  -- it: a fold level its user set among it)
  child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  child.lua("vim.cmd('normal! zM') vim.cmd('diffthis') vim.cmd('diffoff')")
  child.lua("return 1")
  check("`zM`, then diff mode on and off: the folds are the plugin's again, closed still", child.lua(folding).now, shut)
  child.stop()

  -- someone who sets the plugin's expression everywhere themselves
  child = lib.child({
    cwd = dir,
    init = ("vim.o.foldmethod = 'expr'\nvim.o.foldexpr = %q\n"):format(ours) .. setup,
    args = { "b.txt" },
  })
  child.lua("vim.cmd('normal! zM') vim.cmd('edit c.txt') vim.cmd('normal! zM') vim.cmd('edit')")
  check("with the expression set everywhere by hand, a `zM` survives the file being read again", {
    child.lua("return vim.wo.foldexpr == " .. ("%q"):format(ours)),
    child.lua("return vim.wo.foldlevel"),
  }, { true, 0 })
  child.stop()

  -- a buffer deleted and opened again is a file opened again
  child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  child.lua("vim.cmd('edit c.txt') vim.cmd('bdelete b.txt') vim.cmd('edit b.txt')")
  check("a file deleted from the buffer list and opened again has its folds open", child.lua(folding).now, plugins)
  child.stop()

  -- A fold level its user set goes where the buffer goes: Vim hands a
  -- buffer's values to a window that comes to show it, and a `zM` among
  -- them is no file just opened.
  local level = [[
    local out = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)), ":t")
      local closed = vim.api.nvim_win_call(win, function()
        return vim.fn.foldclosed(2)
      end)
      out[#out + 1] = ("%s %d %d"):format(name, vim.wo[win].foldlevel, closed)
    end
    return out
  ]]
  -- (with nothing kept of a file's closed folds from one session to the
  -- next: what is closed here is closed by the level alone)
  local function after(...)
    local shown = lib.child({
      cwd = dir,
      init = "vim.o.hidden, vim.o.shiftwidth = true, 2\nrequire('crease').setup({ persist = { enabled = false } })\n",
      args = { "b.txt" },
    })
    shown.lua("vim.cmd('normal! zM')")
    for _, command in ipairs({ ... }) do
      shown.lua("vim.cmd(...)", command)
    end
    local levels = shown.lua(level)
    shown.stop()
    return levels
  end
  check("`zM`, then the buffer shown in a window that had another file: closed there as in its own", {
    after("vsplit c.txt", "buffer b.txt"),
    after("vsplit c.txt", "sbuffer b.txt"),
    after("tabnew c.txt", "buffer b.txt"),
  }, {
    { "b.txt 0 2", "b.txt 0 2" },
    { "b.txt 0 2", "c.txt 99 -1", "b.txt 0 2" },
    { "b.txt 0 2" },
  })
  check("`zM`, then one of two windows on the buffer shown another file and the buffer again: closed still", {
    after("vsplit", "edit c.txt", "buffer b.txt"),
  }, { { "b.txt 0 2", "b.txt 0 2" } })
  check("`zM`, the window closed, and the buffer shown in another: closed as it was left", {
    after("vsplit c.txt", "wincmd p", "close", "buffer b.txt"),
  }, { { "b.txt 0 2" } })
  check("`zM`, the file's own window shown another file, then the file in a split of that: closed as it was left", {
    after("edit c.txt", "vsplit", "buffer b.txt"),
  }, { { "b.txt 0 2", "c.txt 99 -1" } })
  -- (what the windows that show it have now is what it is: left at 0 in
  -- one that shows another file since, open in one that shows it still)
  check(
    "`zM`, opened again in a split, the first window shown another file: in a third it is open, as where it is shown",
    {
      after("split", "normal! zR", "wincmd p", "edit c.txt", "vsplit", "buffer b.txt"),
    },
    { { "b.txt 1 -1", "b.txt 99 -1", "c.txt 99 -1" } }
  )
  check("`zM`, a split, and the file read again in one of the two: closed in both", {
    after("split", "edit"),
  }, { { "b.txt 0 2", "b.txt 0 2" } })
  check("a fold level set to open them again goes with the buffer too", {
    after("normal! zR", "vsplit c.txt", "buffer b.txt"),
  }, { { "b.txt 1 -1", "b.txt 1 -1" } })
  check("a buffer no window has shown comes into a second window with its folds open", {
    after("badd c.txt", "vsplit", "buffer c.txt"),
  }, { { "c.txt 99 -1", "b.txt 0 2" } })
  -- (the file is in a window still, its folds opened again there since)
  check(
    "`zM`, the file left in a second window, then its folds opened again: brought back into the second, as it is now",
    {
      after(
        "vsplit c.txt",
        "wincmd p",
        "normal! zR",
        "lua vim.api.nvim_win_set_buf(vim.fn.win_getid(vim.fn.winnr('#')), vim.fn.bufnr('b.txt'))"
      ),
    },
    { { "b.txt 1 -1", "b.txt 1 -1" } }
  )
  check("`zM`, then the file deleted from the buffer list and opened again: its folds open", {
    after("edit c.txt", "bdelete b.txt", "edit b.txt"),
  }, { { "b.txt 99 -1" } })
  check("`zM`, then its window given back and taken again: its folds start open", {
    after("edit c.txt", "buffer b.txt", "let b:crease_disable = 1", "edit", "let b:crease_disable = 0", "edit"),
  }, { { "b.txt 99 -1" } })

  -- (A level of 0 that nobody set is a file just opened still. Vim does
  -- not hand on what a window in diff mode had for a buffer once that
  -- window is in no tab page to be seen: the window that shows the buffer
  -- next comes with its own start values. So after a tab page of
  -- differences is closed, with the buffer unloaded meanwhile or not, and
  -- where the plugin's expression is what every window starts with.)
  local function reached(init, ...)
    local shown = lib.child({ cwd = dir, init = init, args = { "c.txt" } })
    for _, command in ipairs({ ... }) do
      shown.lua("vim.cmd(...)", command)
    end
    local levels = shown.lua(level)
    shown.stop()
    return levels
  end
  local quiet = "vim.o.shiftwidth = 2\nrequire('crease').setup({ persist = { enabled = false } })\n"
  local everywhere = ("vim.o.foldmethod = 'expr'\nvim.o.foldexpr = %q\n"):format(ours)
  check("a file shown in a tab page of differences that was closed comes into another window with its folds open", {
    reached("vim.o.hidden = false\n" .. quiet, "tabnew b.txt", "diffthis", "tabclose", "edit b.txt"),
    reached("vim.o.hidden = true\n" .. quiet, "tabnew b.txt", "diffthis", "tabclose", "bunload b.txt", "edit b.txt"),
    reached("vim.o.hidden = true\n" .. everywhere .. quiet, "tabnew b.txt", "diffthis", "tabclose", "sbuffer b.txt"),
  }, {
    { "b.txt 99 -1" },
    { "b.txt 99 -1" },
    { "b.txt 99 -1", "c.txt 99 -1" },
  })
  -- (a modeline that asks for level 0 is taken as Vim's default is: as in
  -- the window the file is first shown in, so in a second one)
  write("ml.txt", { "one", "  two", "  three", "four", "vim: foldlevel=0" })
  check("a file whose modeline asks for level 0, read again in a split: open in both windows", {
    reached("vim.o.modeline = true\n" .. quiet, "edit ml.txt", "split", "edit"),
  }, { { "ml.txt 99 -1", "ml.txt 99 -1" } })

  -- (a file loaded out of sight, as a picker loads one for its preview:
  -- Neovim has a window of its own for the loading, for a moment, and
  -- that is no window the file was shown in. Also where the plugin's
  -- expression is what every window starts with.)
  local preview = [[
    vim.cmd("normal! zM")
    local buf = vim.fn.bufadd("c.txt")
    vim.fn.bufload(buf)
    vim.api.nvim_open_win(buf, true, { relative = "editor", row = 1, col = 1, width = 40, height = 5 })
    return { vim.fn.expand("%:t"), vim.wo.foldlevel, vim.fn.foldclosed(2) }
  ]]
  local plain = "vim.o.shiftwidth = 2\nrequire('crease').setup({ persist = { enabled = false } })\n"
  local previews = {}
  for _, init in ipairs({ plain, ("vim.o.foldmethod = 'expr'\nvim.o.foldexpr = %q\n"):format(ours) .. plain }) do
    child = lib.child({ cwd = dir, init = init, args = { "b.txt" } })
    previews[#previews + 1] = child.lua(preview)
    child.stop()
  end
  check("a file loaded out of sight and put into a floating window has its folds open", previews, {
    { "c.txt", 99, -1 },
    { "c.txt", 99, -1 },
  })

  -- 'foldlevelstart' is how Vim is told what a file's folds start as
  child = lib.child({ cwd = dir, init = "vim.o.foldlevelstart = 0\n" .. setup, args = { "b.txt" } })
  check("with 'foldlevelstart' set, a window is taken and its fold level left to that", child.lua(folding).now, shut)
  child.lua("vim.cmd('edit c.txt')")
  check("for the next file too", child.lua(folding).now, shut)
  child.stop()
  child = lib.child({ cwd = dir, init = "vim.o.foldlevelstart = 1\n" .. setup, args = { "b.txt" } })
  check("any 'foldlevelstart'", child.lua(folding).now, "expr | " .. ours .. " | 1")
  child.stop()

  -- folding switched off is no way of folding: the window is taken, and
  -- the folds are the plugin's when it is switched on
  child = lib.child({ cwd = dir, init = "vim.o.foldenable = false\n" .. setup, args = { "b.txt" } })
  check("a window with folding switched off is taken, and left switched off", {
    child.lua(folding).now,
    child.lua("return vim.wo.foldenable"),
  }, { plugins, false })
  child.stop()

  -- what is not a file --------------------------------------------------------------------------------

  child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  local function window()
    return child.lua("return { vim.bo.buftype, vim.wo.foldmethod, vim.wo.foldexpr }")
  end
  child.lua("vim.cmd('terminal true')")
  check("a terminal is left alone", window(), { "terminal", "manual", "0" })
  child.lua("vim.cmd('bwipeout!') vim.cmd('split') vim.cmd('terminal true')")
  check("in a split too", window(), { "terminal", "manual", "0" })
  -- (the directory browser of Neovim 0.11 writes its history as Neovim
  -- leaves, which fails in a session with no screen and stops the exit
  -- autocommands after it, this plugin there or not: it is told to keep
  -- no history, and the child's leaving is judged as any other)
  child.lua("vim.g.netrw_dirhistmax = 0")
  child.lua("vim.cmd('bwipeout!') vim.cmd('silent only') vim.cmd('edit .')")
  check("a directory listing is left alone", {
    child.lua("return vim.fn.isdirectory(vim.fn.bufname()) == 1"),
    child.lua("return vim.wo.foldmethod"),
  }, { true, "manual" })
  child.lua("vim.cmd('edit b.txt') vim.cmd('new') vim.bo.buftype = 'nofile'")
  check("a new buffer made into a scratch buffer is let go again", window(), { "nofile", "manual", "0" })
  child.lua("vim.cmd('bwipeout!')")
  check("the file's window is still the plugin's", child.lua(folding).now, plugins)
  child.lua("vim.bo.buftype = ''")
  check("and stays so when its buffer is said to be a file, which it is", child.lua(folding).now, plugins)
  child.stop()

  -- filetype plugins that fold their own way, and stop --------------------------------------------------

  -- (one of the suite's own, as Neovim's for pkl is from 0.12 on: it
  -- switches syntax folding on, and takes it back when the filetype goes)
  vim.fn.mkdir(dir .. "/runtime/ftplugin", "p")
  vim.fn.writefile(
    { "setlocal foldmethod=syntax", 'let b:undo_ftplugin = "setlocal foldmethod<"' },
    dir .. "/runtime/ftplugin/ownfolds.vim"
  )
  child = lib.child({
    cwd = dir,
    init = ("vim.opt.runtimepath:prepend(%q)\n"):format(dir .. "/runtime") .. setup,
    args = { "a.lua" },
  })
  child.lua("vim.bo.filetype = 'ownfolds'")
  check("a filetype plugin that folds its own way has the window", child.lua("return vim.wo.foldmethod"), "syntax")
  child.lua("vim.bo.filetype = 'go'")
  check("and when the filetype changes again, the plugin has it back", child.lua(folding).now, plugins)
  child.stop()

  -- diff mode left again
  child = lib.child({ cwd = dir, init = setup, args = { "-d", "left.txt", "right.txt" } })
  child.lua("vim.cmd('diffoff!')")
  local both = child.lua([[
    local out = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      out[#out + 1] = vim.wo[win].foldmethod .. " | " .. vim.wo[win].foldexpr
    end
    return out
  ]])
  check(
    "with diff mode switched off, both windows fold the plugin's way",
    both,
    { "expr | " .. ours, "expr | " .. ours }
  )
  child.stop()

  -- the switch off: nothing is claimed, then or later
  child =
    lib.child({ cwd = dir, init = "require('crease').setup({ options = { foldexpr = false } })\n", args = { "a.lua" } })
  check(
    "with the switch off a Lua file keeps Neovim's own way",
    child.lua(folding).now,
    "manual | v:lua.vim.treesitter.foldexpr() | 0"
  )
  child.stop()
  child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  child.lua(
    "require('crease').setup({ options = { foldexpr = false } }) vim.cmd('setlocal foldmethod=manual') vim.cmd('edit')"
  )
  check("a second setup() with the switch off stops claiming windows", child.lua("return vim.wo.foldmethod"), "manual")
  child.stop()

  -- switched off by a later setup(): what was taken is given back --------------------------------

  local way = "return { vim.wo.foldmethod, vim.wo.foldexpr, vim.wo.foldtext, vim.wo.foldlevel }"
  local text = require("crease.window.options").foldtext
  local taken, vims = { "expr", ours, text, 99 }, { "manual", "0", "foldtext()", 0 }
  child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  child.lua("vim.cmd('tab split c.txt') vim.cmd('tabfirst')")
  local function in_the_other()
    child.lua("vim.cmd('tabnext')")
    local there = child.lua(way)
    child.lua("vim.cmd('tabfirst')")
    return there
  end
  check("a window taken, and one in another tab page", { child.lua(way), in_the_other() }, {
    taken,
    taken,
  })
  child.lua("require('crease').setup({ options = false })")
  check(
    "a later setup() with the options off gives both back: they fold and draw as Vim has them",
    { child.lua(way), in_the_other() },
    { vims, vims }
  )
  child.lua("require('crease').setup()")
  check("and one with them on again takes them again, their folds open", child.lua(way), taken)
  child.lua("require('crease').setup({ options = false })")
  check("and gives them back again, switched off straight after", child.lua(way), vims)
  child.lua("require('crease').setup()")
  child.lua("require('crease').setup({ line = { enabled = false } })")
  check("the fold line switched off: the folds stay the plugin's, the line is Vim's", child.lua(way), {
    "expr",
    ours,
    "foldtext()",
    99,
  })
  child.lua("require('crease').setup({ options = { foldtext = false } })")
  check("the same by its own switch", child.lua("return vim.wo.foldtext"), "foldtext()")
  child.lua("require('crease').setup()")
  check("and back", child.lua(way), taken)
  child.lua("require('crease').setup({ options = { foldtext = false } })")
  check(
    "the fold line switched off once more is given back once more",
    child.lua("return vim.wo.foldtext"),
    "foldtext()"
  )
  child.lua("require('crease').setup() require('crease').setup({ options = false })")
  check("and so are the folds, taken again since they were last given back", child.lua(way), vims)
  child.stop()

  -- a window taken by a late setup(), with no file shown in it since
  child = lib.child({ cwd = dir, args = { "b.txt" } })
  child.lua("require('crease').setup()")
  local late = child.lua(way)
  child.lua("require('crease').setup({ options = false })")
  check("a window a late setup() took is given back as well", { late, child.lua(way) }, { taken, vims })
  child.stop()

  -- what somebody set by hand is theirs, whatever a setup() switches off
  child = lib.child({ cwd = dir, init = "require('crease').setup({ options = false })\n", args = { "b.txt" } })
  child.lua(("vim.cmd([[setlocal foldmethod=expr foldexpr=%s foldtext=%s]])"):format(ours, text))
  child.lua("require('crease').setup({ options = false })")
  check("a window set to the plugin's expression and fold line by hand keeps them", child.lua(way), {
    "expr",
    ours,
    text,
    0,
  })
  child.stop()

  -- (set before the plugin is ever set up, its switches off: the first
  -- it sees of the window, it is the plugin's way already, and nobody's
  -- doing but its user's)
  child = lib.child({ cwd = dir, args = { "b.txt" } })
  child.lua(("vim.cmd([[setlocal foldmethod=expr foldexpr=%s foldtext=%s]])"):format(ours, text))
  child.lua("require('crease').setup({ options = false })")
  check(
    "a window set by hand before the plugin was set up, with its switches off, keeps what it was set to",
    child.lua(way),
    {
      "expr",
      ours,
      text,
      0,
    }
  )
  child.stop()
  -- (set as each file opens, by a filetype plugin of the user's that runs
  -- before the plugin's own look at the file, with the plugin's switch
  -- off and its fold line on: the window was never the plugin's doing)
  child = lib.child({
    cwd = dir,
    init = ([[
      vim.api.nvim_create_autocmd("FileType", {
        callback = function()
          vim.cmd("setlocal foldmethod=expr foldexpr=%s")
        end,
      })
      require("crease").setup({ options = { foldexpr = false } })
    ]]):format(ours),
    args = { "b.txt" },
  })
  local theirs_by_hand = child.lua(way)
  child.lua("vim.cmd('edit c.txt')")
  check("with the switch off, a file its filetype plugin sets to the plugin's expression keeps it", {
    theirs_by_hand,
    child.lua(way),
  }, { { "expr", ours, text, 0 }, { "expr", ours, text, 0 } })
  child.stop()

  -- kept out by a variable -----------------------------------------------------------------

  child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  child.lua("vim.cmd('badd c.txt') vim.b[vim.fn.bufnr('c.txt')].crease_disable = true vim.cmd('edit c.txt')")
  check("a buffer marked before it is shown is not taken", child.lua(way), vims)
  child.lua("vim.cmd('edit b.txt')")
  check("another buffer in that window is", child.lua(way), taken)
  child.lua("vim.b.crease_disable = true vim.cmd('edit')")
  check("one marked while it is shown is given back when it is shown again", child.lua(way), vims)
  child.lua("vim.b.crease_disable = false vim.cmd('edit')")
  check("and taken again once the mark is false", child.lua(way), taken)
  child.lua("vim.cmd('let w:crease_disable = 1') vim.cmd('edit c.txt') vim.b.crease_disable = nil vim.cmd('edit')")
  check("a window marked, from Vim script: no buffer shown in it is taken", child.lua(way), vims)
  child.lua("vim.cmd('split b.txt')")
  check("a window split from it is its own window, and is taken", child.lua(way), taken)
  child.lua("vim.cmd('wincmd p') vim.cmd('let w:crease_disable = 0') vim.cmd('edit')")
  check("a mark of 0 is no mark", child.lua(way), taken)
  child.stop()

  -- (a window given back for a file, and the file taken in another window
  -- since: when the first is taken again, what it has for the file is
  -- what it was given back with, and no level of its user's)
  child = lib.child({ cwd = dir, init = "vim.o.hidden = true\n" .. setup, args = { "b.txt" } })
  child.lua("vim.cmd('let w:crease_disable = 1') vim.cmd('edit')")
  local given = child.lua(way)
  child.lua("vim.cmd('split') vim.cmd('edit')")
  local beside = child.lua(way)
  child.lua("vim.cmd('wincmd p') vim.cmd('let w:crease_disable = 0') vim.cmd('edit c.txt') vim.cmd('buffer b.txt')")
  check("a window given back, its file taken in another since, then taken again: its folds start open", {
    given,
    beside,
    child.lua(way),
  }, { vims, taken, taken })
  child.stop()

  -- Vim hands a window's values on with no word to anybody: to a window
  -- split from it, and to whichever window the buffer is next shown in.
  -- They are the plugin's doing there as well, and given back alike.
  child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  child.lua("vim.cmd('edit c.txt') vim.cmd('vsplit')")
  local split = child.lua(way)
  child.lua("vim.cmd('let w:crease_disable = 1') vim.cmd('edit')")
  check("a window split from one the plugin has, and then marked, is given back when its file is shown again", {
    split,
    child.lua(way),
  }, { taken, vims })
  child.lua("vim.cmd('buffer b.txt')")
  check("and so is a buffer new to it, which comes with what another window had for it", child.lua(way), vims)
  child.stop()
  child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  child.lua("vim.cmd('split') vim.cmd('vsplit') vim.cmd('tab split')")
  child.lua("require('crease').setup({ options = { foldexpr = false, foldtext = false } })")
  check(
    "a later setup() with its switches off gives back the windows split from one it took",
    child.lua(([[
      local out = {}
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        out[#out + 1] = vim.api.nvim_win_call(win, function()
          %s
        end)
      end
      return out
    ]]):format(way)),
    { vims, vims, vims, vims }
  )
  child.stop()
  child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  child.lua("vim.cmd('edit c.txt') require('crease').setup({ options = false }) vim.cmd('edit b.txt')")
  check("and a buffer that was out of sight then, when it is shown again", child.lua(way), vims)
  -- (given back, a window is its user's: what is set there by hand stays)
  child.lua(("vim.cmd([[setlocal foldmethod=expr foldexpr=%s foldtext=%s]]) vim.cmd('edit')"):format(ours, text))
  check("a window given back and then set to the plugin's expression by hand keeps it", child.lua(way), {
    "expr",
    ours,
    text,
    0,
  })
  child.lua("require('crease').setup() require('crease').setup({ options = false })")
  check("until the plugin has taken it again: then it is given back again", child.lua(way), vims)
  child.stop()
end)
