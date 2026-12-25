-- buf in the bench: it attaches to the fixture and folds it the way
-- it did when the suites that lean on it were written. One that folds
-- differently fails here, by name, rather than in every suite built on
-- its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
vim.lsp.enable("buf_ls")
lib.suite({ server = "buf_ls", dir = "proto", file = "acme/v1/shapes.proto", timeout = 90000 }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the project is the server's root", t.client.root_dir, vim.fn.getcwd())
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- Consecutive imports share a range, as do consecutive comments.
  -- Blocks stop before the closing brace. DeleteAccount has no body
  -- and still gets a single-line range (28..28).
  t.check(
    "buf returns the expected folding ranges for shapes.proto",
    lib.answer(ranges),
    "4..5 imports, 7..8 comment, 9..17 region, 12..14 region, 19..22 region, 24..29 region, 25..27 region, 28..28 region, 31..33 region"
  )
end)
