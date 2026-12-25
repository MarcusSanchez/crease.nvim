-- zls in the bench: it attaches to the fixture project and folds the
-- fixture the way it did when the suites that lean on it were written. A
-- zls that folds differently fails here, by name, rather than in every
-- suite built on its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
vim.lsp.enable("zls")
lib.suite({ server = "zls", dir = "zig", file = "src/main.zig", timeout = 90000 }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the project is the server's root", t.client.root_dir, vim.fn.getcwd())
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- every range stops a line short of its closer; each branch of an
  -- if / else is its own, with no range for the two together
  t.check(
    "zls returns the expected folding ranges for main.zig",
    lib.answer(ranges),
    "3..13, 8..12, 16..64, 20..35, 21..27, 22..23, 24..26, 28..34, 29..30, 31..33, 38..40, 41..63, 43..49, 46..48, "
      .. "51..53, 55..58, 60..61, 67..68 comment, 69..72, 77..97, 78..80, 84..85, 87..88, 90..91, 94..96, 100..101"
  )
end)
