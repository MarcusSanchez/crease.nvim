-- the same, by the short name of the command
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  vim.cmd("sil! normal! zo")
  t.check("the command has run", vim.v.errmsg ~= "", true)
end)
