local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  local function mine(what)
    return vim.fn.stdpath(what):find("/own_dirs/xdg/", 1, true) ~= nil
  end
  t.check(
    "config, state, data and cache are the suite's own",
    { mine("config"), mine("state"), mine("data"), mine("cache") },
    { true, true, true, true }
  )
  t.check("it runs in a Neovim that has started", { vim.v.vim_did_enter, vim.fn.has("vim_starting") }, { 1, 0 })
end)
