-- a child Neovim whose plugin catches an error as Neovim leaves: it would
-- say so later, and there is no later; it shows only in what it keeps
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local child = lib.child()
  child.lua([[vim.api.nvim_create_autocmd("VimLeavePre", {
    callback = function()
      require("crease.guard").try("the staged failure", function()
        error("staged")
      end)
    end,
  })]])
  t.check("one", 1, 1)
end)
