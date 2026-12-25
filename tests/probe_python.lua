-- ruff in the bench: it attaches to the fixture and gives no folds,
-- as when the suite that leans on that was written. A python file is
-- folded by the regions the plugin reads from its syntax tree, with a
-- server beside it that has nothing to add. One that begins to fold
-- fails here, by name.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
require("crease").setup()
vim.lsp.enable("ruff")
lib.suite({ server = "ruff", dir = "python", file = "main.py", timeout = 90000 }, function(t)
  t.check("the plugin is there", (pcall(require, "crease")), true)
  local file = vim.uv.fs_realpath(vim.api.nvim_buf_get_name(0))
  t.check("the file is in the run's copy of the fixtures", vim.startswith(file, t.fixtures .. "/"), true)
  t.check("the server says it does not fold", t.client:supports_method("textDocument/foldingRange"), false)
  t.wait(1500)
  local st = require("crease.ranges.state").states[vim.api.nvim_get_current_buf()]
  local parsed = select(2, pcall(vim.treesitter.language.add, "python")) == true
  t.check(
    "and the plugin holds no answer of a server's for the file: its regions are the syntax tree's, where it has a parser",
    { st == nil or vim.tbl_count(st.answers) == 0, require("crease.ranges").has(0) == parsed },
    { true, true }
  )
end)
