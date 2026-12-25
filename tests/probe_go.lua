-- gopls in the bench: it attaches to the fixture project and folds the
-- fixture the way it did when the suites that lean on it were written. A
-- gopls that folds differently fails here, by name, rather than in every
-- suite built on its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the project is the server's root", t.client.root_dir, vim.fn.getcwd())
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- every range stops a line short of its closer; the if / else if / else
  -- comes as three branches with no range for the whole
  t.check(
    "gopls returns the expected folding ranges for main.go",
    lib.answer(ranges),
    "2..4 imports, 7..8 comment, 9..11, 14..21, 15..16, 17..18, 19..20, 24..31, 25..27, 29..30"
  )
end)
