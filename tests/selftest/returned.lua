-- past its deadline in a call that lets no event in, and back from its
-- body by the time the deadline is seen
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("one", 1, 1)
  vim.fn.system({ "sleep", "2" })
end, 1000)
