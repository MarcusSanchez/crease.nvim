-- Closed folds survive leaving Neovim, anchored to the text they hide. Each
-- session here is a Neovim of its own, started on the file the way someone
-- starts theirs; they share this suite's state directory.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

lib.run(function(t)
  local check = t.check

  --- A Neovim with the plugin set up, started on `file`.
  local function session(file)
    return lib.child({ init = 'require("crease").setup()', args = { file } })
  end
  --- Wait until the Lua `code` says true in the child, or five seconds.
  local function settled(child, code)
    vim.wait(5000, function()
      return child.lua(code)
    end, 20)
  end
  -- (in a child) the first indented line of the block named
  local block = [[
    local function block(name)
      return vim.fn.search("^block " .. name .. "$", "nw") + 1
    end
  ]]

  -- Three indented blocks. The first session closes blocks one and three
  -- and leaves. Then lines are put before them (everything moves down) and
  -- a line inside block three is changed. The second session is to find
  -- block one closed at its new place, block three open (its text
  -- changed), block two untouched.
  local lines = {}
  for _, name in ipairs({ "one", "two", "three" }) do
    lines[#lines + 1] = "block " .. name
    for i = 1, 9 do
      lines[#lines + 1] = "\t" .. name .. " line " .. i
    end
  end
  vim.fn.writefile(lines, "folds.txt")

  local first = session("folds.txt")
  local closed = first.lua(block .. [[
    vim.cmd(("normal! %dGzc"):format(block("one")))
    vim.cmd(("normal! %dGzc"):format(block("three")))
    return { vim.fn.foldclosed(block("one")) ~= -1, vim.fn.foldclosed(block("three")) ~= -1 }
  ]])
  check("first session: block one closed", closed[1], true)
  check("first session: block three closed", closed[2], true)
  first.stop()

  local moved = { "new header", "another", "third" }
  for _, line in ipairs(lines) do
    moved[#moved + 1] = line == "\tthree line 5" and "\tthree line 5 EDITED" or line
  end
  assert(#moved == #lines + 3 and not vim.deep_equal(vim.list_slice(moved, 4), lines), "the file was not changed")
  vim.fn.writefile(moved, "folds.txt")

  local second = session("folds.txt")
  settled(second, block .. [[return vim.fn.foldclosed(block("one")) ~= -1]])
  local now = second.lua(block .. [[
    local one = block("one")
    return {
      vim.fn.foldclosed(one) - one,
      vim.fn.foldclosedend(one) - one,
      vim.fn.foldclosed(block("two")),
      vim.fn.foldclosed(block("three")),
      vim.fn.foldclosed(1),
    }
  ]])
  check("second session: block one closed at its shifted position", now[1], 0)
  check("second session: block one fold spans its 9 lines", now[2], 8)
  check("second session: block two still open", now[3], -1)
  check("second session: block three open (edited, not re-folded)", now[4], -1)
  check("second session: prepended lines unfolded", now[5], -1)
  second.stop()
end)
