-- a child Neovim started from a session: the session reads its file,
-- Neovim announces that (0.11 keeps it among the messages), and it is no
-- word of the child's own: the suite passes. (A Neovim that keeps no
-- such announcement is made to: one of that very shape is said as the
-- child starts.)
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  vim.fn.writefile({ "one", "two" }, dir .. "/named.txt")
  local first = lib.child({ cwd = dir, args = { "named.txt" } })
  first.lua("vim.cmd('mksession! s.vim')")
  first.stop()
  local child = lib.child({
    cwd = dir,
    init = [[vim.api.nvim_echo({ { '"named.txt" 2L, 8B' } }, true, {})]],
    args = { "-S", "s.vim" },
  })
  t.check("named", child.lua("return vim.fn.expand('%:t')"), "named.txt")
end)
