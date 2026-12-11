local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  t.check("one", 1, 1)
  -- a timer, not vim.schedule(): Neovim runs what is scheduled while it
  -- quits, but a timer still pending then never fires
  vim.defer_fn(function()
    t.check("due just after the last step", 1, 2)
  end, 5)
end)
