-- :checkhealth crease, read as its user reads it: what it says of the
-- options given, of Vim's options the plugin leans on, and of the window
-- it was run from. (What it says of setup(), of a session, of the keys,
-- of flash and of errors kept is in the suites of those.)
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local crease = require("crease")
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  -- (whatever terminal the suite is run in)
  vim.env.TERM_PROGRAM, vim.env.TMUX = nil, nil

  --- The report, run from the current window.
  local function report()
    lib.health()
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd("silent bwipeout!")
    return lines
  end
  --- How a report says something: "ok", "warning" or "error" by the
  --- verdict of the first line that holds `text`, "said" for a line with
  --- none, "not said" where no line holds it.
  local function says(lines, text)
    for _, line in ipairs(lines) do
      if line:find(text, 1, true) then
        return (line:find(" OK ", 1, true) and "ok")
          or (line:find("WARNING", 1, true) and "warning")
          or (line:find("ERROR", 1, true) and "error")
          or "said"
      end
    end
    return "not said"
  end
  --- The same for several texts, of one report.
  local function all(lines, texts)
    return vim.tbl_map(function(text)
      return says(lines, text)
    end, texts)
  end
  local function file(name, lines)
    vim.cmd("silent only")
    vim.cmd("silent %bwipeout!")
    vim.fn.writefile(lines or { "one", "  two", "  three", "four" }, dir .. "/" .. name)
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/" .. name))
    return vim.api.nvim_get_current_buf()
  end

  -- before setup() ----------------------------------------------------------------------

  file("a.txt")
  -- (on a Neovim older than the plugin stands on, the plugin does nothing:
  -- the report says that, and does not ask for setup() to be called)
  local has = vim.fn.has
  vim.fn.has = function(feature)
    return feature == "nvim-0.11" and 0 or has(feature)
  end
  local old = report()
  vim.fn.has = has
  check(
    "on an older Neovim it says what is needed, and nothing of a setup() to call",
    all(old, { "Neovim 0.11 or newer is required: the plugin does nothing", "setup() has not been called" }),
    { "error", "not said" }
  )
  check(
    "kept from starting by itself and before setup(), it says so, and nothing of options or windows",
    all(report(), {
      "setup() has not been called, and the plugin was kept from starting by itself",
      "the options given",
      "the window this was run from",
    }),
    { "warning", "not said", "not said" }
  )

  -- the options given -------------------------------------------------------------------

  crease.setup()
  check("with nothing given, every option is at its default", says(report(), "Every option is at its default"), "ok")
  crease.setup({ search = { visit = true }, languages = {} })
  check(
    "an option set to its default is omitted from the report",
    all(report(), { "Every option is at its default", "search.visit" }),
    { "ok", "not said" }
  )
  crease.setup({ caret = {}, keys = { caret = {} }, languages = {} })
  check(
    "empty option tables leave the defaults in place",
    all(report(), { "Every option is at its default", "`caret = ", "`keys.caret" }),
    { "ok", "not said", "not said" }
  )
  crease.setup({
    close_imports = false,
    caret = { cross = true },
    persist = {
      skip_window = function()
        return false
      end,
    },
    keys = { close = { "zc", "zq" }, caret = { w = false, ["<Left>"] = "h" } },
    languages = { nolang = { comment = { "#" } } },
  })
  local listed = report()
  check(
    "each option given another way is listed by its full name, with its value",
    all(listed, {
      "Every option is at its default",
      "`close_imports = false`",
      "`caret.cross = true`",
      "`persist.skip_window = a function`",
      '`keys.close = { "zc", "zq" }`',
      "`keys.caret.w = false`",
      '`keys.caret.<Left> = "h"`',
      '`languages.nolang.comment = { "#" }`',
      "caret.enabled",
    }),
    { "not said", "said", "said", "said", "said", "said", "said", "said", "not said" }
  )
  listed = vim.tbl_filter(function(line)
    return line:match("^%- `[^`]+ = ") ~= nil
  end, listed)
  local sorted = vim.deepcopy(listed)
  table.sort(sorted)
  check("in the order of their names", { #listed, listed }, { 7, sorted })
  crease.setup({ keys = false, options = false })
  check(
    "a table switched off whole is listed as that, and `options = false` as its three switches",
    all(report(), { "`keys = false`", "`options.foldexpr = false`", "`options.foldtext = false`" }),
    { "said", "said", "said" }
  )

  -- Vim's options ---------------------------------------------------------------------

  crease.setup()
  local texts = {
    "'foldopen' has no `search`",
    "'foldopen' has `search` again (last set from",
    "'foldopen' has no `hor`",
    "'foldopen' has `hor` again",
  }
  check("as setup() leaves 'foldopen', it is found well", all(report(), texts), { "ok", "not said", "ok", "not said" })
  vim.opt.foldopen:append("search")
  check(
    "`search` given back to it since is warned of",
    all(report(), texts),
    { "not said", "warning", "ok", "not said" }
  )
  vim.opt.foldopen:remove("search")
  vim.opt.foldopen:append("hor")
  check("and so is `hor`", all(report(), texts), { "ok", "not said", "not said", "warning" })
  vim.opt.foldopen:remove("hor")
  vim.o.foldopen = "all"
  local all_open = report()
  check(
    "`all` enables both search and horizontal motions",
    all(all_open, { "'foldopen' has `all` again", "'foldopen' has no `search`", "'foldopen' has no `hor`" }),
    { "warning", "not said", "not said" }
  )
  check(
    "both suggested commands remove `all` from 'foldopen'",
    all(all_open, { "set foldopen-=all foldopen-=search", "set foldopen-=all foldopen-=hor" }),
    { "said", "said" }
  )
  vim.cmd("set foldopen&")
  crease.setup({ search = { visit = false }, caret = { enabled = false } })
  check(
    "with the visit and the caret off, 'foldopen' is the user's, and the report says only that",
    all(report(), { "`search.visit` is off", "`caret.enabled` is off", "'foldopen' has", "Vim's cursor" }),
    { "said", "said", "not said", "not said" }
  )
  crease.setup({ options = false, line = { enabled = false } })
  check(
    "the switches that are off are said",
    all(report(), { "`options.foldexpr` is off: no window", "`line.enabled` is off: closed folds" }),
    { "said", "said" }
  )
  crease.setup({ options = { foldtext = false } })
  check("each by its own name", says(report(), "`options.foldtext` is off: closed folds"), "said")

  -- Vim's cursor while the caret shows
  crease.setup()
  local bar = "Vim's cursor is made a thin bar"
  check(
    "the hidden cursor: said, with no word of a terminal where none is known to matter",
    all(report(), { bar, "tmux", "Terminal.app" }),
    { "ok", "not said", "not said" }
  )
  vim.env.TMUX = "/tmp/tmux-0/default,1,0"
  check("inside tmux: what tmux has to do", all(report(), { bar, "Inside tmux" }), { "ok", "ok" })
  vim.env.TMUX = nil
  vim.env.TERM_PROGRAM = "Apple_Terminal"
  check("in Terminal.app: a warning, and the option that spares it", all(report(), { bar, "Terminal.app does not" }), {
    "warning",
    "warning",
  })
  vim.env.TERM_PROGRAM = nil
  local guicursor = vim.o.guicursor
  vim.o.guicursor = ""
  check("with no 'guicursor' nothing is hidden, and it says so", all(report(), { bar, "'guicursor' is empty" }), {
    "not said",
    "said",
  })
  vim.o.guicursor = guicursor
  crease.setup({ caret = { hide_cursor = false } })
  check("switched off, that", all(report(), { bar, "`caret.hide_cursor` is off" }), { "not said", "said" })

  -- the window it was run from -------------------------------------------------------------

  crease.setup()
  local window = "the window this was run from"
  local buf = file("served.txt")
  local server = standin.new("folder")
  server.ranges = standin.ranges({ { 1, 2 } })
  server.attach(buf)
  vim.wait(2000, function()
    return require("crease.ranges").has(buf)
  end, 5)
  local plain = standin.new("plain")
  plain.capabilities.foldingRangeProvider = nil
  plain.attach(buf)
  t.wait(50)
  local lines = report()
  check(
    "a file a server folds: named, the plugin's way, its folds the server's by name and number",
    all(lines, {
      window,
      "served.txt`, filetype `text`",
      "It folds the plugin's way",
      "Its folds are its language server's (`folder`): 1",
      "`plain` is attached, and has no folding ranges to give",
      "No language server is attached",
      "There is no treesitter parser for `text`",
      "Its closed folds are drawn as a line of code",
    }),
    { "said", "said", "ok", "ok", "said", "not said", "said", "ok" }
  )
  vim.g.health = { style = "float" }
  check(
    "the same where the report floats over the window",
    all(report(), { "served.txt`, filetype `text`", "Its folds are its language server's (`folder`): 1" }),
    { "said", "ok" }
  )
  vim.g.health = nil
  vim.lsp.get_client_by_id(server.client_id):stop()
  vim.lsp.get_client_by_id(plain.client_id):stop()
  vim.wait(2000, function()
    return #vim.lsp.get_clients() == 0
  end, 5)

  -- a server that has not answered
  buf = file("waiting.txt")
  local slow = standin.new("slow")
  slow.ranges = standin.ranges({ { 1, 2 } })
  slow.held = true
  slow.attach(buf)
  slow.release(1) -- the answer to `initialize`
  vim.wait(2000, function()
    return slow.waiting > 0
  end, 5)
  -- (asked by now, and its answer held: "not yet" is true of a question)
  check("a server that folds and has not answered: said, and the folds are by indentation meanwhile", {
    #slow.asked(),
    all(report(), { "`slow` gives folding ranges, and has not answered yet", "Its folds are by indentation" }),
  }, { 1, { "said", "ok" } })
  slow.release()
  vim.lsp.get_client_by_id(slow.client_id):stop()
  vim.wait(2000, function()
    return #vim.lsp.get_clients() == 0
  end, 5)

  -- no server: treesitter, indentation, nothing
  file("tree.lua", { "local function f(a)", "  return a", "end" })
  check(
    "a file with a parser and no server: treesitter's folds, and its colours",
    all(report(), {
      "It folds the plugin's way",
      "Its folds are treesitter's",
      "No language server is attached to it",
      "There is a treesitter parser for it (`lua`)",
      "drawn as a line of code, coloured by treesitter",
    }),
    { "ok", "ok", "said", "ok", "ok" }
  )
  crease.setup({ sources = { treesitter = false } })
  check(
    "a disabled folding source and an installed parser can coexist",
    all(report(), {
      "Its folds are by indentation",
      "`sources.treesitter` is off",
      "There is a treesitter parser for it (`lua`)",
      "No parser with a folds query is available",
    }),
    { "ok", "ok", "ok", "not said" }
  )
  -- (a language whose regions fold a file by themselves, as Python's
  -- do: Lua told so here, its parser being at hand)
  crease.setup({ languages = { lua = { treesitter = { alone = true, nodes = "(function_declaration) @e" } } } })
  file("own.lua", { "local function f(a)", "  return a", "end" })
  check(
    "a file its language's own regions fold, with no server: it says whose folds they are, and how many",
    all(report(), {
      "Its folds are the regions the plugin reads from its syntax tree: no language server has given it any (1)",
      "Its folds are its language server's",
    }),
    { "ok", "not said" }
  )
  -- (a server that folds, attached to such a file: its ranges are passed
  -- over, and the report says so and whose they are)
  local passed = standin.new("passed")
  passed.ranges = standin.ranges({ { 0, 1 } })
  passed.attach(vim.api.nvim_get_current_buf())
  t.wait(60)
  check(
    "a file its language's own regions fold, with a server that folds: its ranges are passed over, and that is said",
    all(report(), {
      "Its folds are the regions the plugin reads from its syntax tree: the folding ranges of `passed` are passed over for this language (1)",
      "Its folds are its language server's",
    }),
    { "ok", "not said" }
  )
  vim.lsp.get_client_by_id(passed.client_id):stop()
  vim.wait(2000, function()
    return vim.lsp.get_client_by_id(passed.client_id) == nil
  end, 5)
  crease.setup()
  file("b.txt")
  check(
    "one with neither: by indentation, and coloured by Vim's syntax of its filetype's name",
    all(report(), { "Its folds are by indentation", "coloured by Vim's `text` syntax" }),
    { "ok", "ok" }
  )
  vim.cmd("syntax off")
  file("b.txt")
  check("with Vim's syntax off: in one colour", says(report(), "in one colour: nothing colours this buffer"), "ok")
  vim.cmd("syntax on")
  crease.setup({ sources = { treesitter = false, indent = false } })
  file("d.txt")
  check(
    "without an enabled fallback the report does not promise indentation folds",
    all(report(), { "It has no folds", "`sources.indent` is off", "Its folds are by indentation", "without a server" }),
    { "said", "said", "not said", "not said" }
  )
  crease.setup({ sources = { lsp = false } })
  check(
    "when server folding is disabled, the report explains why no server was asked",
    all(report(), { "`sources.lsp` is off", "No language server is attached" }),
    {
      "said",
      "not said",
    }
  )
  crease.setup({ languages = { nolang = { treesitter = { nodes = "(comment) @fold" } } } })
  file("e.txt")
  vim.bo.filetype = "nolang"
  check(
    "without a parser the plugin cannot supplement the server's folds",
    all(report(), { "There is no treesitter parser for `nolang`", "nothing is added to a server's folds" }),
    { "said", "said" }
  )

  -- windows that do not fold the plugin's way
  crease.setup()
  file("f.txt")
  vim.cmd("setlocal foldmethod=marker")
  check(
    "a way of folding chosen for the window: named, and how to give the window back",
    all(report(), {
      "It folds by `marker`, which was chosen for this window (last set from",
      "`:setlocal foldmethod< foldexpr<` and `:edit` give it to the plugin",
      "It folds the plugin's way",
      "Its folds are",
    }),
    { "said", "said", "not said", "not said" }
  )
  vim.cmd("setlocal foldmethod< foldexpr<")
  vim.cmd("edit")
  check("and that does give it back", says(report(), "It folds the plugin's way"), "ok")
  -- (an expression of the window's own that calls the plugin's: its folds
  -- are the plugin's, and nothing is to be given back)
  file("asks.txt")
  function _G.CreaseTestAsks()
    return crease.foldexpr()
  end
  vim.cmd("setlocal foldmethod=expr foldexpr=v:lua.CreaseTestAsks()")
  vim.cmd("normal! zx")
  check(
    "a window whose own expression calls the plugin's: said, with where its folds come from and what draws them",
    all(report(), {
      "It folds by the expression `v:lua.CreaseTestAsks()`, which calls the plugin's",
      "Its folds are by indentation",
      "Its closed folds are drawn by `foldtext()`: the plugin's fold line is given only to a window",
      "left alone",
      "give it to the plugin",
    }),
    { "ok", "ok", "said", "not said", "not said" }
  )
  vim.w.crease_disable = true
  check(
    "and of such a window kept out by a mark: that its expression calls the plugin's all the same",
    all(report(), { "It is kept out by its mark", "That expression calls the plugin's" }),
    { "said", "said" }
  )
  vim.w.crease_disable = nil
  vim.cmd("setlocal foldmethod< foldexpr<")
  _G.CreaseTestAsks = nil
  -- (what the file itself asks for is asked for again whenever it is
  -- read: no setting of the window's takes that away)
  file("moded.txt", { "one", "  two", "four", "# vim: set foldmethod=marker:" })
  check(
    "a way of folding the file's own modeline chose: named, and that it is the file's to change",
    all(report(), {
      "It folds by `marker`, which was chosen for this window (last set from modeline",
      "The file's modeline asks for it whenever the file is read",
      "give it to the plugin",
    }),
    { vim.wo.foldmethod == "marker" and "said" or "the modeline was not read", "said", "not said" }
  )
  vim.cmd("setlocal foldmethod< foldexpr<")
  vim.cmd("edit")
  check("and the same done there gives nothing back: the modeline is read again", {
    vim.wo.foldmethod,
    says(report(), "It folds the plugin's way"),
  }, { "marker", "not said" })
  vim.cmd("setlocal foldmethod=expr foldexpr=MyFolds()")
  check("an expression of its own, by its text", says(report(), "It folds by the expression `MyFolds()`"), "said")
  file("g.txt")
  vim.cmd("diffthis")
  check("diff mode", says(report(), "It is in diff mode"), "said")
  vim.cmd("diffoff!")
  file("h.txt")
  vim.cmd("noautocmd edit " .. vim.fn.fnameescape(dir .. "/a.txt"))
  check(
    "a window given its file with autocommands off: not taken, warned of",
    all(report(), { "which is taken for nobody's choice", "It folds the plugin's way" }),
    { "warning", "not said" }
  )
  vim.cmd("edit")
  check("and taken when the file is shown in it again, as it says", says(report(), "It folds the plugin's way"), "ok")
  vim.cmd("setlocal foldmethod=manual")
  check(
    "a window set to fold by hand since: the same warning, which claims neither cause",
    all(report(), { "It folds by `manual`, which is taken for nobody's choice", "set so by hand since, or" }),
    { "warning", "warning" }
  )
  vim.cmd("help help")
  check("a help window", says(report(), "It shows no file ('buftype' is `help`)"), "said")
  vim.cmd("silent only")
  vim.cmd("enew")
  check(
    "a buffer with no name and no filetype",
    all(report(), { "A buffer with no name, of no filetype", "There is no treesitter parser" }),
    { "said", "not said" }
  )
  crease.setup({ options = false })
  file("i.txt")
  check(
    "with the switch off, a window taken before is given back: how it folds, and the switch",
    says(report(), "It folds by `manual`: `options.foldexpr` is off"),
    "said"
  )
  vim.cmd("setlocal foldmethod=expr foldexpr=" .. require("crease.window.options").foldexpr)
  check(
    "one set to the plugin's expression by hand is the plugin's way, and it says whose doing",
    says(report(), "It folds the plugin's way: set so by hand, `options.foldexpr` being off"),
    "ok"
  )
  vim.cmd("setlocal foldmethod=manual foldexpr=0")
  check(
    "and one that is not: how it folds, and the switch",
    says(report(), "It folds by `manual`: `options.foldexpr` is off"),
    "said"
  )

  crease.setup()
  file("k.txt")
  vim.b.crease_disable = true
  vim.cmd("edit")
  check(
    "a buffer marked to be kept out: said, with how it folds",
    all(report(), { "It is kept out by its mark", "It folds the plugin's way" }),
    { "said", "not said" }
  )
  -- (a mark acts when a file is next shown: until then the window is the
  -- plugin's, and the report says both)
  file("m.txt")
  vim.b.crease_disable = true
  check(
    "a buffer marked while the plugin has its window: that it is the plugin's still, and until when",
    all(report(), {
      "It folds the plugin's way still, though it is marked",
      "It is kept out by its mark",
    }),
    { "said", "not said" }
  )
  vim.b.crease_disable = nil

  -- a fold line of the window's own
  crease.setup()
  file("j.txt")
  vim.cmd("setlocal foldtext=MyText()")
  check(
    "a 'foldtext' of the window's own is named and left",
    says(report(), "Its closed folds are drawn by a 'foldtext' of its own, `MyText()`"),
    "said"
  )

  -- the facts behind the two warnings, typed --------------------------------------------------

  local session = lib.child({
    init = ([[
      Here = %q
      -- (the visit: what a search does where its matches are not highlighted)
      vim.o.shiftwidth, vim.o.hlsearch = 2, false
      require("crease").setup()
      function Served(foldopen)
        vim.cmd("silent only | silent %%bwipeout!")
        vim.cmd("set foldopen&")
        require("crease").setup()
        if foldopen then
          vim.opt.foldopen:append(foldopen)
        end
        local standin = dofile(Here .. "/helpers/server.lua")
        Server = Server or standin.new()
        Server.ranges = standin.ranges({ { 1, 4 } })
        vim.fn.writefile({ "top", "block {", "  one", "  needle", "  two", "}", "bottom" }, "served.txt")
        vim.cmd.edit("served.txt")
        Server.attach(vim.api.nvim_get_current_buf())
        vim.wait(2000, function()
          return require("crease.ranges").has(0)
        end, 5)
        vim.cmd("setlocal foldenable | normal! zM")
        vim.cmd("messages clear")
      end
      function Closed()
        return vim.fn.foldclosed(2) .. ".." .. vim.fn.foldclosedend(2)
      end
    ]]):format(here),
  })
  local function typed(foldopen, ...)
    session.typed("<Esc>")
    session.lua("Served(...)", foldopen)
    local seen = {}
    for _, keys in ipairs({ ... }) do
      session.typed(keys)
      seen[#seen + 1] = session.lua("return Closed()")
    end
    return seen
  end
  check(
    "as setup() leaves 'foldopen': a search opens the fold it lands in, and it closes behind the cursor",
    typed(nil, "gg/needle<CR>", "gg"),
    { "-1..-1", "2..6" }
  )
  check(
    "with `search` given back: the fold stays open, as the report warns",
    typed("search", "gg/needle<CR>", "gg"),
    { "-1..-1", "-1..-1" }
  )
  check(
    "as setup() leaves it: a sideways motion of Vim's own on the fold line leaves the fold closed",
    { typed(nil, "2Gfk")[1], typed(nil, "2Gtk")[1] },
    { "2..6", "2..6" }
  )
  check(
    "with `hor` given back: it opens the fold, as the report warns",
    { typed("hor", "2Gfk")[1], typed("hor", "2Gtk")[1] },
    { "-1..-1", "-1..-1" }
  )
  check("the caret's own steps leave it closed either way", { typed(nil, "2Gl")[1], typed("hor", "2Gl")[1] }, {
    "2..6",
    "2..6",
  })
  session.stop()
end)
