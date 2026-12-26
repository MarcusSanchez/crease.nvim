-- The start. The plugin starts by itself, the first time it has something
-- to do, and what keeps it from that. Each case is a Neovim of its own,
-- started the way someone starts theirs. In most of them the plugin's
-- script is read as in nobody's suite but this one (`by_itself`):
-- everywhere else a suite starts the plugin when it means to, by setup().
--
-- In order: nothing called and no file (it waits; what is no file does
-- not start it; the first file does, and is known for one being read);
-- files that come another way (not there yet, read by a command, in a
-- window not entered); the first file after a start with no file, where
-- it folds its own way; a file on the command line (Neovim's module for
-- language servers left unloaded by it), two, a session there; text
-- in a new buffer; setup() and the plugin's script in either order (it
-- starts the plugin where it is called, and what the init does below it
-- comes after), and options refused; loaded late; kept from starting by itself; the first
-- setup() after a start by itself (the folds kept where it says); the
-- first file opened once Neovim has started (what is kept, a server's
-- folds), and text from standard input; a start
-- that fails; the options from the global variable, taken and refused,
-- beside setup() and with none, and set below a setup() given nothing.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local check = t.check
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h") .. "/start"
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "local function f()", "  return 1", "end", "", "return f" }, dir .. "/a.lua")
  vim.fn.writefile({ "one", "  two", "  three", "four" }, dir .. "/b.txt")
  vim.fn.writefile({ "edit a.lua" }, dir .. "/session.vim")
  -- (a file that folds its own way, by its modeline)
  vim.fn.writefile({ "top {{{", "inner", "}}}", "vim: fdm=marker" }, dir .. "/mark.txt")

  local ours = "expr | v:lua.require'crease'.foldexpr()"
  local defaults = require("crease.config").defaults.keys
  local every_key = 4 + vim.tbl_count(defaults.caret)

  -- What a child's init has before anything else: the default keys the
  -- plugin maps are counted from the first (one mapped and taken back
  -- would not show afterwards), each file says as it is shown whether the
  -- plugin knew it for one that is being read (the plugin forgets that
  -- once it has seen it shown, after this), and a handler of somebody
  -- else's, in a group named like the plugin's own, counts the files it
  -- hears begin to be read.
  local counting = [[
    Mapped, Known, Heard = 0, {}, 0
    vim.api.nvim_create_autocmd("BufReadPre", {
      group = vim.api.nvim_create_augroup("crease_somebody", {}),
      callback = function(ev)
        Heard = Heard + (vim.bo[ev.buf].buftype == "" and 1 or 0)
      end,
    })
    local set = vim.keymap.set
    vim.keymap.set = function(mode, lhs, rhs, opts)
      if type(opts) == "table" and tostring(opts.desc):find("^crease: ") then
        Mapped = Mapped + 1
      end
      return set(mode, lhs, rhs, opts)
    end
    vim.api.nvim_create_autocmd("BufWinEnter", {
      callback = function(ev)
        if vim.bo[ev.buf].buftype == "" and vim.api.nvim_buf_get_name(ev.buf) ~= "" then
          local events = package.loaded["crease.ranges.events"]
          Known[#Known + 1] = events ~= nil and events.loading[ev.buf] == true
        end
      end,
    })
  ]]
  -- What a child says of the plugin in it: where it stands (`state`:
  -- started, waiting), which of its files are loaded, its keys, whether
  -- the autocommands of its wait are there still (`waits`), which parts
  -- listen (by their groups), and how the window folds.
  local seen = [[
    local loaded, keys, waits, parts = {}, 0, false, {}
    for name in pairs(package.loaded) do
      if name:find("^crease") then
        loaded[#loaded + 1] = name
      end
    end
    table.sort(loaded)
    for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
      keys = keys + ((m.desc or ""):find("^crease: ") and 1 or 0)
    end
    for _, a in ipairs(vim.api.nvim_get_autocmds({})) do
      local group = a.group_name or ""
      waits = waits or group == "crease_start"
      if group:find("^crease_") and group ~= "crease_start" and group ~= "crease_somebody" then
        parts[group] = true
      end
    end
    parts = vim.tbl_keys(parts)
    table.sort(parts)
    return {
      state = package.loaded.crease and require("crease").state() or "off",
      loaded = #loaded > 3 and "more" or table.concat(loaded, " "),
      keys = keys,
      waits = waits,
      parts = table.concat(parts, " "),
      folds = vim.wo.foldmethod .. " | " .. vim.wo.foldexpr,
    }
  ]]
  -- (every part that listens, by its group)
  local every_part = "crease_caret crease_expression crease_flash crease_line crease_options crease_persist"
    .. " crease_ranges crease_search crease_search_unfold crease_signs"
  local waiting = { state = "waiting", loaded = "crease", keys = 0, waits = true, parts = "", folds = "manual | 0" }
  local started =
    { state = "started", loaded = "more", keys = every_key, waits = false, parts = every_part, folds = ours }
  --- What :checkhealth says in a child.
  local function report(of)
    return of.lua([[
      vim.cmd("silent checkhealth crease")
      vim.wait(2000, function()
        return vim.api.nvim_buf_line_count(0) > 1
      end, 5)
      local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
      vim.cmd("bwipeout!")
      return text
    ]])
  end
  local function says(text, what)
    return text:find(what, 1, true) ~= nil
  end
  --- How many times a text says something.
  local function times(text, what)
    return select(2, text:gsub(vim.pesc(what), ""))
  end
  local function with(base, over)
    return vim.tbl_extend("force", base, over)
  end

  -- nothing called, no file ---------------------------------------------------------------

  local child = lib.child({ by_itself = true, cwd = dir, init = counting })
  check("no file and nothing called: it waits, and nothing of it is loaded but the file it starts in", {
    child.lua("return vim.g.loaded_crease"),
    child.lua(seen),
  }, { true, waiting })
  local waits = report(child)
  check("the health check says that it waits and what its options are, nothing of a window, and has not started it", {
    says(waits, "has not started yet"),
    says(waits, "Every option is at its default"),
    says(waits, "the window this was run from"),
    child.lua(seen).state,
  }, { true, true, false, "waiting" })
  child.lua("vim.cmd('help help')")
  check("a help file read does not start it", child.lua(seen).state, "waiting")
  child.lua("vim.cmd('helpclose')")
  child.lua("vim.cmd('enew | setlocal buftype=nofile bufhidden=wipe')")
  child.typed("iscratch<Esc>")
  check("nor does text typed into a buffer that is no file", child.lua(seen).state, "waiting")
  child.lua("vim.cmd('bwipeout!')")
  child.lua("vim.cmd.edit('a.lua')")
  check("the first file read starts it: every part set up, the default keys mapped, the window folded its way", {
    child.lua(seen),
    child.lua("return vim.fn.foldlevel(2) > 0"),
    child.lua("return Mapped"),
  }, { started, true, every_key })
  check(
    "that file was known for one being read, though its reading is what started the plugin",
    child.lua("return Known"),
    { true }
  )
  check("and nobody else's handler heard its reading twice, whatever its group is named", child.lua("return Heard"), 1)
  child.lua("vim.cmd.edit('b.txt')")
  check(
    "the next file read is known for one being read too, and folds the plugin's way",
    { child.lua("return Known"), child.lua(seen).folds },
    { { true, true }, ours }
  )
  child.lua("require('crease').setup({ keys = false })")
  check(
    "a setup() after it has started sets it up anew, with what it is told",
    child.lua(seen),
    with(started, { keys = 0 })
  )
  child.stop()

  child = lib.child({ by_itself = true, cwd = dir, init = counting })
  child.lua("vim.cmd.edit('new.txt')")
  check("a file that is not there yet starts it too, and is known for one being read", {
    child.lua(seen),
    child.lua("return Known"),
  }, { started, { true } })
  child.forget()
  child.stop()
  child = lib.child({
    by_itself = true,
    cwd = dir,
    init = counting .. [[
      vim.api.nvim_create_autocmd("BufReadCmd", {
        pattern = "*.own",
        callback = function(ev)
          vim.api.nvim_buf_set_lines(ev.buf, 0, -1, false, { "one", "  two" })
          vim.bo[ev.buf].modified = false
        end,
      })
    ]],
  })
  child.lua("vim.cmd.edit('read.own')")
  check("a file read by a command of somebody's own starts it as it is shown", child.lua(seen), started)
  child.stop()
  child = lib.child({ by_itself = true, cwd = dir, init = counting })
  child.lua([[
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "text" })
    vim.bo[buf].modified = false
    Beside = vim.api.nvim_open_win(buf, false, { split = "below" })
  ]])
  check("a new buffer with text, shown in a window that is not entered, starts it: that window folds its way", {
    child.lua(seen).state,
    child.lua("return vim.wo[Beside].foldmethod .. ' | ' .. vim.wo[Beside].foldexpr"),
  }, { "started", ours })
  child.stop()

  -- The first file after a start with no file, where it folds its own way
  -- (a modeline): the plugin starts as the file begins to be read, and its
  -- window is taken when it is shown, the modeline read by then: it is
  -- left its folds, closed as they come.
  for _, open in ipairs({ "split mark.txt", "tabedit mark.txt", "edit mark.txt" }) do
    child = lib.child({ by_itself = true, cwd = dir, init = counting })
    child.lua("vim.cmd(...)", open)
    check(
      ("the first file after a start with no file (%s; nothing called) folds its own way and is left its folds"):format(
        open
      ),
      { child.lua(seen).state, child.lua("return { vim.wo.foldmethod, vim.wo.foldlevel, vim.fn.foldclosed(1) }") },
      { "started", { "marker", 0, 1 } }
    )
    child.stop()
  end

  -- (with no plugin of Neovim's own to list it, a directory is a buffer
  -- like a file's, by its name alone)
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "." },
    init = "vim.g.loaded_netrw, vim.g.loaded_netrwPlugin = 1, 1\n" .. counting,
  })
  check("a directory on the command line does not start it", child.lua(seen), waiting)
  child.forget()
  child.stop()

  -- nothing called, a file on the command line -------------------------------------------------

  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = counting .. [[
      vim.api.nvim_create_autocmd("VimEnter", {
        callback = function()
          AtEnter = package.loaded.crease and require("crease").state() or "off"
        end,
      })
    ]],
  })
  check("a file on the command line: started before Neovim has, the file known for one being read", {
    child.lua("return AtEnter"),
    child.lua(seen),
    child.lua("return Known"),
    child.lua("return vim.fn.foldlevel(2) > 0"),
  }, { "started", started, { true }, true })
  check(
    "and Neovim's module for language servers, which nobody has loaded, is not loaded by the start",
    child.lua("return package.loaded['vim.lsp'] == nil"),
    true
  )
  child.stop()

  child = lib.child({ by_itself = true, cwd = dir, args = { "-o", "a.lua", "mark.txt" }, init = counting })
  check(
    "two files in two windows: the second, not read yet as the first starts the plugin, is left the folds of its own",
    {
      child.lua(seen).state,
      child.lua([[
      local win = vim.fn.bufwinid("mark.txt")
      return vim.api.nvim_win_call(win, function()
        return { vim.wo.foldmethod, vim.wo.foldlevel, vim.fn.foldclosed(1) }
      end)
    ]]),
    },
    { "started", { "marker", 0, 1 } }
  )
  child.stop()

  child = lib.child({ by_itself = true, cwd = dir, args = { "-S", "session.vim" }, init = counting })
  check("a file a session reads starts it", { child.lua(seen), child.lua("return Known") }, { started, { true } })
  child.stop()

  -- text in a new buffer -------------------------------------------------------------------

  child = lib.child({ by_itself = true, cwd = dir, init = counting })
  child.typed("ione<Esc>")
  check("no file, text typed into the empty buffer: started, and its window taken", child.lua(seen), started)
  child.stop()
  child = lib.child({ by_itself = true, cwd = dir, init = counting })
  child.lua("vim.fn.setreg('a', 'one')")
  child.typed('"ap')
  child.lua("vim.wait(1000, function() return require('crease').state() == 'started' end, 5)")
  check("text put there with no Insert mode does the same", child.lua(seen), started)
  child.stop()

  -- setup() and the plugin's script, in either order ------------------------------------------

  local quiet = "require('crease').setup({ keys = false, options = { foldlevel = false } })\n"
  child = lib.child({ by_itself = true, cwd = dir, init = counting .. quiet })
  check("setup() in the init, no file: it starts there and then, with its options, every part set up", {
    child.lua(seen),
    child.lua("return require('crease.config').given.keys"),
  }, { with(started, { keys = 0 }), false })
  child.stop()
  -- (what the init does below setup() comes after the plugin's own, as it
  -- always has: a fold level set there as a file is shown stands)
  vim.fn.writefile({ "local function f()", "  return 1", "end", "", "return f" }, dir .. "/below.lua")
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "below.lua" },
    init = "require('crease').setup()\n"
      .. "vim.api.nvim_create_autocmd('BufWinEnter', { callback = function() vim.cmd('setlocal foldlevel=0') end })\n",
  })
  check(
    "a handler made below setup() in the init runs after the plugin's own: the fold level it sets stands",
    child.lua("return { vim.wo.foldlevel, vim.fn.foldclosed(2) ~= -1 }"),
    { 0, true }
  )
  child.stop()
  child = lib.child({ by_itself = true, cwd = dir, args = { "a.lua" }, init = counting .. quiet })
  check(
    "setup() in the init and the script after it (Neovim's order): started once, with its options, no default key mapped first",
    {
      child.lua(seen),
      child.lua("return Mapped"),
      child.lua("return Known"),
      child.lua("return vim.wo.foldlevel"),
    },
    { with(started, { keys = 0 }), 0, { true }, 0 }
  )
  child.stop()
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = counting .. "vim.cmd.runtime('plugin/crease.lua')\n" .. quiet,
  })
  check("the script first and setup() at once after it (a plugin manager's order): the same", {
    child.lua(seen),
    child.lua("return Mapped"),
    child.lua("return Known"),
  }, { with(started, { keys = 0 }), 0, { true } })
  child.stop()
  child =
    lib.child({ by_itself = true, cwd = dir, init = "Raised = { pcall(require('crease').setup, { no_such = 1 }) }" })
  check(
    "an option that is none is said where setup() is called, while Neovim starts too",
    child.lua("return { Raised[1], tostring(Raised[2]):find('no_such', 1, true) ~= nil, (require('crease').state()) }"),
    { false, true, "refused" }
  )
  child.stop()
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = counting .. "pcall(require('crease').setup, { no_such = 1 })\n",
  })
  local refused = report(child)
  check("options refused in the init: the plugin does not start by itself with others, and the health check says why", {
    child.lua(seen).state,
    child.lua(seen).parts,
    child.lua("return vim.wo.foldmethod"),
    says(refused, "The options given were refused"),
  }, { "refused", "", "manual", true })
  child.lua("require('crease').setup()")
  check("a setup() that is taken starts it", child.lua(seen), started)
  child.stop()
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = counting .. "pcall(require('crease').setup, { no_such = 1 })\n" .. quiet,
  })
  check("options refused and then options taken, both in the init: started by the second call, with those", {
    child.lua(seen),
    child.lua("return Mapped"),
  }, { with(started, { keys = 0 }), 0 })
  child.stop()
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = counting .. quiet .. "Second = pcall(require('crease').setup, { no_such = 1 })\n",
  })
  check("options taken and then options refused, both in the init: it goes on with the first", {
    child.lua("return Second"),
    child.lua(seen),
  }, { false, with(started, { keys = 0 }) })
  child.stop()

  -- loaded late: by a plugin manager, at an event or a key --------------------------------------

  -- (the script is kept from running as Neovim starts, and read by hand
  -- later, as a plugin manager reads it)
  local late = "vim.g.loaded_crease = nil\nvim.cmd.runtime('plugin/crease.lua')\n"
  local settle = "vim.wait(1000, function() return require('crease').state() == 'started' end, 5)\n"
  child = lib.child({ cwd = dir, args = { "a.lua" }, init = counting })
  check("the script kept from running: nothing of the plugin is loaded, the file folds as Neovim has it", {
    child.lua("return package.loaded.crease == nil"),
    child.lua("return vim.wo.foldmethod"),
  }, { true, "manual" })
  child.lua(late .. "At_once = require('crease').state()\n" .. settle)
  check("loaded late with a file shown and nothing called: started a moment later, the file taken up", {
    child.lua("return At_once"),
    child.lua(seen),
    child.lua("return Mapped"),
  }, { "waiting", started, every_key })
  child.stop()
  child = lib.child({ cwd = dir, args = { "a.lua" }, init = counting })
  child.lua(late .. quiet .. "At_once = require('crease').state()\nvim.wait(50)")
  check("loaded late with setup() at once after the script: started by that, once, no default key mapped first", {
    child.lua("return At_once"),
    child.lua(seen),
    child.lua("return Mapped"),
  }, { "started", with(started, { keys = 0 }), 0 })
  child.stop()
  child = lib.child({ cwd = dir, init = counting })
  child.lua(late .. "vim.wait(50)")
  check("loaded late with no file shown: it waits for one", child.lua(seen), waiting)
  child.lua("vim.cmd.edit('a.lua')")
  check("and starts at the first", { child.lua(seen), child.lua("return Known") }, { started, { true } })
  child.stop()
  vim.fn.writefile({}, dir .. "/empty.txt")
  child = lib.child({ cwd = dir, args = { "empty.txt" }, init = counting })
  child.lua(late .. settle)
  check("loaded late with a file shown that has no text: started", child.lua(seen).state, "started")
  child.stop()
  for _, text in ipairs({ { "one line of text", { "one" } }, { "text below an empty first line", { "", "two" } } }) do
    child = lib.child({ cwd = dir, init = counting })
    child.lua("vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)", text[2])
    child.lua(late .. settle)
    check("loaded late with a new buffer shown that has " .. text[1] .. ": started", child.lua(seen).state, "started")
    child.stop()
  end
  -- (a plugin manager that loads the plugin at an event of the file's own,
  -- while Neovim is starting: the file has been read and shown when the
  -- plugin waits, and no event of it is to come)
  child = lib.child({
    cwd = dir,
    args = { "a.lua" },
    init = counting .. [[
      vim.api.nvim_create_autocmd("BufEnter", {
        once = true,
        callback = function()
          vim.g.loaded_crease = nil
          vim.cmd.runtime("plugin/crease.lua")
          InEvent = require("crease").state()
        end,
      })
    ]],
  })
  check(
    "loaded at a file's own event while Neovim starts, nothing called: it waits, and has started by the end of startup",
    {
      child.lua("return InEvent"),
      child.lua(seen),
    },
    { "waiting", started }
  )
  child.stop()
  child = lib.child({
    cwd = dir,
    args = { "a.lua" },
    init = counting .. [[
      vim.api.nvim_create_autocmd("BufEnter", {
        once = true,
        callback = function()
          vim.g.loaded_crease = nil
          vim.cmd.runtime("plugin/crease.lua")
          require("crease").setup({ keys = false })
          InEvent = require("crease").state()
        end,
      })
    ]],
  })
  check("loaded there with setup() after the script: started by that, there and then, no default key mapped", {
    child.lua("return InEvent"),
    child.lua(seen),
    child.lua("return Mapped"),
  }, { "started", with(started, { keys = 0 }), 0 })
  child.stop()

  -- kept from starting by itself ---------------------------------------------------------------

  child = lib.child({ cwd = dir, args = { "a.lua" }, init = counting .. "require('crease').setup()\n" })
  check("the script kept from running and setup() in the init: started by setup(), the file known for one being read", {
    child.lua(seen),
    child.lua("return Known"),
  }, { started, { true } })
  child.stop()
  child = lib.child({ cwd = dir, args = { "a.lua" } })
  child.lua("require('crease').setup()")
  check("and setup() once Neovim has started starts it there and then", child.lua(seen), started)
  child.stop()

  -- the first setup() after a start by itself ---------------------------------------------------

  -- A fold kept where setup() says (`persist.dir`): closed, and kept as
  -- the Neovim is left. (In a file no case above has opened: one that left
  -- with its folds closed has them kept in the default place, where a
  -- start with the defaults finds them.)
  vim.fn.writefile({ "local function f()", "  return 1", "end", "", "return f" }, dir .. "/kept.lua")
  local place = dir .. "/kept"
  local named = ("require('crease').setup({ persist = { dir = %q } })\n"):format(place)
  local closes = "vim.wait(1000, function() return vim.fn.foldclosed(2) ~= -1 end, 5)\nreturn vim.fn.foldclosed(2)"
  child = lib.child({ cwd = dir, args = { "kept.lua" }, init = named })
  child.lua("vim.cmd('1foldclose')")
  local kept = child.lua("return vim.fn.foldclosed(2)")
  child.stop()
  -- (setup() from a callback at the end of startup: the file has started
  -- the plugin by then, with the defaults, their place for folds among them)
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "kept.lua" },
    init = counting .. ("vim.api.nvim_create_autocmd('VimEnter', { callback = function() %s end })\n"):format(named),
  })
  local again = child.lua(closes)
  local told = report(child)
  child.lua("vim.cmd('silent write')")
  child.stop()
  child = lib.child({ cwd = dir, args = { "kept.lua" }, init = named })
  check(
    "a setup() that names where folds are kept, come after the file had started the plugin: the fold is closed from there, and kept still",
    {
      kept,
      again,
      child.lua(closes),
    },
    { 1, 1, 1 }
  )
  check("and the health check says what the defaults did meanwhile", {
    says(told, "after the plugin had started by itself"),
    says(told, "The plugin has started"),
  }, { true, true })
  child.stop()
  -- (no such word where the options were there before the start, however
  -- many times setup() is called after it)
  child = lib.child({ by_itself = true, cwd = dir, args = { "kept.lua" }, init = quiet })
  child.lua("require('crease').setup({ close_imports = false })")
  local twice = report(child)
  child.stop()
  child = lib.child({ cwd = dir, args = { "kept.lua" } })
  child.lua("require('crease').setup()\nrequire('crease').setup({ close_imports = false })")
  local second = report(child)
  check("a second setup() is no such thing: the health check has no word of the defaults", {
    says(twice, "after the plugin had started by itself"),
    says(second, "after the plugin had started by itself"),
    says(twice, "The plugin has started"),
    says(second, "The plugin has started"),
  }, { false, false, true, true })
  child.stop()
  child = lib.child({ by_itself = true, cwd = dir, args = { "kept.lua" } })
  child.lua("require('crease').setup()")
  local nothing = report(child)
  check("nor is a first setup() that gives no option: the defaults the start had are its own", {
    says(nothing, "after the plugin had started by itself"),
    says(nothing, "The plugin has started"),
  }, { false, true })
  child.stop()

  -- the first file opened once Neovim has started: what is kept, and what a server gives ------------

  -- (the start comes as the file begins to be read, with Neovim started
  -- already: what was closed in the file is closed again all the same,
  -- and drawn the plugin's way. In a file no other case opens.)
  vim.fn.writefile({ "local function f()", "  return 1", "end", "", "return f" }, dir .. "/again.lua")
  child = lib.child({ by_itself = true, cwd = dir })
  child.lua("vim.cmd.edit('again.lua')\nvim.cmd('1foldclose')")
  local closed = child.lua("return vim.fn.foldclosed(2)")
  child.stop()
  child = lib.child({ by_itself = true, cwd = dir })
  child.lua("vim.cmd.edit('again.lua')")
  check("a file opened once Neovim has started, the plugin started by it: what was closed there is closed again", {
    closed,
    child.lua("vim.wait(1000, function() return vim.fn.foldclosed(2) ~= -1 end, 5)\nreturn vim.fn.foldclosed(2)"),
    child.lua("return (vim.fn.foldtextresult(1):gsub('%s+$', ''))"),
  }, { 1, 1, "local function f() ... end" })
  child.stop()
  -- (and a server there for it: its folds are the file's, its imports closed)
  vim.fn.writefile({ "a {", "}", "", "", "b {", "  c {", "  }", "}" }, dir .. "/served.sfx")
  child = lib.child({
    by_itself = true,
    cwd = dir,
    init = ([[
      vim.filetype.add({ extension = { sfx = "standinft" } })
      local standin = dofile(%q)
      Server = standin.new()
      Server.ranges = standin.ranges({ { 0, 1, "imports" }, { 4, 7 }, { 5, 6 } })
      Server.enable({ "standinft" })
    ]]):format(vim.env.CREASE_ROOT .. "/tests/helpers/server.lua"),
  })
  child.lua("vim.cmd.edit('served.sfx')")
  check(
    "and a server's folds are the file's, its imports closed",
    child.lua([[
      vim.wait(2000, function() return require("crease.ranges").has(0) end, 5)
      vim.wait(1000, function() return vim.fn.foldclosed(1) ~= -1 end, 5)
      return { require("crease.ranges").has(0), vim.fn.foldlevel(6), vim.fn.foldclosed(1) }
    ]]),
    { true, 2, 1 }
  )
  child.stop()
  -- (a file from standard input, which a child of the library's cannot be
  -- given: a Neovim of its own, the plugin on its runtime path)
  vim.fn.writefile(
    { ("vim.o.runtimepath = %q .. ',' .. vim.o.runtimepath"):format(vim.env.CREASE_ROOT) },
    dir .. "/stdin-init.lua"
  )
  vim.fn.writefile({
    "local seen = { (require('crease').state()), vim.wo.foldmethod, vim.wo.foldlevel, vim.fn.foldclosed(1) }",
    ("vim.fn.writefile({ vim.json.encode(seen) }, %q)"):format(dir .. "/stdin-seen"),
    "vim.cmd('qall!')",
  }, dir .. "/stdin-after.lua")
  local piped = vim
    .system({
      vim.v.progpath,
      "--clean",
      "--headless",
      "-u",
      dir .. "/stdin-init.lua",
      "-c",
      "luafile " .. dir .. "/stdin-after.lua",
      "-",
    }, { stdin = "top {{{\ninner\n}}}\nvim: fdm=marker\n", text = true })
    :wait(10000)
  check(
    "text from standard input starts it, and is left the folds of its own",
    { vim.fn.filereadable(dir .. "/stdin-seen") == 1 and vim.fn.readfile(dir .. "/stdin-seen")[1], piped.stderr },
    { '["started","marker",0,1]', "" }
  )

  -- a start that fails -----------------------------------------------------------------------

  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = [[package.preload["crease.signs"] = function() error("staged") end]],
  })
  local failed = report(child)
  check("a start that fails part of the way is said once, and the health check does not call it started", {
    times(child.messages(), "the plugin's start failed"),
    says(failed, "not all of it"),
    says(failed, "OK The plugin has started"),
    says(failed, "staged"),
  }, { 1, true, false, true })
  -- (options refused then change nothing: the start that failed is what it was)
  child.lua("Refused = pcall(require('crease').setup, { no_such = 1 })")
  check("options refused after a start that failed leave it as it was: the health check does not call it refused", {
    child.lua("return Refused"),
    child.lua("return (require('crease').state())"),
    says(report(child), "The options given were refused"),
    says(report(child), "not all of it"),
  }, { false, "failed", false, true })
  -- (a setup() whose start fails too: it raises where it is called)
  child.lua("package.loaded['crease.signs'] = nil\nRaised = pcall(require('crease').setup)")
  check("a setup() whose start fails as well raises, and the health check still does not call it started", {
    child.lua("return Raised"),
    says(report(child), "not all of it"),
    says(report(child), "OK The plugin has started"),
  }, { false, true, false })
  -- (what failed put right, and setup() called: every part is set up)
  child.lua("package.preload['crease.signs'], package.loaded['crease.signs'] = nil, nil\nrequire('crease').setup()")
  local mended = report(child)
  check("a setup() that sets everything up after that: started, and the health check calls it so", {
    child.lua(seen).parts,
    says(mended, "OK The plugin has started"),
    says(mended, "not all of it"),
  }, { every_part, true, false })
  child.forget({ "the plugin's start failed" })
  child.lua("local guard = require('crease.guard')\nguard.errors, guard.counts = {}, {}")
  child.stop()
  -- (a setup() that comes while Neovim is still starting, after the start
  -- that failed: for it too the plugin has started, and it starts it anew)
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = [[
      package.preload["crease.signs"] = function() error("staged") end
      vim.api.nvim_create_autocmd("BufReadPost", {
        once = true,
        callback = function()
          package.preload["crease.signs"], package.loaded["crease.signs"] = nil, nil
          require("crease").setup()
        end,
      })
    ]],
  })
  check("a setup() while Neovim starts, after a start that failed there: every part is set up by it", {
    child.lua(seen).parts,
    child.lua(seen).state,
  }, { every_part, "started" })
  child.forget({ "the plugin's start failed" })
  -- (seen above, and set aside: a child is to leave with nothing caught)
  child.lua("local guard = require('crease.guard')\nguard.errors, guard.counts = {}, {}")
  child.stop()

  -- the options from a global variable ---------------------------------------------------------

  -- (`vim.g.crease`: what a variable keeps of a table of options, and
  -- what a function gives, which is any table)
  local from = "return require('crease.config').from"
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = counting .. "vim.g.crease = { keys = false, options = { foldlevel = false }, close_imports = false }\n",
  })
  check("options in `vim.g.crease`, nothing called: started with them, no default key mapped first", {
    child.lua(seen),
    child.lua("return Mapped"),
    child.lua("return vim.wo.foldlevel"),
    child.lua("return require('crease.config').options.close_imports"),
    child.lua(from),
  }, { with(started, { keys = 0 }), 0, 0, false, "vim.g.crease" })
  check(
    "the health check says where the options came from",
    says(report(child), "The options were read from `vim.g.crease`"),
    true
  )
  child.lua("require('crease').setup({ close_imports = true })")
  check("a setup() after that sets the plugin up anew with its own, and is no late one", {
    child.lua(seen).keys,
    child.lua(from),
    says(report(child), "after the plugin had started by itself"),
  }, { every_key, "setup()", false })
  child.stop()
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = [[
      vim.g.crease = function()
        return {
          keys = { toggle = false, close = false, toggle_all = false, close_all = false, caret = { Q = { "W", cross = false } } },
          persist = { skip_window = function() return true end },
        }
      end
    ]],
  })
  check("a function there gives the options: a function among them, and a key with a name and a field", {
    child.lua(seen).state,
    child.lua("return vim.fn.maparg('Q', 'n', false, true).desc"),
    child.lua("return require('crease.config').options.persist.skip_window(0)"),
    child.lua("return vim.fn.maparg('za', 'n')"),
  }, { "started", "crease: W along a fold line", true, "" })
  child.stop()
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = "vim.g.crease = { keys = { caret = { Q = { key = 'W', cross = false } } } }\n",
  })
  check("a key's second spelling, which a variable keeps, is the same key", {
    child.lua("return vim.fn.maparg('Q', 'n', false, true).desc"),
    child.lua([[
      vim.cmd("normal! zM")
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      return vim.fn.maparg("Q", "n", false, true).callback()
    ]]),
  }, { "crease: W along a fold line", "<Cmd>lua require('crease.caret').motion(\"W\", nil, false)<CR>" })
  child.stop()
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = counting .. "vim.g.crease = { keys = false }\nrequire('crease').setup({ close_imports = false })\n",
  })
  check("the variable and setup() both: setup()'s options hold, and the health check says so", {
    child.lua(seen),
    child.lua(from),
    says(report(child), "`vim.g.crease` is set too: the options given to setup() hold"),
  }, { started, "setup()", true })
  child.stop()
  child = lib.child({ by_itself = true, cwd = dir, init = "vim.g.crease = { keys = false }\n" })
  check("while the plugin waits the variable is not read yet, and the health check says it will be", {
    child.lua(from),
    says(report(child), "`vim.g.crease` is set: it is read as the plugin starts"),
  }, { vim.NIL, true })
  child.stop()
  child = lib.child({ cwd = dir, args = { "a.lua" }, init = counting })
  child.lua("vim.g.crease = { keys = false }\n" .. late .. settle)
  check("loaded late, the variable set before the plugin's script is read: started with it", {
    child.lua(seen),
    child.lua("return Mapped"),
  }, { with(started, { keys = 0 }), 0 })
  child.stop()
  -- what is refused of it: said once, with the variable's name, and the
  -- plugin does not start with other options
  local refusals = {
    ["an option that is none"] = {
      "vim.g.crease = { line = { no_such = 1 } }",
      "crease: `vim.g.crease.line.no_such` is not an option",
    },
    ["no table"] = {
      "vim.g.crease = 3",
      "crease: `vim.g.crease` is to be a table of options, or a function that gives one, not a number",
    },
    ["a function that raises"] = {
      "vim.g.crease = function() Asked = (Asked or 0) + 1 error('my own', 0) end",
      "crease: `vim.g.crease` raised an error: my own",
    },
    ["a function that gives nothing"] = {
      "vim.g.crease = function() Asked = (Asked or 0) + 1 end",
      "crease: `vim.g.crease` is to be a table of options, or a function that gives one, not a nil",
    },
  }
  for _, what in ipairs({
    "an option that is none",
    "no table",
    "a function that raises",
    "a function that gives nothing",
  }) do
    local staged = refusals[what]
    child = lib.child({ by_itself = true, cwd = dir, args = { "a.lua" }, init = counting .. staged[1] .. "\n" })
    local said, health = child.messages(), report(child)
    check(
      "`vim.g.crease` refused ("
        .. what
        .. "): said once, with its name, the plugin not started, the health check has the error",
      {
        times(said, staged[2]),
        child.lua(seen).state,
        child.lua(seen).parts,
        says(health, "The options given were refused"),
        says(health, staged[2]),
      },
      { 1, "refused", "", true, true }
    )
    child.lua("vim.cmd.edit('b.txt')")
    check("and the next file does not start it, nor ask the variable again (" .. what .. ")", {
      child.lua(seen).state,
      child.lua(seen).waits,
      child.lua("return Asked or 1"),
    }, { "refused", false, 1 })
    child.forget({ "vim.g.crease" })
    child.lua("vim.g.crease = { keys = false }\nrequire('crease').setup()")
    local after = report(child)
    check(
      "the variable put right and setup() called starts it then, and the health check has no failed start ("
        .. what
        .. ")",
      {
        child.lua(seen),
        says(after, "The plugin has started"),
        says(after, "not all of it"),
      },
      { with(started, { keys = 0 }), true, false }
    )
    child.forget({ "vim.g.crease" })
    child.stop()
  end
  -- (Neovim has started when the first file comes: the setup() inside the
  -- function starts the plugin there and then)
  child = lib.child({
    by_itself = true,
    cwd = dir,
    init = counting .. "vim.g.crease = function() require('crease').setup({ keys = false }) end\n",
  })
  child.lua("vim.cmd.edit('a.lua')")
  check("a function there that calls setup() itself and gives nothing: started by that, and the health check says so", {
    child.lua(seen),
    says(report(child), "OK The plugin has started"),
  }, { with(started, { keys = 0 }), true })
  child.forget({ "vim.g.crease" })
  child.stop()
  -- the variable and setup(), by who gives options
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = counting
      .. "vim.g.crease = function() Asked = (Asked or 0) + 1 return { keys = false } end\nrequire('crease').setup({ close_imports = false })\n",
  })
  check("where setup() gave options the variable's function is not asked", {
    child.lua("return Asked or 0"),
    child.lua(seen).keys,
  }, { 0, every_key })
  child.stop()
  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = counting
      .. "vim.g.crease = function() Asked = (Asked or 0) + 1 return { keys = false } end\nrequire('crease').setup({})\n",
  })
  check("a setup() given no option leaves the options to the variable", {
    child.lua(seen),
    child.lua("return Mapped"),
    child.lua(from),
    child.lua("return Asked"),
  }, { with(started, { keys = 0 }), 0, "vim.g.crease", 1 })
  child.stop()
  child = lib.child({ cwd = dir, args = { "a.lua" }, init = counting .. "vim.g.crease = { keys = false }\n" })
  check("the plugin kept from starting by itself, the variable set: nothing of it yet", child.lua(seen).state, "off")
  child.lua("require('crease').setup()")
  check("and a setup() with nothing in it starts it with the variable's options", {
    child.lua(seen),
    child.lua("return Mapped"),
    child.lua(from),
  }, { with(started, { keys = 0 }), 0, "vim.g.crease" })
  child.stop()
  child = lib.child({ by_itself = true, cwd = dir, args = { "a.lua" }, init = counting })
  child.lua("vim.g.crease = { keys = false }")
  check("the variable set after the plugin has started is not read, and the health check says so", {
    child.lua(seen).keys,
    says(report(child), "was set after the plugin had started: it is not read"),
  }, { every_key, true })
  child.stop()
  -- (loaded late: the start put off a moment is called off by options refused meanwhile)
  child = lib.child({ cwd = dir, args = { "a.lua" }, init = counting .. "vim.g.crease = { keys = false }\n" })
  child.lua(late .. "Raised = pcall(require('crease').setup, { no_such = 1 })\nvim.wait(100)")
  check(
    "loaded late and setup() refused at once: the start a moment later does not come, with the variable's options or any",
    {
      child.lua("return Raised"),
      child.lua(seen).state,
      child.lua(seen).parts,
    },
    { false, "refused", "" }
  )
  child.stop()

  -- the variable set below a setup() that was given nothing ---------------------------------------

  child = lib.child({
    by_itself = true,
    cwd = dir,
    args = { "a.lua" },
    init = "require('crease').setup()\nvim.g.crease = { close_imports = false }\n",
  })
  local below = report(child)
  check(
    "the variable set below a setup() given nothing is not read, and the health check says that, not that setup()'s hold",
    {
      child.lua("return require('crease.config').options.close_imports"),
      says(below, "was set after the plugin had started"),
      says(below, "the options given to setup() hold"),
    },
    { true, true, false }
  )
  child.forget({ "vim.g.crease" })
  child.stop()
end)
