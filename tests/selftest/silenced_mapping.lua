-- the same by another road: a mapping that raises, typed by a silenced
-- command. Neovim gives such an error a number, as it gives Vim's own
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  vim.keymap.set("n", "Q", function()
    error("raised by a mapping")
  end)
  vim.cmd("silent! normal Q")
  t.check("the command has run", vim.v.errmsg ~= "", true)
end)
