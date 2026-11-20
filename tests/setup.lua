-- setup(): the defaults, and the user's options merged over them.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  local config = require("crease.config")
  t.check("the suite runs in a Neovim that has started", { vim.v.vim_did_enter, vim.fn.has("vim_starting") }, { 1, 0 })
  t.check("the plugin file ran", vim.g.loaded_crease, true)
  t.check("the options start as the defaults", config.options, config.defaults)

  require("crease").setup()
  t.check("setup() with nothing keeps the defaults", config.options, config.defaults)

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
  t.check("a directory that is no string", refused({ persist = { dir = 1 } }), {
    false,
    "crease: `persist.dir` is to be a string, not a number",
    false,
  })
  t.check('`integrations.flash` takes "auto" as well as a switch', {
    pcall(require("crease").setup, { integrations = { flash = "auto" } }),
    pcall(require("crease").setup, { integrations = { flash = false } }),
    refused({ integrations = { flash = "yes" } })[2],
  }, { true, true, 'crease: `integrations.flash` is to be "auto", true or false, not "yes"' })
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
