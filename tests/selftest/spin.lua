-- never yields. Its check has DONE in its name: the runner asks for a line
-- that is that word and no more
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("a name that says DONE", 1, 1)
  while true do
  end
end)
