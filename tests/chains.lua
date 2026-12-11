-- A fold with no line of its own: the chain of an if and its else, every
-- line of which lies in one of the branches. Vim closes the innermost open
-- fold at a line, so no line reaches the chain. It can be closed all the
-- same, exactly, leaving the branches inside as they were; and so it comes
-- back from a snapshot and through a rebuild. On the stand-in server.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local ranges = require("crease.ranges")
  local folds = require("crease.window.folds")
  require("crease").setup()
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local text = {
    "fn f() {", --             1
    "  if a {", --             2  the chain 2..10, and its first branch 2..4
    "    one", --              3
    "  } else if b {", --      4  the chain of the last two 4..10 (Vim: 5..10), and the second branch (5..7)
    "    two", --              5
    "    more", --             6
    "  } else {", --           7  the third branch (Vim: 8..10)
    "    three", --            8
    "    if c { x }", --       9
    "  }", --                 10
    "  after", --             11
    "}", --                   12
    "", --                    13
    "fn g() {", --            14
    "  y", --                 15
    "}", --                   16
  }
  -- as a server sends them: 0-based, a line short of the closer
  local F, FIRST, SECOND, THIRD, G = { 0, 10 }, { 1, 2 }, { 3, 5 }, { 6, 8 }, { 13, 14 }
  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local function closed(win)
    return spans(folds.closed(win or 0))
  end
  local function levels(win)
    return vim.api.nvim_win_call(win or 0, function()
      local out = {}
      for line = 1, vim.api.nvim_buf_line_count(0) do
        out[line] = vim.fn.foldlevel(line)
      end
      return table.concat(out, "")
    end)
  end
  local function settle()
    t.wait(30)
  end
  local server, buf ---@type tests.Server, integer
  local files = 0
  local function fresh(first)
    local client = server and vim.lsp.get_client_by_id(server.client_id)
    if client then
      client:stop()
      vim.wait(2000, function()
        return vim.lsp.get_client_by_id(server.client_id) == nil
      end, 5)
      settle()
    end
    files = files + 1
    vim.cmd("silent tabonly")
    vim.cmd("silent only")
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/chains" .. files .. ".txt"))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, text)
    vim.cmd("silent write")
    buf = vim.api.nvim_get_current_buf()
    server = standin.new()
    server.ranges = standin.ranges(first or { F, FIRST, SECOND, THIRD, G })
    server.attach(buf)
    settle()
    vim.cmd("normal! zR")
  end
  --- Open the closed fold at a line, one level: what was closed inside it shows.
  local function open(line)
    vim.cmd(line .. "foldopen")
  end
  -- how often Vim is made to work the folds out again
  local private, rebuilds = vim._foldupdate, 0
  vim._foldupdate = function(...)
    rebuilds = rebuilds + 1
    return private(...)
  end

  fresh()
  check(
    "three branches, the chain of all three and of the last two",
    spans(ranges.ranges(0)),
    "1..12 2..10 2..4 4..10 4..7 7..10 14..16"
  )
  -- (the levels: the function 1, the outer chain 2, the first branch and the
  -- inner chain 3, the last two branches 4)
  local all = "1333444444110111"
  check("as Vim holds them", levels(), all)
  -- the chain as a search is told of it: its lines, and its folds as Vim
  -- holds them (the fold of all three is none of them: no line of it is
  -- shared)
  local function chains()
    local state, out = require("crease.ranges.state"), {}
    for _, chain in ipairs(state.chains(state.states[buf])) do
      out[#out + 1] = chain.first .. ".." .. chain.last .. ": " .. spans(chain.folds)
    end
    return table.concat(out, "; ")
  end
  check(
    "the folds that share lines are one chain; the function round it and the one beside it are of none",
    chains(),
    "2..10: 2..4 5..10 5..7 8..10"
  )
  require("crease.ranges.state").states[buf].owners[3] = "start"
  check(
    "a shared line given to the fold that begins on it: the chain's folds as Vim holds them then",
    chains(),
    "2..10: 2..3 4..10 4..7 8..10"
  )
  require("crease.ranges.state").states[buf].owners[3] = nil

  -- from everything open ----------------------------------------------------------------

  rebuilds = 0
  check("the chain closes, though no line is its own", folds.close_exact(2, 10), true)
  check("it is what is closed, and nothing else", closed(), "2..10")
  check("Vim's folds are what they were", levels(), all)
  open(2)
  check("opened again, no branch inside it is closed", closed(), "")
  check("that took two rebuilds, of this window", rebuilds, 2)

  check("the chain of the last two branches closes too", folds.close_exact(5, 10), true)
  check("and is what is closed", closed(), "5..10")
  open(5)
  check("with nothing closed inside", closed(), "")

  -- what is closed inside stays closed inside
  check("a branch closed first", folds.close_exact(8, 10), true)
  check("then the chain around it", { folds.close_exact(2, 10), closed() }, { true, "2..10" })
  -- looked into, as a snapshot looks: the branch inside it is found, and
  -- the chain is closed again as it was, though no line is its own
  local looked = {}
  for _, fold in ipairs(folds.closed(0, true)) do
    looked[#looked + 1] = fold.start .. ".." .. fold.stop
  end
  check("a closed chain looked into: the branch closed inside it is found, and the chain is closed still", {
    table.concat(looked, " "),
    closed(),
  }, { "2..10 8..10", "2..10" })
  open(2)
  check("opened one level, that branch is what is closed inside, and nothing else", closed(), "8..10")
  vim.cmd("normal! zR")

  -- other folds are left as they are
  folds.close_exact(14, 16)
  check("with another fold closed, the chain closes and that one stays", {
    folds.close_exact(2, 10),
    closed(),
  }, { true, "2..10 14..16" })
  open(2)
  check("and nothing new is closed inside or outside", closed(), "14..16")
  vim.cmd("normal! zR")

  -- lines that are no fold: nothing closes, and nothing is rebuilt to find that out
  rebuilds = 0
  check("lines that are no fold do not close", {
    folds.close_exact(2, 9),
    folds.close_exact(3, 10),
    folds.close_exact(2, 11),
    closed(),
    rebuilds,
  }, { false, false, false, "", 0 })
  -- (the first two branches together: every line in a branch, as with a
  -- chain, and no fold)
  rebuilds = 0
  check("two branches that are no chain do not close, and nothing is rebuilt to find that out", {
    folds.close_exact(2, 7),
    closed(),
    rebuilds,
  }, { false, "", 0 })
  -- whoever offers a way round is not taken at their word
  local way = folds.reach
  folds.reach = function()
    return true
  end
  check("a way round that says it closed a fold and did not is not believed", folds.close_exact(2, 7), false)
  folds.reach = way
  check("a fold with lines of its own closes as before, with no rebuild", {
    folds.close_exact(1, 12),
    closed(),
    rebuilds,
  }, { true, "1..12", 0 })
  vim.cmd("normal! zR")

  -- every pair of lines: a fold closes exactly when the ranges have it,
  -- chains and all, from everything open and with other folds closed first
  local is_fold = {}
  for span in ("1..12 2..10 2..4 5..10 5..7 8..10 14..16"):gmatch("%S+") do
    is_fold[span] = true
  end
  local wrong, pairs_tried, last = {}, 0, vim.api.nvim_buf_line_count(buf)
  for _, first in ipairs({ {}, { { 14, 16 } }, { { 8, 10 } }, { { 2, 4 }, { 14, 16 } } }) do
    local already = {}
    for _, f in ipairs(first) do
      already[#already + 1] = f[1] .. ".." .. f[2]
    end
    for s = 1, last - 1 do
      for e = s + 1, last do
        vim.cmd("normal! zR")
        for _, f in ipairs(first) do
          folds.close_exact(f[1], f[2])
        end
        local before = closed()
        local did = folds.close_exact(s, e)
        local span = s .. ".." .. e
        pairs_tried = pairs_tried + 1
        local now = closed()
        if did ~= (is_fold[span] == true) or (not did and now ~= before) or (did and not now:find(span, 1, true)) then
          wrong[#wrong + 1] = ("%s after [%s]: %s, closed %s"):format(
            span,
            table.concat(already, " "),
            tostring(did),
            now
          )
        elseif did and levels() ~= all then
          wrong[#wrong + 1] = span .. ": Vim's folds changed to " .. levels()
        end
      end
    end
  end
  check("every pair of lines closes exactly when it is a fold, whatever else is closed", {
    pairs_tried,
    #wrong,
    wrong[1],
  }, { 480, 0, nil })
  vim.cmd("normal! zR")

  -- a second window on the buffer is not touched
  vim.cmd("split")
  local other = vim.api.nvim_get_current_win()
  vim.cmd("14foldclose")
  vim.cmd("wincmd p")
  check("closing the chain in one window", folds.close_exact(2, 10), true)
  check("leaves another window on the buffer as it was", { closed(other), levels(other) }, { "14..16", all })
  vim.cmd("only")
  vim.cmd("normal! zR")

  -- it comes back ----------------------------------------------------------------------------------

  folds.close_exact(2, 10)
  folds.close_exact(14, 16)
  local kept = folds.snapshot(buf)
  vim.cmd("normal! zR")
  folds.restore(buf, kept)
  check("a closed chain comes back from a snapshot", closed(), "2..10 14..16")
  vim.cmd("normal! zR")
  -- (with its branches closed inside it too: the first branch begins on
  -- the chain's own line, and the second on the line of the two after it)
  vim.cmd("normal! zM")
  local whole = spans(folds.closed(0, true))
  kept = folds.snapshot(buf)
  vim.cmd("normal! zR")
  folds.restore(buf, kept)
  check("a chain closed with every branch inside it comes back from a snapshot whole", {
    whole,
    spans(folds.closed(0, true)),
  }, { "1..12 2..10 2..4 5..10 5..7 8..10 14..16", "1..12 2..10 2..4 5..10 5..7 8..10 14..16" })
  vim.cmd("normal! zR")

  -- a rebuild that drops it: the function around it goes, and every level
  -- inside changes
  folds.close_exact(2, 10)
  server.ranges = standin.ranges({ FIRST, SECOND, THIRD, G })
  local asked = #server.asked()
  vim.api.nvim_buf_set_text(buf, 12, 0, 12, 0, { " " })
  vim.wait(2000, function()
    return #server.asked() > asked
  end, 5)
  settle()
  check("a closed chain is still closed after a rebuild that changed every level in it", {
    spans(ranges.ranges(0)),
    closed(),
    levels(),
  }, { "2..10 2..4 4..10 4..7 7..10 14..16", "2..10", "0222333333000111" })
  vim.cmd("normal! zR")

  -- the same with another fold closed, and a fold that is new, around
  -- that one: the chain and the other fold are closed after, the new one
  -- is not
  fresh()
  folds.close_exact(2, 10)
  folds.close_exact(14, 16)
  server.ranges = standin.ranges({ FIRST, SECOND, THIRD, G, { 12, 14 } })
  asked = #server.asked()
  vim.api.nvim_buf_set_text(buf, 12, 0, 12, 0, { " " })
  vim.wait(2000, function()
    return #server.asked() > asked
  end, 5)
  settle()
  check("through a rebuild that takes the function away and puts a new fold around the other", {
    spans(ranges.ranges(0)),
    closed(),
  }, { "2..10 2..4 4..10 4..7 7..10 13..16 14..16", "2..10 14..16" })
  vim.cmd("normal! zR")

  -- a window with folding switched off: the chain is closed all the same,
  -- to show when folding is switched on, and nothing else is
  fresh()
  vim.cmd("setlocal nofoldenable")
  local off = { folds.close_exact(2, 10), vim.fn.foldclosed(2), vim.wo.foldenable }
  vim.cmd("setlocal foldenable")
  check("with folding switched off in the window, a chain closes unseen, and it alone", {
    off,
    closed(),
    levels(),
  }, { { true, -1, false }, "2..10", all })
  vim.cmd("normal! zR")

  -- while someone types, Vim rebuilds no folds: the chain is not tried
  vim.keymap.set("i", "<F9>", function()
    _G.crease_test_typing = { folds.close_exact(2, 10), rebuilds }
  end)
  rebuilds = 0
  vim.cmd('silent execute "normal Gox\\<F9>\\<Esc>"')
  vim.keymap.del("i", "<F9>")
  check("while typing, a chain is not tried, and no rebuild is made for it", _G.crease_test_typing, { false, 0 })
  vim.cmd("silent undo")
  vim.cmd("normal! zR")

  -- a chain that is the whole buffer, first line to last
  local whole = { "fn h(", "  a,", ") {", "  x", "}" }
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/whole.txt"))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, whole)
  vim.cmd("silent write")
  local signature = standin.new()
  signature.ranges = standin.ranges({ { 0, 1 }, { 2, 3 } })
  signature.attach(0)
  settle()
  vim.cmd("normal! zR")
  local before = levels()
  check("parameters and body: a chain from the buffer's first line to its last", {
    spans(ranges.ranges(0)),
    folds.close_exact(1, 5),
    closed(),
    levels() == before,
  }, { "1..5 1..3 3..5", true, "1..5", true })
  open(1)
  check("opened again, neither the parameters nor the body is closed", closed(), "")
  vim.lsp.get_client_by_id(signature.client_id):stop()
  vim.wait(2000, function()
    return vim.lsp.get_client_by_id(signature.client_id) == nil
  end, 5)
  settle()
  vim.cmd("bwipeout!")
  buf = vim.api.nvim_get_current_buf()

  -- without Neovim's private function the same holds
  vim._foldupdate = nil
  fresh()
  check(
    "without Neovim's private function: the chain closes",
    { folds.close_exact(2, 10), closed() },
    { true, "2..10" }
  )
  open(2)
  check("without it: nothing is closed inside", { closed(), levels() }, { "", all })
  vim._foldupdate = private

  -- where no server folds, there are no such folds to reach
  vim.cmd("enew")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a", "  b", "  c", "d" })
  vim.bo.shiftwidth = 2
  vim.cmd("normal! zx")
  vim.cmd("normal! zR")
  check("in a buffer no server folds, a miss is a miss", { folds.close_exact(1, 3), closed() }, { false, "" })
  vim.cmd("bwipeout!")
end)
