-- Sessions. One saved with `folds` in 'sessionoptions' (Neovim's default)
-- records a closed fold as a line number and a `zc`, and sets 'foldlevel'
-- in its window, which opens every fold. Loaded, it closes whatever fold
-- is on that line in the folds the file has at that moment. With the
-- folds kept by their text, what a session closed is opened and the folds
-- kept are closed; :checkhealth says which it is.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check

  --- The file, of one indented block for each name.
  local function blocks(names)
    local lines = {}
    for _, name in ipairs(names) do
      lines[#lines + 1] = "block " .. name
      for i = 1, 9 do
        lines[#lines + 1] = "\t" .. name .. " line " .. i
      end
    end
    vim.fn.writefile(lines, "f.txt")
  end
  --- A Neovim with the plugin set up (`opts`: Lua for its options).
  local function session(args, opts)
    return lib.child({ init = ('require("crease").setup(%s)'):format(opts or ""), args = args })
  end
  --- What is closed in the child's window: "12..20 two", by the block.
  local function closed(child)
    return child.lua([[
      local spans, l = {}, 1
      while l <= vim.fn.line("$") do
        local s = vim.fn.foldclosed(l)
        if s ~= -1 then
          spans[#spans + 1] = s .. ".." .. vim.fn.foldclosedend(l) .. vim.fn.getline(s):match("^\t(%S*)")
          l = vim.fn.foldclosedend(l) + 1
        else
          l = l + 1
        end
      end
      return table.concat(spans, " ")
    ]])
  end
  --- The same, once it is `want` or five seconds have passed, and has
  --- stayed so for a moment.
  local function settled(child, want)
    vim.wait(5000, function()
      return closed(child) == want
    end, 20)
    t.wait(300)
    return closed(child)
  end
  --- A session of block two closed, saved as `name`, by a Neovim set up
  --- with `opts`.
  local function saved(name, opts)
    blocks({ "one", "two", "three" })
    local child = session({ "f.txt" }, opts)
    local folds = child.lua(([[
      vim.cmd("normal! 12Gzc")
      vim.cmd("mksession! %s")
      return vim.o.sessionoptions:find("folds", 1, true) ~= nil
    ]]):format(name))
    assert(folds and closed(child) == "12..20two", "no session of block two closed")
    child.stop()
  end
  local off = "{ persist = { enabled = false } }"

  saved("kept.vim")
  local script = table.concat(vim.fn.readfile("kept.vim"), "\n")
  check("a session names a closed fold by its line, and sets the fold level", {
    -- (written in two pieces: the runner takes a command so spelled in a
    -- suite for one that silences errors)
    script:find("\n12\nsil" .. "! normal! zc\n", 1, true) ~= nil,
    script:find("\nsetlocal foldlevel=99\n", 1, true) ~= nil,
  }, { true, true })
  local same = session({ "-S", "kept.vim" })
  check("the session loaded, the file as it was: the fold is closed", settled(same, "12..20two"), "12..20two")
  same.stop()

  -- a block more above on disk: line 12 is in block one now
  blocks({ "zero", "one", "two", "three" })
  local moved = session({ "-S", "kept.vim" })
  check(
    "the file changed since: the fold kept is closed where its text is, the one on the session's line is not",
    settled(moved, "22..30two"),
    "22..30two"
  )
  moved.stop()
  -- loaded into a Neovim that is already running
  local later = session({})
  later.lua([[vim.cmd("silent source kept.vim")]])
  check("the session loaded later: the same", settled(later, "22..30two"), "22..30two")
  later.stop()

  -- with nothing kept by the plugin a session's folds are Vim's own: by
  -- their lines
  saved("lines.vim", off)
  blocks({ "zero", "one", "two", "three" })
  local stock = session({ "-S", "lines.vim" }, off)
  check("persistence off: a session closes what is on its line now", settled(stock, "12..20one"), "12..20one")
  stock.stop()

  -- a session of windows in diff mode: the folds there are diff's (the
  -- lines that are the same), and stay as diff made them. (Diff mode comes
  -- back from a session only with `localoptions` in 'sessionoptions'.)
  blocks({ "one", "two", "three" })
  local other = vim.fn.readfile("f.txt")
  other[1] = "block ONE"
  vim.fn.writefile(other, "g.txt")
  local differ = session({ "f.txt" })
  differ.lua([[
    vim.o.sessionoptions = vim.o.sessionoptions .. ",localoptions"
    vim.cmd("diffsplit g.txt")
    vim.cmd("mksession! diff.vim")
  ]])
  differ.stop()
  local differs = session({ "-S", "diff.vim" })
  t.wait(600)
  check(
    "a session of two windows in diff mode: the same lines are folded away in both",
    differs.lua([[
    local out = {}
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      out[#out + 1] = vim.api.nvim_win_call(win, function()
        return vim.wo.diff and vim.fn.foldclosed(vim.fn.line("$")) ~= -1
      end)
    end
    return out
  ]]),
    { true, true }
  )
  differs.stop()

  -- :checkhealth says what a session will do
  local function health(opts, sessionoptions)
    require("crease").setup(opts)
    vim.o.sessionoptions = sessionoptions
    vim.cmd("silent checkhealth crease")
    -- (a later Neovim writes the report after the command has returned)
    vim.wait(2000, function()
      return vim.api.nvim_buf_line_count(0) > 1
    end, 5)
    local report = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    vim.cmd("bwipeout!")
    return report
  end
  local with, without = "buffers,curdir,folds", "buffers,curdir"
  local report = health(nil, with)
  check("`folds` in 'sessionoptions', the folds kept: said, with what happens to a session's folds", {
    report:find("'sessionoptions' has `folds`", 1, true) ~= nil,
    report:find("are opened, and the folds kept are closed", 1, true) ~= nil,
    report:find("WARNING", 1, true),
  }, { true, true, nil })
  report = health({ persist = { enabled = false } }, with)
  check("`folds` in 'sessionoptions', nothing kept: a warning, and what to do", {
    report:find("WARNING", 1, true) ~= nil,
    report:find("by their line numbers", 1, true) ~= nil,
    report:find("set sessionoptions-=folds", 1, true) ~= nil,
  }, { true, true, true })
  report = health(nil, without)
  check("no `folds` in 'sessionoptions': said, and no warning", {
    report:find("'sessionoptions' has no `folds`", 1, true) ~= nil,
    report:find("WARNING", 1, true),
  }, { true, nil })
end)
