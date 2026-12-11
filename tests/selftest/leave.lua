local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("one", 1, 1)
  vim.api.nvim_create_autocmd("VimLeavePre", {
    callback = function()
      error("raised while leaving")
    end,
  })
end)
