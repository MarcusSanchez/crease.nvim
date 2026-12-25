-- clangd in the bench, on C++: it attaches to the fixture project and
-- folds the fixture the way it did when the suites that lean on it were
-- written. A clangd that folds differently fails here, by name, rather
-- than in every suite built on its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
vim.lsp.enable("clangd")
lib.suite({ server = "clangd", dir = "cpp", file = "main.cpp", timeout = 90000 }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the project is the server's root", t.client.root_dir, vim.fn.getcwd())
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- (which clangd: Apple's and LLVM's of one number are not one server)
  local said = t.client.server_info and t.client.server_info.version or ""
  local version = said:match("^(.-clangd version %d+)") or "a clangd that names no version"
  -- every range stops a line short of its closer; a run of `///` lines is
  -- a comment; the lambda at rows 26..27 comes twice; the `#include` lines
  -- at rows 0..2 have no range. Apple's 21 and LLVM's 23 answer alike
  local rows = "4..41 region, 6..7 comment, 9..34 region, 13..15 region, 16..21 region, 17..18 region, 19..20 region, "
    .. "24..29 region, 26..27 region, 26..27 region, 37..39 region, 44..63 region, 47..49 region, 51..53 region, "
    .. "55..56 region, 57..58 region, 60..61 region"
  local known = { ["Apple clangd version 21"] = rows, ["clangd version 23"] = rows }
  t.check(
    "clangd folds main.cpp as " .. version .. " did",
    lib.answer(ranges),
    known[version] or ("(no answer on record for " .. version .. ")")
  )
end)
