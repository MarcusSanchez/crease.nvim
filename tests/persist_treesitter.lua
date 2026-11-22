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
  local save = [[require("crease.persist").save(0, vim.api.nvim_get_current_win())]]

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
  -- them again has to outlast those
  t.wait(3000)
  check("second session: still closed after treesitter settles", second.lua("return vim.fn.foldclosed(11)"), 11)
  check("second session: twice still open", second.lua("return vim.fn.foldclosed(1)"), -1)
  -- the user opening a fold that was closed again must stick: nothing
  -- closes it a second time
  second.lua([[vim.cmd("normal! 11Gzo")]])
  local refolded = false
  for _ = 1, 25 do
    t.wait(100)
    refolded = refolded or second.lua("return vim.fn.foldclosed(11)") ~= -1
  end
  check("second session: zo on a fold closed again is not undone", refolded, false)
  -- nor is it closed by a save after an edit (the watch ends at the first
  -- edit)
  second.lua([[vim.cmd("normal! Ax")]] .. "\n" .. save)
  check("second session: a save after an edit does not close it", second.lua("return vim.fn.foldclosed(11)"), -1)
  second.lua([[vim.cmd("normal! Ax") vim.cmd("normal! 11Gzc")]])
  -- a picker-style preview (the real buffer in a floating window, no
  -- folds closed) coming and going must not lose what is kept
  second.lua(save)
  assert(vim.fn.filereadable(state) == 1, "main's fold was not kept")
  local left = second.lua([[
    local src = vim.api.nvim_get_current_win()
    local left = 0
    local id = vim.api.nvim_create_autocmd("BufWinLeave", {
      callback = function()
        left = left + 1
      end,
    })
    local float = vim.api.nvim_open_win(0, true, { relative = "editor", row = 1, col = 1, width = 40, height = 10 })
    vim.api.nvim_exec_autocmds("BufWinEnter", { buffer = 0 })
    vim.cmd("normal! zR")
    vim.api.nvim_win_close(float, true)
    vim.api.nvim_del_autocmd(id)
    vim.g.src = src
    return left
  ]])
  t.wait(200)
  check("a preview in a floating window leaving keeps what is kept", vim.fn.filereadable(state), 1)
  -- (Neovim says nothing of a window closing while another shows its
  -- buffer: the float leaves without BufWinLeave)
  check("and it leaves without a word from Neovim", left, 0)
  -- a fresh split closed before its folds could be closed again must not
  -- lose it either
  second.lua([[vim.cmd("split")]] .. "\n" .. save .. "\n" .. [[
    vim.api.nvim_win_close(0, true)
    vim.api.nvim_set_current_win(vim.g.src)
  ]])
  check("a split left before it was ready keeps what is kept", vim.fn.filereadable(state), 1)
  check("the first window's fold is still closed", second.lua("return vim.fn.foldclosed(11)"), 11)
  second.stop()
end, 60000)
