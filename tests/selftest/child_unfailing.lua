-- a child Neovim that is expected to catch an error as it leaves, and does not
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local child = lib.child()
  child.lua([[require("crease.guard")]])
  t.check("stopped", child.stop({ ["the staged failure"] = "staged" }), 0)
end)
