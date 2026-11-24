-- Which windows fold the plugin's way, in Neovims started as people start
-- theirs: setup() in the init or called late, buffers shown before it,
-- sessions from before the plugin, and the windows that are to be left
-- alone.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  local check = t.check
  local ours = require("crease.options").foldexpr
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
  check(
    "setup() in the init, no file: the empty window Neovim starts with is taken too",
    child.lua(folding).now,
    plugins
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
  child.lua("vim.cmd('bwipeout!') vim.cmd('silent! only') vim.cmd('edit .')")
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
  -- (Neovim 0.11's own directory browser keeps a session with no screen
  -- from leaving cleanly once it has listed a directory, this plugin
  -- there or not: that, and nothing else, is let pass there)
  local left, how = pcall(child.stop)
  if not left and not (vim.fn.has("nvim-0.12") == 0 and tostring(how):find("did not quit cleanly", 1, true)) then
    error(how, 0)
  end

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
end)
