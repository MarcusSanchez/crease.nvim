-- vscode-json-language-server in the bench: it attaches to the fixture and
-- folds it the way it did when the suites that lean on it were written.
-- One that folds differently fails here, by name, rather than in every
-- suite built on its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
vim.lsp.enable("jsonls")
lib.suite({ server = "jsonls", dir = "json", file = "data.json", timeout = 90000 }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- Each object and array stops before its closing brace or bracket.
  -- The two objects in list have their own ranges inside the array.
  t.check(
    "vscode-json-language-server returns the expected folding ranges for data.json",
    lib.answer(ranges),
    "0..16 object, 2..7 object, 4..6 array, 9..15 array, 10..11 object, 13..14 object"
  )
end)
