-- a child Neovim started from a session: the session reads its file,
-- Neovim announces that (0.11 keeps it among the messages), and it is no
-- word of the child's own: the suite passes
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  vim.fn.writefile({ "one", "two" }, dir .. "/named.txt")
  local first = lib.child({ cwd = dir, args = { "named.txt" } })
  first.lua("vim.cmd('mksession! s.vim')")
  first.stop()
  local child = lib.child({ cwd = dir, args = { "-S", "s.vim" } })
  t.check("named", child.lua("return vim.fn.expand('%:t')"), "named.txt")
end)
