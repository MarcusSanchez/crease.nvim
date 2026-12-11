-- starts a process that starts one of its own, says which, and never
-- yields: what a language server's helper is to the suite's Neovim
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("one", 1, 1)
  vim.system({ "sh", "-c", 'sleep 300 & echo $! > "$CREASE_SELFTEST_PID"; wait' })
  vim.wait(2000, function()
    return vim.fn.filereadable(vim.env.CREASE_SELFTEST_PID) == 1
  end, 20)
  while true do
  end
end)
