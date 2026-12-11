-- the plugin catches an error as the suite's own Neovim leaves: said to
-- nobody, and seen only in what it keeps
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  vim.api.nvim_create_autocmd("ExitPre", {
    callback = function()
      require("crease.guard").try("the staged failure", function()
        error("staged")
      end)
    end,
  })
  t.check("one", 1, 1)
end)
