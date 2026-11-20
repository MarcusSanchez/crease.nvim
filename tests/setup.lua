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
end)
