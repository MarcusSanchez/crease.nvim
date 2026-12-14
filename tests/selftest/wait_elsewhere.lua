-- as wait, its Neovim and its process working in another directory than
-- the run's
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("one", 1, 1)
  vim.cmd.cd(vim.fn.fnameescape(vim.fs.dirname(vim.env.CREASE_SELFTEST_PID)))
  local child = vim.system({ "sleep", "300" })
  vim.fn.writefile({ tostring(vim.fn.getpid()), tostring(child.pid) }, vim.env.CREASE_SELFTEST_PID)
  t.wait(60000)
end)
