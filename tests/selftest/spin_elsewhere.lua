-- as spin_child, its process working in another directory than the run's
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("one", 1, 1)
  local child = vim.system({ "sleep", "300" }, { cwd = vim.fs.dirname(vim.env.CREASE_SELFTEST_PID) })
  vim.fn.writefile({ tostring(child.pid) }, vim.env.CREASE_SELFTEST_PID)
  while true do
  end
end)
