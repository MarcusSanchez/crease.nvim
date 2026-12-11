-- the same, by the modifier a command is given from Lua
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  vim.cmd.normal({ "zo", bang = true, mods = { emsg_silent = true } })
  t.check("the command has run", vim.v.errmsg ~= "", true)
end)
