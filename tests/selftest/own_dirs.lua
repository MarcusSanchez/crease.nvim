local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local function mine(path)
    return path:find("/own_dirs/xdg/", 1, true) ~= nil
  end
  t.check("config, state, data and cache are the suite's own", {
    mine(vim.fn.stdpath("config")),
    mine(vim.fn.stdpath("state")),
    mine(vim.fn.stdpath("data")),
    mine(vim.fn.stdpath("cache")),
  }, { true, true, true, true })
  t.check(
    "so are the system-wide directories",
    { mine(vim.env.XDG_CONFIG_DIRS), mine(vim.env.XDG_DATA_DIRS) },
    { true, true }
  )
  t.check("it starts in a directory of its own", vim.fn.getcwd():match("[^/]+$"), "own_dirs")
  t.check("it runs in a Neovim that has started", { vim.v.vim_did_enter, vim.fn.has("vim_starting") }, { 1, 0 })
end)
