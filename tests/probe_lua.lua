-- lua-language-server in the bench: it attaches to the fixture project
-- and folds the fixture the way it did when the suites that lean on it
-- were written. One that folds differently fails here, by name, rather
-- than in every suite built on its answers.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
vim.lsp.enable("lua_ls")
lib.suite({ server = "lua_ls", dir = "lua", file = "main.lua", timeout = 90000 }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the project is the server's root", t.client.root_dir, vim.fn.getcwd())
  t.check("the server says it folds", t.client:supports_method("textDocument/foldingRange"), true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  -- Functions and tables stop before their closing line. Each branch
  -- stops before the next `elseif`, `else` or `end`. The parameters
  -- of M.handler (41..44) have no separate range.
  t.check(
    "lua-language-server returns the expected folding ranges for main.lua",
    lib.answer(ranges),
    "7..9 comment, 11..16 region, 13..15 region, 19..26 region, 20..21 region, 22..23 region, 24..25 region, "
      .. "29..38 region, 30..31 region, 33..34 region, 36..37 region, 41..52 region, 49..51 region"
  )
end)
