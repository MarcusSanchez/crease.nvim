-- yaml-language-server in the bench: it attaches to the fixture and folds
-- it the way it did when the suites that lean on it were written. One
-- that folds differently fails here, by name, rather than in every suite
-- built on its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
vim.lsp.enable("yamlls")
lib.suite({ server = "yamlls", dir = "yaml", file = "config.yaml", timeout = 90000 }, function(t)
  t.check("the plugin is loaded", vim.g.loaded_crease, true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- every block, through its last child's last line: nothing closes one
  t.check(
    "yaml-language-server folds config.yaml as 1.24 did",
    lib.answer(ranges),
    "3..12, 5..7, 8..12, 10..12, 13..17, 14..15, 16..17"
  )
end)
