-- starts a process of its own, says which, and never yields
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("one", 1, 1)
  local child = vim.system({ "sleep", "300" })
  vim.fn.writefile({ tostring(child.pid) }, vim.env.CREASE_SELFTEST_PID)
  while true do
  end
end)
