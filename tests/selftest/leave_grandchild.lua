-- starts a process that starts one of its own, and finishes: the first
-- is the suite's to stop, the second nobody's
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  vim.system({ "sh", "-c", 'sleep 300 & echo $! > "$CREASE_SELFTEST_PID"; wait' }, { detach = true })
  t.check(
    "its process is there",
    vim.wait(2000, function()
      return vim.fn.filereadable(vim.env.CREASE_SELFTEST_PID) == 1
    end, 20),
    true
  )
end)
