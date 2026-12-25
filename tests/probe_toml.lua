-- taplo in the bench: it attaches to the fixture, says it folds, and
-- answers with nothing, as when the suite that leans on that was written.
-- A TOML file is folded by treesitter. A taplo that begins to give ranges
-- fails here, by name.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
require("crease").setup()
vim.lsp.enable("taplo")
lib.suite({ server = "taplo", dir = "toml", file = "config.toml", timeout = 90000 }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  t.check("and gives no ranges when asked", ranges == nil or #ranges == 0, true)
  t.wait(1500)
  t.check("so the plugin holds none for the file", require("crease.ranges").has(0), false)
end)
