-- says which process it is, then waits to be interrupted
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  t.check("one", 1, 1)
  vim.fn.writefile({ tostring(vim.fn.getpid()) }, vim.env.CREASE_SELFTEST_PID)
  t.wait(60000)
end)
