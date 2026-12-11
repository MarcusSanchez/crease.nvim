-- the same child, which says something of its own as it starts: that
-- counts, the file's announcement beside it or not
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  vim.fn.writefile({ "one", "two" }, dir .. "/named.txt")
  local first = lib.child({ cwd = dir, args = { "named.txt" } })
  first.lua("vim.cmd('mksession! s.vim')")
  first.stop()
  local child = lib.child({
    cwd = dir,
    init = "vim.api.nvim_echo({ { 'said as it started' } }, true, {})",
    args = { "-S", "s.vim" },
  })
  t.check("named", child.lua("return vim.fn.expand('%:t')"), "named.txt")
end)
