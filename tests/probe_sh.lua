-- bash-language-server in the bench: it attaches to the fixture and gives no folds,
-- as when the suite that leans on that was written. A shell script is
-- folded by treesitter, with a server beside it that has nothing to add.
-- One that begins to fold fails here, by name.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
require("crease").setup()
vim.lsp.enable("bashls")
lib.suite({ server = "bashls", dir = "sh", file = "script.sh", timeout = 90000 }, function(t)
  t.check("the plugin is loaded", vim.g.loaded_crease, true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  local provider = t.client.server_capabilities.foldingRangeProvider
  t.check("the server says it does not fold", provider == nil or provider == false, true)
  t.wait(1500)
  t.check("and the plugin holds no ranges for the file", require("crease.ranges").has(0), false)
end)
