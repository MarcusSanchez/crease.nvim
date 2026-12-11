-- a child Neovim that catches another error than the one expected, under
-- the same name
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
  t.check("stopped", child.stop({ ["the staged failure"] = "another" }), 0)
end)
