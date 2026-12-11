-- sources.lsp = false: a server that would fold the buffer is attached,
-- and is never asked.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup({ sources = { lsp = false } })
local asked = 0
vim.api.nvim_create_autocmd("LspRequest", {
  callback = function(ev)
    if ev.data.request.method == "textDocument/foldingRange" and ev.data.request.type == "pending" then
      asked = asked + 1
    end
  end,
})

lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  t.check("the server could fold", t.client.server_capabilities.foldingRangeProvider ~= nil, true)
  -- an edit, and time for the server to be told of it: the two moments the
  -- plugin would ask
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { "// a line above everything" })
  t.wait(400)
  t.check("it is not asked for its ranges", asked, 0)
  t.check("the buffer has no server folds", ranges.has(0), false)
  t.check("its fold expression is still the plugin's", vim.wo.foldexpr, require("crease.window.options").foldexpr)
  -- with or without a Go parser on this machine, the function is a fold:
  -- treesitter's, or the indentation's
  vim.cmd("normal! zR")
  t.check("and it folds by the other sources", vim.fn.foldlevel(27) > 0, true)
end)
