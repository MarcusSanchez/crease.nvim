local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  t.check("one", 1, 1)
  while true do
  end
end)
