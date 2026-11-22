-- Closed folds survive leaving Neovim where treesitter folds the file. Its
-- fold levels come some time after the file is shown, and its first passes
-- can rebuild the window's folds, opening what was closed in between.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

lib.run(function(t)
  local check = t.check
  if not vim.treesitter.language.add("c") then
    lib.skip("no treesitter parser for c")
  end
  vim.fn.writefile({
    "int twice(int x)", -- 1
    "{", -- 2
    "  return x * 2;", -- 3
    "}", -- 4
    "", -- 5
    "struct point {", -- 6
    "  int x;", -- 7
    "  int y;", -- 8
    "};", -- 9
    "", -- 10
    "int main(void)", -- 11
    "{", -- 12
    "  int n = twice(2);", -- 13
    "  if (n > 3) {", -- 14
    "    n = 0;", -- 15
    "  }", -- 16
    "  return n;", -- 17
    "}", -- 18
  }, "folds.c")
  local state = vim.fn.stdpath("state") .. "/crease/" .. (vim.uv.cwd() .. "/folds.c"):gsub("[/\\:]", "%%") .. ".json"

  --- A Neovim with the plugin set up, started on the file.
  local function session()
    return lib.child({ init = 'require("crease").setup()', args = { "folds.c" } })
  end
  --- Wait until the Lua `code` says true in the child, or five seconds.
  local function settled(child, code)
    vim.wait(5000, function()
      return child.lua(code)
    end, 20)
  end
  -- (in a child) the line `main` starts on
  local main = [[
    local main = vim.fn.search("^int main", "nw")
  ]]

  -- The first session closes `main` and leaves; the second is to find it
  -- closed again.
  local first = session()
  check("the fold expression is the plugin's", first.lua("return vim.wo.foldexpr"), "v:lua.require'crease'.foldexpr()")
  settled(first, main .. "return vim.fn.foldlevel(main) > 0")
  check(
    "fold structure arrived for main",
    first.lua(main .. "return { vim.fn.foldlevel(main) > 0, main }"),
    { true, 11 }
  )
  check(
    "first session: main closed",
    first.lua(main .. [[
    vim.cmd(("normal! %dGzc"):format(main))
    return vim.fn.foldclosed(main)
  ]]),
    11
  )
  first.stop()

  local second = session()
  settled(second, main .. "return vim.fn.foldclosed(main) == main")
  check("second session: main is closed again", second.lua("return vim.fn.foldclosed(11)"), 11)
  -- treesitter's later fold passes open folds closed too early; closing
  -- them again has to outlast those. (Whether a pass came in these
  -- seconds is not known here. The watch that answers one is checked
  -- where a rebuild can be staged: tests/persist_live.lua.)
  t.wait(3000)
  check("second session: still closed after treesitter settles", second.lua("return vim.fn.foldclosed(11)"), 11)
  check("second session: twice still open", second.lua("return vim.fn.foldclosed(1)"), -1)
  second.stop()

  -- the user opening a fold that was closed again must stick: while the
  -- folds are watched, only a rebuild puts the folds kept back
  local third = session()
  settled(third, main .. "return vim.fn.foldclosed(main) == main")
  assert(third.lua("return vim.fn.foldclosed(11)") == 11, "main was not closed again")
  third.lua([[vim.cmd("normal! 11Gzo")]])
  local refolded = false
  for _ = 1, 25 do
    t.wait(100)
    refolded = refolded or third.lua("return vim.fn.foldclosed(11)") ~= -1
  end
  check("third session: zo on a fold just closed again is not undone", refolded, false)
  -- A window on the file that closes while another shows it leaves
  -- without a word from Neovim: no BufWinLeave. (What a preview in a
  -- floating window does to the folds kept: tests/persist.lua.)
  check(
    "a second window on the file closes without BufWinLeave",
    third.lua([[
    local left = 0
    local id = vim.api.nvim_create_autocmd("BufWinLeave", {
      callback = function()
        left = left + 1
      end,
    })
    local float = vim.api.nvim_open_win(0, true, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
    vim.api.nvim_win_close(float, true)
    vim.cmd("split | close")
    vim.api.nvim_del_autocmd(id)
    return left
  ]]),
    0
  )
  third.stop()
end, 60000)
