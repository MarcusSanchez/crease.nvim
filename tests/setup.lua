-- setup(): the defaults, and the user's options merged over them.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local config = require("crease.config")
  t.check("the suite runs in a Neovim that has started", { vim.v.vim_did_enter, vim.fn.has("vim_starting") }, { 1, 0 })
  t.check("the plugin file ran", vim.g.loaded_crease, true)
  t.check("the options start as the defaults", config.options, config.defaults)

  -- on a Neovim older than the plugin stands on, setup() says so and does
  -- nothing: no option taken in, no autocommand, no key. And none of the
  -- plugin's modules is loaded there for it: one of them might ask at
  -- once for what that Neovim lacks.
  local function loaded()
    local names = {}
    for name in pairs(package.loaded) do
      if name:find("^crease%.") then
        names[#names + 1] = name
      end
    end
    table.sort(names)
    return names
  end
  local loaded_before = loaded()
  local function made()
    local groups, keys = {}, 0
    for _, a in ipairs(vim.api.nvim_get_autocmds({})) do
      if (a.group_name or ""):find("^crease") then
        groups[a.group_name] = true
      end
    end
    for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
      keys = keys + ((m.desc or ""):find("^crease") and 1 or 0)
    end
    return { #vim.tbl_keys(groups), keys, config.configured, vim.deep_equal(config.options, config.defaults) }
  end
  local has, notify, said = vim.fn.has, vim.notify, {}
  vim.fn.has = function(feature)
    return feature == "nvim-0.11" and 0 or has(feature)
  end
  vim.notify = function(msg, level)
    said[#said + 1] = { msg, level }
  end
  package.loaded["crease"] = nil
  local ran = pcall(function()
    require("crease").setup({ close_imports = false })
  end)
  local loaded_there = loaded()
  vim.fn.has, vim.notify = has, notify
  package.loaded["crease"] = nil
  t.check("on an older Neovim setup() says what it needs, raises nothing and sets nothing up", {
    ran,
    said,
    made(),
    vim.deep_equal(loaded_there, loaded_before),
  }, {
    true,
    { { "crease.nvim needs Neovim 0.11 or newer: nothing is set up", vim.log.levels.ERROR } },
    { 0, 0, false, true },
    true,
  })

  require("crease").setup()
  t.check("on this one it sets the plugin up", { made()[1] > 0, made()[2] > 0, made()[3] }, { true, true, true })
  t.check("setup() with nothing keeps the defaults", config.options, config.defaults)

  -- Which of the autocommands setup() makes go through the guard
  -- (crease.guard), so that an error in one is kept and said once: by
  -- group, the events whose function the guard's wrapper made. They are
  -- those that come often: at a move of the cursor, whenever Vim is idle,
  -- as the text or the mode changes.
  local guarded = {}
  for _, a in ipairs(vim.api.nvim_get_autocmds({})) do
    local group = (a.group_name or ""):match("^crease_(.*)")
    local from = type(a.callback) == "function" and debug.getinfo(a.callback, "S").source or ""
    if group and from:find("/lua/crease/guard.lua", 1, true) then
      guarded[group] = guarded[group] or {}
      table.insert(guarded[group], a.event)
    end
  end
  for _, events in pairs(guarded) do
    table.sort(events)
  end
  t.check("the autocommands that go through the guard, by group: those of a move, an idle moment, a change", guarded, {
    caret = {
      "BufLeave",
      "CursorMoved",
      "InsertEnter",
      "InsertEnter",
      "InsertLeave",
      "ModeChanged",
      "ModeChanged",
      "SafeState",
      "TextChanged",
      "WinEnter",
      "WinLeave",
    },
    expression = { "InsertLeave", "SafeState", "TextChanged" },
    line = { "DiagnosticChanged" },
    ranges = { "LspNotify" },
    search = { "CursorMoved", "User", "User" },
    search_unfold = { "CmdlineChanged", "CmdlineChanged", "User" },
  })

  require("crease").setup({ caret = { hide_cursor = false }, close_imports = false })
  t.check("an option is overridden", config.options.close_imports, false)
  t.check("a nested option is overridden", config.options.caret.hide_cursor, false)
  t.check("its siblings keep their defaults", config.options.caret.enabled, true)
  t.check("the defaults are untouched", config.defaults.caret.hide_cursor, true)

  require("crease").setup({})
  t.check("a second setup() starts from the defaults again", config.options, config.defaults)

  -- what setup() does not take, it says, and changes nothing
  require("crease").setup({ close_imports = false })
  local function refused(opts)
    local ok, why = pcall(require("crease").setup, opts)
    return { ok, (tostring(why):gsub("^.-crease: ", "crease: ")), config.options.close_imports }
  end
  t.check(
    "something that is no table",
    refused("fast"),
    { false, "crease: setup() takes a table of options, not a string", false }
  )
  t.check("an option there is none of", refused({ close_import = true }), {
    false,
    "crease: `close_import` is not an option",
    false,
  })
  t.check(
    "a nested one",
    refused({ sources = { lsps = true } }),
    { false, "crease: `sources.lsps` is not an option", false }
  )
  t.check("a value of the wrong kind", refused({ close_imports = "no" }), {
    false,
    "crease: `close_imports` is to be true or false, not a string",
    false,
  })
  t.check("a group of options switched off that cannot be", refused({ sources = false }), {
    false,
    "crease: `sources` is to be a table, not a boolean",
    false,
  })
  t.check("a number where a switch is wanted", refused({ options = { foldlevel = 0 } }), {
    false,
    "crease: `options.foldlevel` is to be true or false, not a number",
    false,
  })
  t.check("a word where the caret's switch for floating windows is wanted", refused({ caret = { floats = "caret" } }), {
    false,
    "crease: `caret.floats` is to be true or false, not a string",
    false,
  })
  t.check("a directory that is no string", refused({ persist = { dir = 1 } }), {
    false,
    "crease: `persist.dir` is to be a string, not a number",
    false,
  })
  vim.env.CREASE_NOT_SET = nil
  t.check(
    "a directory that names a variable which is not set",
    refused({ persist = { dir = "$CREASE_NOT_SET/folds" } }),
    {
      false,
      'crease: `persist.dir` names a variable that is not set: "$CREASE_NOT_SET/folds"',
      false,
    }
  )
  t.check("a directory that is no full path", refused({ persist = { dir = "folds" } }), {
    false,
    'crease: `persist.dir` is to be a full path, not "folds"',
    false,
  })
  t.check("crossing that is no switch", refused({ caret = { cross = "W" } }), {
    false,
    "crease: `caret.cross` is to be true or false, not a string",
    false,
  })
  t.check("a limit for a search's lines that is no whole number, 0 or more", {
    refused({ search = { limit = -1 } })[2],
    refused({ search = { limit = 1.5 } })[2],
    refused({ search = { limit = "many" } })[2],
  }, {
    "crease: `search.limit` is to be a whole number, 0 or more, not -1",
    "crease: `search.limit` is to be a whole number, 0 or more, not 1.5",
    'crease: `search.limit` is to be a whole number, 0 or more, not "many"',
  })
  t.check("windows to skip that are no function", refused({ persist = { skip_window = true } }), {
    false,
    "crease: `persist.skip_window` is to be a function, not a boolean",
    false,
  })
  local own = function()
    return false
  end
  require("crease").setup({ persist = { skip_window = own } })
  t.check("a function of the user's is taken as it is", config.options.persist.skip_window == own, true)
  t.check("and the default is a function that skips no ordinary window", {
    type(config.defaults.persist.skip_window),
    config.defaults.persist.skip_window(vim.api.nvim_get_current_win()),
  }, { "function", false })
  t.check('`integrations.flash` takes "auto" as well as a switch', {
    pcall(require("crease").setup, { integrations = { flash = "auto" } }),
    pcall(require("crease").setup, { integrations = { flash = false } }),
    refused({ integrations = { flash = "yes" } })[2],
  }, { true, true, 'crease: `integrations.flash` is to be "auto", true or false, not "yes"' })
  -- the languages: each by its filetype, with the parts a language has
  local function why(languages)
    return refused({ languages = languages })[2]
  end
  t.check("languages that are no table of languages", {
    why("lua"),
    why({ "lua" }),
    why({ fish = true }),
  }, {
    "crease: `languages` is to be a table, not a string",
    "crease: `languages` is to name each language by its filetype, not by a number",
    "crease: `languages.fish` is to be a table, not true",
  })
  t.check("a part a language has none of", {
    why({ fish = { keyword = {} } }),
    why({ go = { line = function() end } }),
    why({ fish = { keywords = { ends = {} } } }),
    why({ c = { treesitter = { node = "(x) @e" } } }),
  }, {
    "crease: `languages.fish.keyword` is not an option",
    "crease: `languages.go.line` is not an option",
    "crease: `languages.fish.keywords.ends` is not an option",
    "crease: `languages.c.treesitter.node` is not an option",
  })
  t.check("keywords that are no lists of words", {
    why({ fish = { keywords = "end" } }),
    why({ fish = { keywords = { open = "if" } } }),
    why({ fish = { keywords = { open = { "if", "end-if" } } } }),
    why({ fish = { keywords = { close = { 1 } } } }),
    why({ fish = { keywords = { close = { "1end" } } } }),
    why({ fish = { keywords = { close = { "end_if", "end2" } } } }),
  }, {
    'crease: `languages.fish.keywords` is to be a table or false, not "end"',
    'crease: `languages.fish.keywords.open` is to be a list of words, not "if"',
    'crease: `languages.fish.keywords.open[2]` is to be a name, not "end-if"',
    "crease: `languages.fish.keywords.close[1]` is to be a name, not a number",
    'crease: `languages.fish.keywords.close[1]` is to be a name, not "1end"',
    "nil",
  })
  t.check("what treesitter is to add that is no query", {
    why({ c = { treesitter = true } }),
    why({ c = { treesitter = { nodes = 1 } } }),
    why({ c = { treesitter = { runs = "(x) @e" } } }),
    why({ c = { treesitter = { runs = { query = "(x) @e" } } } }),
    why({ c = { treesitter = { runs = { query = "(x) @e", kind = "imports", more = 1 } } } }),
    why({ c = { treesitter = { spans = { "(x) @from" } } } }),
    why({ c = { treesitter = { sections = 1 } } }),
    why({ c = { treesitter = { alone = "yes" } } }),
  }, {
    "crease: `languages.c.treesitter` is to be a table or false, not true",
    "crease: `languages.c.treesitter.nodes` is to be a string, not a number",
    'crease: `languages.c.treesitter.runs` is to be a table, not "(x) @e"',
    "crease: `languages.c.treesitter.runs.kind` is to be a string, not nothing",
    "crease: `languages.c.treesitter.runs.more` is not an option",
    "crease: `languages.c.treesitter.spans` is to be a string, not a table",
    "crease: `languages.c.treesitter.sections` is to be a string, not a number",
    'crease: `languages.c.treesitter.alone` is to be true or false, not "yes"',
  })
  t.check("comment leaders and quote marks that are none", {
    why({ fish = { comment = "#" } }),
    why({ fish = { comment = { "" } } }),
    why({ fish = { comment = { "REM" } } }),
    why({ fish = { strings = { '"', "ab" } } }),
    why({ fish = { strings = { 1 } } }),
    why({ fish = { strings = { "''" } } }),
  }, {
    'crease: `languages.fish.comment` is to be a list, not "#"',
    'crease: `languages.fish.comment[1]` is to be what begins a comment (no letter first), not ""',
    'crease: `languages.fish.comment[1]` is to be what begins a comment (no letter first), not "REM"',
    'crease: `languages.fish.strings[2]` is to be one quote mark, not "ab"',
    "crease: `languages.fish.strings[1]` is to be one quote mark, not a number",
    "crease: `languages.fish.strings[1]` is to be one quote mark, not \"''\"",
  })
  t.check("comment leaders and quote marks as setup() takes them, and none of either", {
    (pcall(require("crease").setup, { languages = { fish = { comment = { "#" }, strings = { '"', "'" } } } })),
    (pcall(require("crease").setup, { languages = { text = { comment = {}, strings = {} } } })),
  }, { true, true })
  local whole = {
    nodes = "(x) @e",
    runs = { query = "(y) @e", kind = "imports" },
    spans = "(z (w) @to) @from",
    sections = "(v) @e",
    alone = true,
  }
  t.check("a language as setup() takes it, one with its parts switched off, one with every part", {
    (pcall(require("crease").setup, { languages = { fish = { keywords = { open = { "if" }, close = { "end" } } } } })),
    (pcall(require("crease").setup, { languages = { c = { treesitter = false }, lua = { keywords = false } } })),
    (pcall(require("crease").setup, { languages = { c = { treesitter = whole, keywords = {} } } })),
  }, { true, true, true })
  t.check("with no languages given there are none of the user's", config.defaults.languages, {})
  require("crease").setup({ options = true })
  t.check("`options = true` is every one of them", config.options.options, {
    foldexpr = true,
    foldlevel = true,
    foldtext = true,
  })
  require("crease").setup({ options = false })
  t.check("`options = false` none", config.options.options, {
    foldexpr = false,
    foldlevel = false,
    foldtext = false,
  })
  require("crease").setup()

  -- :checkhealth knows whether setup() was called
  local child = lib.child()
  local function health()
    return child.lua([[
      vim.cmd("silent checkhealth crease")
      -- (a later Neovim writes the report after the command has returned)
      vim.wait(2000, function()
        return vim.api.nvim_buf_line_count(0) > 1
      end, 5)
      local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
      vim.cmd("bwipeout!")
      return { text:find("setup() has not been called", 1, true) ~= nil, text:find("setup() has been called", 1, true) ~= nil }
    ]])
  end
  t.check("before setup(), :checkhealth says it has not been called", health(), { true, false })
  child.lua("require('crease').setup()")
  t.check("and after, that it has", health(), { false, true })
  child.stop()
end)
