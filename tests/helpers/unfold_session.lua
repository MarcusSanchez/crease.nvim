-- The session the suites of a search's unfolding type into, and what
-- they read it with: a Neovim of its own, the folds read as Vim has them.
local M = {}

---@param lib table tests/helpers/lib.lua
---@param here string the directory of the suites
function M.open(lib, here)
  local session = lib.child({
    init = ([[
      Here = %q
      vim.o.shiftwidth, vim.o.hlsearch = 4, true
      vim.keymap.set("n", "<F2>", "<Cmd>nohlsearch<CR>")
      -- folds by indentation: 3..7 holding 5..6, 9..11, 13..14
      Lines = {
        "top",
        "fn one",
        "    a one",
        "    inner",
        "        vim here",
        "        b",
        "    c",
        "fn two",
        "    d",
        "    Vim there",
        "    e",
        "fn three",
        "    f",
        "    g",
        "end vim",
      }
      function Fresh(opts, lines, name)
        vim.cmd("silent only | silent %%bwipeout!")
        vim.cmd("nohlsearch")
        vim.fn.setreg("/", "")
        vim.o.ignorecase, vim.o.smartcase, vim.o.hlsearch = true, false, true
        require("crease").setup(vim.tbl_deep_extend("force", { persist = { enabled = false } }, opts or {}))
        vim.fn.writefile(lines or Lines, name or "unfold.txt")
        vim.cmd.edit(name or "unfold.txt")
        vim.cmd("normal! zM")
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
      end
      -- every closed fold of the window as Vim has it, those inside closed
      -- ones too: nothing that only counts as closed
      function Closed(win)
        local folds = require("crease.window.folds")
        local asked = folds.visiting
        folds.visiting = nil
        local ok, found = pcall(folds.closed, win or 0, true)
        folds.visiting = asked
        local out = {}
        for _, f in ipairs(assert(ok and found, found)) do
          out[#out + 1] = f.start .. ".." .. f.stop
        end
        return table.concat(out, " ")
      end
      -- who has each line two folds share, where a fold key has claimed
      -- it: the fold that starts there (`start`) or ends there (`end`)
      function Holders()
        local st, out = require("crease.ranges.state").states[vim.api.nvim_get_current_buf()], {}
        for row, who in pairs(st and st.owners or {}) do
          out[#out + 1] = row .. "=" .. who
        end
        table.sort(out)
        return table.concat(out, " ")
      end
      -- the folds that are closed or count as closed, as the plugin has
      -- them: what it would keep of the file
      function Counted()
        local out = {}
        for _, f in ipairs(require("crease.window.folds").closed(vim.api.nvim_get_current_win(), true)) do
          out[#out + 1] = f.start .. ".." .. f.stop
        end
        return table.concat(out, " ")
      end
      function Seen()
        -- (as a screen does: every fold line is asked for, and what is
        -- done a moment after one is drawn has its moment)
        for l = 1, vim.fn.line("$") do
          if vim.fn.foldclosed(l) == l then
            vim.fn.foldtextresult(l)
          end
        end
        vim.wait(60, function()
          return false
        end)
        return Closed() .. " | " .. vim.api.nvim_get_mode().mode .. " " .. vim.api.nvim_win_get_cursor(0)[1]
      end
      -- a file a server folds, with lines two folds share: an if, an else
      -- if (a loop in it) and an else in one function, an if and an else
      -- in another
      Chained = {
        "top", --                1
        "fn check {", --         2
        "  if a {", --           3  the chain 3..12, its first branch 3..5
        "    x vim", --          4
        "  } else if name {", -- 5  the last two 6..12, the second 6..10
        "    loop {", --         6  and a fold inside it that begins where it does, 6..8
        "      deep", --         7
        "    }", --              8
        "    y", --              9
        "  } else {", --        10  the third 11..12
        "    z vim", --         11
        "  }", --               12
        "  after", --           13
        "}", --                 14
        "fn two {", --          15
        "  vim", --             16
        "}", --                 17
        "fn three {", --        18
        "  if q {", --          19  the chain 19..23, its first branch 19..21
        "    first", --         20
        "  } else {", --        21  the second 22..23
        "    second", --        22
        "  }", --               23
        "}", --                 24
        "end", --               25
      }
      -- (the rows the server folds, as it sends them: a line short of
      -- the closer)
      Rows = { { 1, 12 }, { 2, 3 }, { 4, 8 }, { 5, 6 }, { 9, 10 }, { 14, 15 }, { 17, 22 }, { 18, 19 }, { 20, 21 } }
      function Moved(by)
        local rows = {}
        for _, r in ipairs(Rows) do
          rows[#rows + 1] = { r[1] + by, r[2] + by }
        end
        return dofile(Here .. "/helpers/server.lua").ranges(rows)
      end
      -- Change the text and wait until the server has been asked about
      -- it and its answer is in. (Keys are typed before this is called,
      -- with how often the server had been asked before them: none is
      -- run while this waits.)
      function Answered(change, before)
        before = before or #Server.asked()
        if change then
          change()
        end
        vim.wait(3000, function()
          return #Server.asked() > before
        end, 5)
        assert(#Server.asked() > before, "the server was not asked about the change")
        vim.wait(120, function()
          return false
        end)
      end
      -- The server gone and another in its place, with the same folds:
      -- its first answer builds the folds anew.
      Servers = 0
      function Restart()
        local buf, ranges = vim.api.nvim_get_current_buf(), Server.ranges
        local id = Server.client_id
        vim.lsp.get_client_by_id(id):stop()
        vim.wait(2000, function()
          return vim.lsp.get_client_by_id(id) == nil
        end, 5)
        vim.wait(100, function()
          return false
        end)
        Servers = Servers + 1
        Server = dofile(Here .. "/helpers/server.lua").new("again" .. Servers)
        Server.ranges = ranges
        Server.attach(buf)
        vim.wait(2000, function()
          return require("crease.ranges").has(0)
        end, 5)
        vim.wait(100, function()
          return false
        end)
      end
      -- (`held`: the server's answer is kept back, until Server.release())
      function Chain(opts, held)
        vim.cmd("silent only | silent %%bwipeout!")
        vim.cmd("nohlsearch")
        vim.fn.setreg("/", "")
        vim.o.ignorecase, vim.o.smartcase, vim.o.hlsearch = true, false, true
        require("crease").setup(vim.tbl_deep_extend("force", { persist = { enabled = false } }, opts or {}))
        local standin = dofile(Here .. "/helpers/server.lua")
        Server = Server or standin.new()
        Server.ranges = Moved(0)
        Server.held = held or false
        vim.fn.writefile(Chained, "chained.txt")
        vim.cmd.edit("chained.txt")
        Server.attach(vim.api.nvim_get_current_buf())
        if not held then
          vim.wait(2000, function()
            return require("crease.ranges").has(0)
          end, 5)
        end
        vim.cmd("normal! zM")
        vim.api.nvim_win_set_cursor(0, { 1, 0 })
      end
      function Released()
        Server.held = false
        Server.release()
        vim.wait(2000, function()
          return require("crease.ranges").has(0)
        end, 5)
        vim.wait(100, function()
          return false
        end)
      end
    ]]):format(here),
  })
  local function typed(...)
    local seen = {}
    for _, keys in ipairs({ ... }) do
      session.typed(keys)
      seen[#seen + 1] = keys .. ": " .. session.lua("return Seen()")
    end
    return seen
  end
  local function fresh(opts, lines, name)
    session.typed("<Esc>")
    session.lua("Fresh(...)", opts, lines, name)
  end
  -- A search made by no search motion: its pattern is given to Vim and
  -- its matches are lit, the cursor staying where it is. No fold is
  -- landed in and none is visited: what is open after it was opened for
  -- what is highlighted, and by nothing else. (A search typed and carried
  -- out lands in a fold, which is opened for the visit before the matches
  -- are looked for: a chain landed in is open whole by then.)
  local function sought(pattern)
    session.lua("vim.fn.setreg('/', ...); vim.v.hlsearch = 1", pattern)
    session.typed("<Ignore>")
    return "=" .. pattern .. ": " .. session.lua("return Seen()")
  end
  return { session = session, typed = typed, fresh = fresh, sought = sought }
end

return M
