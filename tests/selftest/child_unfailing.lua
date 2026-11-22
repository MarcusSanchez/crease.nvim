-- a child Neovim that is expected to have caught an error, and has not
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  local child = lib.child()
  child.lua([[require("crease.guard")]])
  t.check("stopped", child.stop({ "the staged failure" }), 0)
end)
