-- nixd in the bench: it attaches to the fixture and folds it the way it
-- did when the suite that leans on it was written. One that folds
-- differently fails here, by name, rather than in that suite.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
vim.lsp.enable("nixd")
lib.suite({ server = "nixd", dir = "nix", file = "pkgs.nix", timeout = 90000 }, function(t)
  t.check("the plugin is loaded", vim.g.loaded_crease, true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- every range ends on its closer's line, not a line short of it. The
  -- lambda at rows 7..28 and the `let` under it at 8..28 end together;
  -- the bindings at 9..23 begin on the row their first one does, 9..11
  t.check(
    "nixd folds pkgs.nix as nixd 2.9 did",
    lib.answer(ranges),
    "0..29 region, 3..5 region, 7..28 region, 8..28 region, 9..11 region, 9..23 region, 12..15 region, "
      .. "16..19 region, 20..23 region, 21..23 region, 25..28 region"
  )
end)
