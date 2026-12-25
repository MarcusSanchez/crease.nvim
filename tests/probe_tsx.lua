-- vtsls in the bench: it attaches to the fixture project and folds the
-- fixture the way it did when the suites that lean on it were written. A
-- vtsls that folds differently fails here, by name, rather than in every
-- suite built on its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
vim.lsp.enable("vtsls")
lib.suite({ server = "vtsls", dir = "tsx", file = "page.tsx", timeout = 90000 }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the project is the server's root", t.client.root_dir, vim.fn.getcwd())
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- The <main> range ends just before </main>. Many tags get a range
  -- of a single line. <Hero> has one range for its attributes (28..29).
  -- Inside <script>, vtsls returns 32..32 and 33..33, but no range
  -- spans the entire tag (31..34).
  t.check(
    "vtsls returns the expected folding ranges for page.tsx",
    lib.answer(ranges),
    "2..4, 7..12, 8..8, 10..11, 15..15, 15..59, 16..58, 17..17, 17..57, 18..25, 19..21, 19..23, 25..25, 28..29, "
      .. "32..32, 33..33, 36..40, 37..38, 42..47, 43..46, 43..46, 44..44, 44..45, 49..52, 50..51, 51..51, 54..56, "
      .. "55..55, 56..56, 62..62, 62..62, 62..65, 63..63, 63..64, 64..64"
  )
end)
