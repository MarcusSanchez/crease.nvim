-- rust-analyzer in the bench: it attaches to the fixture project and folds
-- the fixture the way it did when the suites that lean on it were written.
-- A rust-analyzer that folds differently fails here, by name, rather than
-- in every suite built on its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.suite({ server = "rust_analyzer", dir = "rust", file = "src/lib.rs" }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the project is the server's root", t.client.root_dir, vim.fn.getcwd())
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- braces are included (5..7 is the struct through its `}`); parameters,
  -- body and whole function are three ranges (16..20, 21..40, 16..40); the
  -- if / else if / else has a range for the whole (26..32) besides its
  -- branches; a block and the expression around it repeat (11..13, 34..36)
  t.check(
    "rust-analyzer returns the expected folding ranges for lib.rs",
    lib.answer(ranges),
    "0..1 imports, 3..4 comment, 5..7, 9..41, 10..14, 11..13, 11..13, 16..20, 16..40, 21..40, 22..24, 22..25, "
      .. "26..27, 26..32, 28..29, 30..31, 34..36, 34..36"
  )
end)
