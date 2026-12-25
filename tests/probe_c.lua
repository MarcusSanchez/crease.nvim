-- clangd in the bench, on C: it attaches to the fixture project and folds
-- the fixture the way it did when the suites that lean on it were
-- written. A clangd that folds differently fails here, by name, rather
-- than in every suite built on its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
vim.lsp.enable("clangd")
lib.suite({ server = "clangd", dir = "c", file = "main.c", timeout = 90000 }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the project is the server's root", t.client.root_dir, vim.fn.getcwd())
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- (which clangd: Apple's and LLVM's of one number are not one server)
  local said = t.client.server_info and t.client.server_info.version or ""
  local version = said:match("^(.-clangd version %d+)") or "a clangd that names no version"
  -- every range stops a line short of its closer, the block comment's
  -- among them; the wrapped parameters at rows 24..26 are a range of their
  -- own; the `#include` lines at rows 0..2 have none. LLVM's 23 folds the
  -- `#ifdef` at rows 65..67 itself, a line short of its `#endif`; Apple's
  -- 21 has nothing for it
  local rows = "4..6 comment, 8..10 region, 13..15 region, 18..21 region, 24..26 region, 27..68 region, 29..30 region, "
    .. "33..34 region, 35..37 region, 38..40 region, 42..49 region, 46..48 region, 51..52 region, 54..55 region, "
    .. "57..58 region, 60..63 region, "
  local known = {
    ["Apple clangd version 21"] = rows .. "71..74 region",
    ["clangd version 23"] = rows .. "65..66 region, 71..74 region",
  }
  t.check(
    "clangd folds main.c as " .. version .. " did",
    lib.answer(ranges),
    known[version] or ("(no answer on record for " .. version .. ")")
  )
end)
