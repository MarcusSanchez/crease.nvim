-- Folding by the toggle, where regions share a line: `} else {` ends the
-- if and starts the else, `) {` ends the parameters and starts the body.
-- The line goes to the region that is folded, so an else folds without its
-- if and a body without its parameters; and when the neighbour holding the
-- line is already closed, the fold is the chain they both belong to. On
-- the stand-in server.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local crease = require("crease")
  local ranges = require("crease.ranges")
  local folds = require("crease.window.folds")
  crease.setup()
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local text = {
    "fn h(", --            1   parameters 1..4, body 4..15, the two a chain 1..15
    "  a,", --             2
    "  b,", --             3
    ") {", --              4
    "  if x {", --         5   branches 5..7, 7..9, 9..11; the chain 5..11, and of the last two 7..11
    "    one", --          6
    "  } else if y {", --  7
    "    two", --          8
    "  } else {", --       9
    "    three", --       10
    "  }", --             11
    "  v = {", --         12   a literal 12..14
    "    k,", --          13
    "  }", --             14
    "}", --               15
    "", --                16
    "fn g() {", --        17   17..23
    "  if p {", --        18   branches 18..20, 20..22; the chain 18..22
    "    q", --           19
    "  } else {", --      20
    "    r", --           21
    "  }", --             22
    "}", --               23
  }
  -- as a server sends them: 0-based, each a line short of its closer
  local answer = {
    { 0, 2 },
    { 3, 13 },
    { 4, 5 },
    { 6, 7 },
    { 8, 9 },
    { 11, 12 },
    { 16, 21 },
    { 17, 18 },
    { 19, 20 },
  }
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
  local function settle()
    t.wait(30)
  end
  vim.cmd.edit(vim.fn.fnameescape(dir .. "/toggle.txt"))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, text)
  vim.cmd("silent write")
  local buf = vim.api.nvim_get_current_buf()
  local server = standin.new()
  server.ranges = standin.ranges(answer)
  server.attach(buf)
  settle()
  vim.cmd("normal! zR")
  local last = #text
  --- Do Vim's folds agree with what the plugin tells it? The lines whose
  --- fold level in the window is not the level the fold expression gives.
  --- (Not the lines marked as the end of a fold: the mark names the
  --- shallowest fold ending there, and Vim counts the deepest.)
  local function out_of_step()
    local bad = {}
    for line = 1, vim.api.nvim_buf_line_count(buf) do
      local level = crease.foldexpr(line)
      if not level:find("<", 1, true) and vim.fn.foldlevel(line) ~= tonumber((level:gsub(">", ""))) then
        bad[#bad + 1] = line
      end
    end
    return bad
  end
  local is_range = {} -- every region the toggle may fold, by its lines
  for _, r in ipairs(ranges.ranges(0)) do
    is_range[r[1] .. ".." .. r[2]] = true
  end
  -- and every run of regions each of which ends on the line the next
  -- begins on: some branches of a chain, closed as one fold
  local is_run = {}
  local function runs(first, ended)
    for _, r in ipairs(ranges.ranges(0)) do
      if r[1] == ended and not is_run[first .. ".." .. r[2]] then
        is_run[first .. ".." .. r[2]] = true
        runs(first, r[2])
      end
    end
  end
  for _, r in ipairs(ranges.ranges(0)) do
    runs(r[1], r[2])
  end
  --- Toggle with the cursor on each of the lines in turn, from everything
  --- open; what is closed after the last.
  local function toggled(...)
    vim.cmd("normal! zR")
    for _, line in ipairs({ ... }) do
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      ranges.toggle()
    end
    return closed()
  end

  check(
    "the ranges: parameters and body, three branches, two branches, and their chains",
    spans(ranges.ranges(0)),
    "1..15 1..4 4..15 5..11 5..7 7..11 7..9 9..11 12..14 17..23 18..22 18..20 20..22"
  )
  check("Vim's folds agree with the fold expression", out_of_step(), {})

  -- one region at a time ------------------------------------------------------------------------

  check("on a branch's first line: that branch, through `} else {`", toggled(18), "18..20")
  check("inside the if: the same", toggled(19), "18..20")
  check("inside the else: the else, from `} else {`, without the if", toggled(21), "20..22")
  check("on `} else {` itself: the region that starts there", toggled(20), "20..22")
  check("on the else's closer: the else", toggled(22), "20..22")
  check("on the parameters: they alone, through `) {`", toggled(2), "1..4")
  check("on the signature's first line: the parameters, the smallest region starting there", toggled(1), "1..4")
  check("on `) {`: the body, from there", toggled(4), "4..15")
  check("on the function's closer: the body", toggled(15), "4..15")
  check("inside a literal in the body: the literal", toggled(13), "12..14")
  check("on a function without parameters to fold: the function", toggled(17), "17..23")
  check("a second toggle on a closed fold opens it", toggled(21, 21), "")
  check("from any line of the closed fold", toggled(21, 22), "")

  -- the shared line goes with what is folded, and Vim is told
  toggled(21)
  check("with the else folded, the if's lines are not in a fold that is closed", {
    vim.fn.foldclosed(18),
    vim.fn.foldclosed(19),
    vim.fn.foldclosed(20),
  }, { -1, -1, 20 })
  check("and Vim's folds agree with the fold expression", out_of_step(), {})
  check("the else opened, then the if folded: the line goes back to the if", toggled(21, 21, 19), "18..20")
  check("and Vim's folds agree again", out_of_step(), {})

  -- two regions ----------------------------------------------------------------------------------

  check("the if, then the else beside it: the chain of both", toggled(19, 21), "18..22")
  check("the else, then the if beside it: the chain", toggled(21, 19), "18..22")
  toggled(21, 19)
  vim.cmd("18foldopen")
  check("the chain opened: the branch folded first is still closed inside it", closed(), "20..22")
  check("a toggle on a closed chain opens it one level, like that", toggled(21, 19, 19), "20..22")
  check("the parameters, then the body: the whole function", toggled(2, 15), "1..15")
  check("the body, then the parameters: the whole function", toggled(15, 2), "1..15")
  check("regions that share no line fold side by side", toggled(2, 13, 21), "1..4 12..14 20..22")
  check("a fold inside the region is no neighbour: the body closes over a closed literal", toggled(13, 15), "4..15")
  check("nor one around it", toggled(15, 15, 13), "12..14")

  -- three branches, in every order
  check("if, else if: the two are one fold, and the else is left open", toggled(6, 8), "5..9")
  check("else if, if: the same", toggled(8, 6), "5..9")
  check("if, else if, else: the whole chain", toggled(6, 8, 10), "5..11")
  check("if, else: they share no line, and fold side by side", toggled(6, 10), "5..7 9..11")
  check("else, if: side by side", toggled(10, 6), "5..7 9..11")
  check("else if, else: the chain of the last two, the if left open", toggled(8, 10), "7..11")
  check("else, else if: the chain of the last two", toggled(10, 8), "7..11")
  check("if, else, else if: the whole chain", toggled(6, 10, 8), "5..11")
  check("else if, else, if: the whole chain", toggled(8, 10, 6), "5..11")
  check("Vim's folds agree with the fold expression after all that", out_of_step(), {})

  --- What Vim says of a fold command that finds no fold: its error.
  local function refused(code)
    local ok, err = pcall(vim.api.nvim_exec2, "lua " .. code, { output = true })
    return ok and "" or (tostring(err):gsub("^.-Vim%(lua%):", ""))
  end
  -- the fold commands, as Vim's own count them ------------------------------------------------------------

  --- The closed folds at the line, outermost first (each opened in turn
  --- to see the one inside it: what is closed is spent by the look).
  local function nested(line)
    local seen = {}
    for _ = 1, 9 do
      local s = vim.fn.foldclosed(line)
      if s == -1 then
        break
      end
      seen[#seen + 1] = s .. ".." .. vim.fn.foldclosedend(line)
      vim.cmd(("%dfoldopen"):format(line))
    end
    return table.concat(seen, " ")
  end
  --- From everything open, with the cursor on the line: the commands in
  --- turn (a name, or a name and its count), and what is closed there.
  local function commands(line, ...)
    vim.cmd("normal! zR")
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    for _, c in ipairs({ ... }) do
      if type(c) == "table" then
        ranges[c[1]](c[2])
      else
        ranges[c]()
      end
    end
    return nested(line)
  end
  local whole = "1..15 4..15 5..11 5..7"
  check("close: the region the line belongs to; again, the one around it; and so on outwards", {
    commands(6, "close"),
    commands(6, "close", "close"),
    commands(6, "close", "close", "close"),
    commands(6, "close", "close", "close", "close"),
    commands(6, "close", "close", "close", "close", "close"),
  }, { "5..7", "5..11 5..7", "4..15 5..11 5..7", whole, whole })
  check("close with a count: that many regions, each around the last, and no further than there are", {
    commands(6, { "close", 2 }),
    commands(6, { "close", 3 }),
    commands(6, { "close", 9 }),
  }, { "5..11 5..7", "4..15 5..11 5..7", whole })
  check("close_all: every region around the line", commands(6, "close_all"), whole)
  check("toggle: closes one region, and opens one level of a closed fold; with a count, that many", {
    commands(6, "toggle"),
    commands(6, "toggle", "toggle"),
    commands(6, { "toggle", 2 }),
    commands(6, "close_all", "toggle"),
    commands(6, "close_all", { "toggle", 2 }),
  }, { "5..7", "", "5..11 5..7", "4..15 5..11 5..7", "5..11 5..7" })
  check("toggle_all: closes every region around the line; on a closed fold, opens every level", {
    commands(6, "toggle_all"),
    commands(6, "toggle_all", "toggle_all"),
    commands(6, "close", "toggle_all"),
  }, { whole, "", "" })
  local where = {}
  for _, name in ipairs({ "close", "close_all", "toggle_all" }) do
    vim.cmd("normal! zR")
    vim.api.nvim_win_set_cursor(0, { 16, 0 })
    where[#where + 1] = refused(([[require("crease.ranges").%s()]]):format(name))
  end
  check("each on a line in no region: Vim's own error", where, {
    "E490: No fold found",
    "E490: No fold found",
    "E490: No fold found",
  })
  check("Vim's folds agree with the fold expression after the commands", out_of_step(), {})
  vim.cmd("normal! zR")

  -- what the toggle leaves alone ---------------------------------------------------------------------

  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 16, 0 })
  local nothing = refused([[require("crease.ranges").toggle()]])
  check("where there is nothing to fold, nothing closes", closed(), "")
  check("and that is said as Vim says it: its own error", nothing, "E490: No fold found")
  vim.cmd("normal! zR")
  -- From here to the sweeps' end the fold commands are by themselves, with
  -- nobody keeping a caret: a fold that closes around the cursor leaves
  -- it where it is. (With the caret, the cursor goes to the fold line and
  -- comes back when the fold is opened: the typed checks at the end.)
  local acting, acted = folds.acting, folds.acted
  folds.acting, folds.acted = nil, nil
  vim.api.nvim_win_set_cursor(0, { 13, 3 })
  ranges.toggle()
  check("the cursor stays where it was", vim.api.nvim_win_get_cursor(0), { 13, 3 })

  -- folding switched off in the window (`zn`): folding a region switches
  -- it on, as Vim's own `zc` and `za` do
  toggled(13)
  vim.cmd("setlocal nofoldenable")
  vim.api.nvim_win_set_cursor(0, { 21, 0 })
  ranges.toggle()
  check("with folding switched off, a toggle switches it on and folds the region; what was closed is closed", {
    vim.wo.foldenable,
    closed(),
  }, { true, "12..14 20..22" })
  vim.cmd("setlocal nofoldenable")
  ranges.toggle()
  -- (with folding off Vim takes every fold for open, and its za closes:
  -- the fold closed underneath, so the region around it)
  check("on a region that was closed all along, it switches folding on and closes the one around it, as Vim's za", {
    vim.wo.foldenable,
    closed(),
  }, { true, "12..14 18..22" })
  toggled(13, 21)
  vim.cmd("setlocal nofoldenable")
  vim.api.nvim_win_set_cursor(0, { 19, 0 })
  ranges.toggle()
  check("beside a region closed unseen, the chain", { vim.wo.foldenable, closed() }, { true, "12..14 18..22" })
  vim.cmd("normal! zR")

  -- the function under the toggle, by itself: rows as the server counts
  -- them in, the lines of the fold to close out, the shared line claimed
  vim.cmd("normal! zR")
  local win = vim.api.nvim_get_current_win()
  check("fold() names the fold for a region and closes nothing", {
    { ranges.fold(buf, win, 19, 21) },
    closed(),
  }, { { 20, 22 }, "" })
  check("with 0 for the current buffer", { ranges.fold(0, win, 17, 19) }, { 18, 20 })
  check("rows that are no region: nothing", { ranges.fold(buf, win, 18, 21) }, {})
  check("a buffer no server folds: nothing", { ranges.fold(vim.api.nvim_create_buf(false, true), win, 19, 21) }, {})
  folds.close_exact(18, 20)
  check("beside a closed neighbour it names the chain", { ranges.fold(buf, win, 19, 21) }, { 18, 22 })
  vim.cmd("normal! zR")
  folds.close_exact(4, 15)
  check("a closed fold around the region is no neighbour", { ranges.fold(buf, win, 6, 8) }, { 7, 9 })
  vim.cmd("normal! zR")

  -- ownership is kept through the server's next answer
  toggled(21)
  local asked = #server.asked()
  vim.api.nvim_buf_set_text(buf, 15, 0, 15, 0, { " " })
  vim.wait(2000, function()
    return #server.asked() > asked
  end, 5)
  settle()
  check("after the server's next answer the else still has its line", { closed(), out_of_step() }, { "20..22", {} })

  -- every toggle, whatever went before ------------------------------------------------------------------

  -- A toggle on a closed fold opens that fold and no other. A toggle on an
  -- open line closes one fold around the cursor, and whatever was closed
  -- before is closed as it was, or lies inside the new fold. Vim's folds
  -- agree with the fold expression afterwards.
  local function holds(list, fold)
    for _, f in ipairs(list) do
      if f.start == fold.start and f.stop == fold.stop then
        return true
      end
    end
    return false
  end
  local function inside(fold, outer)
    return outer ~= nil and outer.start <= fold.start and fold.stop <= outer.stop
  end
  --- One toggle at `line`; what is wrong with it, if anything.
  local function step(line)
    local before = folds.closed(0)
    local was = vim.fn.foldclosed(line)
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    refused([[require("crease.ranges").toggle()]]) -- (on a line in no region Vim's error is said)
    local after = folds.closed(0)
    if #out_of_step() > 0 then
      return "Vim's folds out of step at " .. table.concat(out_of_step(), ",")
    elseif vim.api.nvim_win_get_cursor(0)[1] ~= line then
      return "the cursor moved"
    end
    if was ~= -1 then
      local opened
      for _, f in ipairs(before) do
        if f.start <= line and line <= f.stop then
          opened = f
        end
      end
      if holds(after, opened) then
        return "the closed fold did not open"
      end
      for _, f in ipairs(before) do
        if f ~= opened and not holds(after, f) then
          return "another fold opened: " .. spans({ f })
        end
      end
      for _, f in ipairs(after) do
        if not holds(before, f) and not inside(f, opened) then
          return "a fold closed elsewhere: " .. spans({ f })
        end
      end
      return nil
    end
    local new
    for _, f in ipairs(after) do
      if f.start <= line and line <= f.stop then
        new = f
      end
    end
    if not new then -- right only on the blank line between the functions, with nothing changed
      if line == 16 and spans(after) == spans(before) then
        return nil
      end
      return "nothing closed around the cursor"
    end
    if not (is_range[spans({ new })] or is_run[spans({ new })]) then
      return "what closed is no region, shared lines and all, and no run of a chain's branches: " .. spans({ new })
    end
    for _, f in ipairs(before) do
      if not holds(after, f) and not inside(f, new) then
        return "a closed fold changed: " .. spans({ f })
      end
    end
    for _, f in ipairs(after) do
      if f ~= new and not holds(before, f) then
        return "a second fold closed: " .. spans({ f })
      end
    end
    return nil
  end
  local wrong, tried = {}, 0
  for first = 1, last do
    for second = 1, last do
      vim.cmd("normal! zR")
      for _, line in ipairs({ first, second }) do
        local fault = step(line)
        tried = tried + 1
        if fault then
          wrong[#wrong + 1] = ("%d then %d, at %d: %s (closed %s)"):format(first, second, line, fault, closed())
          break
        end
      end
    end
  end
  check("every two toggles, on every pair of lines", { tried, #wrong, wrong[1] }, { 2 * last * last, 0, nil })
  math.randomseed(20261121)
  wrong, tried = {}, 0
  for _ = 1, 150 do
    vim.cmd("normal! zR")
    local path = {}
    for _ = 1, 8 do
      local line = math.random(1, last)
      path[#path + 1] = line
      local fault = step(line)
      tried = tried + 1
      if fault then
        wrong[#wrong + 1] = ("%s: %s (closed %s)"):format(table.concat(path, " "), fault, closed())
        break
      end
    end
  end
  check("150 runs of eight toggles on lines picked at random", { tried, #wrong, wrong[1] }, { 1200, 0, nil })
  folds.acting, folds.acted = acting, acted
  vim.cmd("normal! zR")

  -- a second window on the buffer: who has a shared line is the buffer's ---------------------------------

  vim.cmd("split")
  local other = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_cursor(other, { 19, 0 })
  ranges.toggle()
  local there = closed(other)
  vim.cmd("wincmd p")
  vim.api.nvim_win_set_cursor(0, { 21, 0 })
  ranges.toggle()
  -- KNOWN LIMIT, not the behaviour wanted. Which region has a shared line
  -- is kept for the buffer, and what is closed is each window's own: the
  -- else folded here takes `} else {` from the if that is closed in the
  -- other window, and that fold is gone there.
  check("known limit: the else folded in one window opens the if folded in another", {
    there,
    closed(),
    closed(other),
  }, { "18..20", "20..22", "" })
  vim.cmd("only")
  vim.cmd("normal! zR")

  -- a window whose own expression calls the plugin's ------------------------------------------------------

  -- (its folds are worked out by the plugin's expression: the fold keys
  -- choose a region there as in a window that folds by that expression)
  function _G.CreaseTestAsks()
    return crease.foldexpr()
  end
  vim.cmd("split")
  vim.cmd("setlocal foldmethod=expr foldexpr=v:lua.CreaseTestAsks() foldlevel=99")
  vim.cmd("normal! zx")
  check("a window whose own expression calls the plugin's: the fold keys choose a region there too", {
    require("crease.window.options").ours(),
    toggled(19, 21),
    toggled(20),
    out_of_step(),
  }, { false, "18..22", "20..22", {} })
  vim.cmd("close")
  vim.cmd("normal! zR")
  -- (a window that folds another way has Vim's own keys all the same,
  -- also where a fold of its own has a region's very lines)
  vim.cmd("split")
  vim.cmd("setlocal foldmethod=manual")
  vim.cmd("normal! zE")
  vim.cmd("20,22fold")
  vim.cmd("normal! zR")
  vim.cmd("21,22fold")
  check(
    "a window that folds by hand: Vim's own key there, also where one of its folds has a region's lines",
    toggled(21),
    "21..22"
  )
  vim.cmd("close")
  vim.cmd("normal! zR")
  -- (a window that asked the plugin's expression and is given another
  -- with no word of it, as the plugin gives a window back: it asks no
  -- more. Given one that asks, it is taken to ask once it has.)
  local function asks()
    return require("crease.ranges.expr").folds(vim.api.nvim_get_current_win())
  end
  function _G.CreaseTestOther()
    return "0"
  end
  vim.cmd("split")
  vim.cmd("normal! zx")
  local asked = { asks() }
  vim.cmd("noautocmd setlocal foldexpr=v:lua.CreaseTestOther()")
  vim.cmd("normal! zx")
  asked[#asked + 1] = asks()
  vim.cmd("noautocmd setlocal foldexpr=v:lua.CreaseTestAsks()")
  vim.cmd("normal! zx")
  asks()
  vim.cmd("normal! zx")
  asked[#asked + 1] = asks()
  check("a window given another expression with no word of it: its folds are the plugin's no more", asked, {
    true,
    false,
    true,
  })
  -- (and given another that asks too, its folds are the plugin's still,
  -- once that one has worked them out)
  function _G.CreaseTestAsksToo()
    return crease.foldexpr()
  end
  vim.cmd("noautocmd setlocal foldexpr=v:lua.CreaseTestAsksToo()")
  vim.cmd("normal! zx")
  check("given another that asks the plugin's too, with no word of it: the plugin's still", asks(), true)
  _G.CreaseTestAsksToo = nil
  vim.cmd("close")
  vim.cmd("normal! zR")
  -- (and where that expression has folds of its own, which are no
  -- region's, the key is Vim's own: it closes the fold Vim has there)
  vim.fn.writefile({ "f(", "  a,", ")", "", "x", "  y", "  z", "w" }, dir .. "/adds.txt")
  vim.cmd.split(vim.fn.fnameescape(dir .. "/adds.txt"))
  local adding = standin.new("adding")
  adding.ranges = standin.ranges({ { 0, 1 } })
  adding.attach(vim.api.nvim_get_current_buf())
  settle()
  function _G.CreaseTestAdds()
    local level = crease.foldexpr()
    local own = { [5] = "1", [6] = "2", [7] = "2", [8] = "1" }
    return own[vim.v.lnum] or level
  end
  vim.cmd("setlocal foldmethod=expr foldexpr=v:lua.CreaseTestAdds() foldlevel=99")
  vim.cmd("normal! zx")
  local nowhere = refused([[vim.api.nvim_win_set_cursor(0, { 4, 0 }); require("crease.ranges").toggle()]])
  check("there, on a line that expression folds and no region holds: the key is Vim's own", {
    spans(ranges.ranges(0)),
    toggled(6),
    toggled(2),
    nowhere,
  }, { "1..3", "6..7", "1..3", "E490: No fold found" })
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 6, 0 })
  ranges.close()
  ranges.close()
  check(
    "and on a closed fold of that expression's with no region round it: Vim's own, the fold round it",
    closed(),
    "5..8"
  )
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 6, 0 })
  vim.cmd("normal! zc")
  vim.cmd("setlocal nofoldenable")
  ranges.toggle()
  check("and with folding switched off there: Vim's own key as it is then, which switches it on and closes", {
    vim.wo.foldenable,
    closed(),
  }, { true, "5..8" })
  vim.cmd("bwipeout!")
  _G.CreaseTestAsks, _G.CreaseTestAdds, _G.CreaseTestOther = nil, nil, nil
  vim.cmd("normal! zR")

  -- without server folds the toggle is Vim's ---------------------------------------------------------------

  vim.cmd("enew")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a", "  b", "  c", "d" })
  vim.bo.shiftwidth = 2
  vim.cmd("normal! zx")
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 2, 0 })
  ranges.toggle()
  local once = closed()
  ranges.toggle()
  check("in a buffer no server folds, the toggle is Vim's own", { once, closed() }, { "2..3", "" })
  vim.cmd("bwipeout!")
  -- a buffer no server folds (treesitter's folds, indent's, or none): the
  -- toggle is Vim's own there, and where it finds no fold the plugin says
  -- so as it does everywhere, and no error of Vim's comes out of it
  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "one", "two", "three" })
  vim.wo[0][0].foldmethod = "manual"
  local none = refused([[require("crease.ranges").toggle()]])
  check("no server's folds and no fold at the line: nothing closes, and Vim's own error is said", {
    vim.fn.foldclosed(1),
    none,
  }, { -1, "E490: No fold found" })
  vim.cmd("1,2fold")
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  ranges.toggle()
  check(
    "and a fold that is there is toggled as Vim toggles it",
    vim.fn.foldclosed(1) .. ".." .. vim.fn.foldclosedend(1),
    "1..2"
  )
  -- and each command is Vim's own key there, with its count
  vim.cmd("enew!")
  vim.o.shiftwidth = 4
  vim.api.nvim_buf_set_lines(
    0,
    0,
    -1,
    false,
    { "a", "    b", "        c", "            d", "            d2", "        c2", "    b2", "a2" }
  )
  vim.wo[0][0].foldmethod = "indent"
  local function own(...)
    vim.cmd("normal! zR")
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    for _, c in ipairs({ ... }) do
      ranges[c[1]](c[2])
    end
    local seen = {}
    for _ = 1, 9 do
      local s = vim.fn.foldclosed(4)
      if s == -1 then
        break
      end
      seen[#seen + 1] = s .. ".." .. vim.fn.foldclosedend(4)
      vim.cmd("4foldopen")
    end
    return table.concat(seen, " ")
  end
  check("no server's folds: close, toggle and their forms are Vim's own keys, with their counts", {
    own({ "close" }),
    own({ "close", 2 }),
    own({ "close_all" }),
    own({ "close_all" }, { "toggle" }),
    own({ "toggle", 2 }),
    own({ "toggle_all" }),
    own({ "close" }, { "toggle_all" }),
  }, { "4..5", "3..6 4..5", "2..7 3..6 4..5", "3..6 4..5", "3..6 4..5", "2..7 3..6 4..5", "" })
  vim.cmd("enew!")

  -- Typed, in a session of its own: where the window does not fold the
  -- plugin's way, and with folding switched off.
  local session = lib.child({
    init = ([[
      Here = %q
      -- (nothing highlighted: a search here is a visit, and no pattern
      -- left highlighted unfolds what a later check closes)
      vim.o.shiftwidth, vim.o.hlsearch = 2, false
      require("crease").setup({ persist = { enabled = false } })
      function Served(lines, ranges)
        vim.cmd("silent only | silent %%bwipeout!")
        local standin = dofile(Here .. "/helpers/server.lua")
        Server = Server or standin.new()
        Server.ranges = standin.ranges(ranges)
        vim.fn.writefile(lines, "served.txt")
        vim.cmd.edit("served.txt")
        Server.attach(vim.api.nvim_get_current_buf())
        vim.wait(2000, function()
          return require("crease.ranges").has(0)
        end, 5)
        vim.cmd("setlocal foldenable | normal! zR")
        vim.cmd("messages clear")
      end
      -- Change the text and wait until the server has been asked about
      -- it and its answer is in: `Came` counts the answers seen so.
      Came = 0
      function Answered(change)
        local before = #Server.asked()
        change()
        local came = vim.wait(3000, function()
          return #Server.asked() > before
        end, 5)
        vim.wait(120, function()
          return false
        end)
        Came = Came + (came and 1 or 0)
      end
      function Closed()
        local seen, out = {}, {}
        for l = 1, vim.fn.line("$") do
          local s = vim.fn.foldclosed(l)
          if s ~= -1 and not seen[s] then
            seen[s] = true
            out[#out + 1] = s .. ".." .. vim.fn.foldclosedend(l)
          end
        end
        return (vim.wo.foldenable and "" or "off ") .. table.concat(out, " ") .. vim.trim(vim.fn.execute("messages"))
      end
    ]]):format(here),
  })
  local many = {}
  for i = 1, 30 do
    many[i] = "line " .. i
  end
  local function diffed(keys)
    session.lua("Served(...)", many, { { 2, 25 } })
    session.lua(
      [[
      vim.cmd("diffthis | vnew | setlocal buftype=nofile")
      local lines = { ... }
      lines[15] = "another"
      vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
      vim.cmd("diffthis | wincmd p | normal! zR")
      vim.api.nvim_win_set_cursor(0, { 3, 0 })
      vim.cmd("messages clear")
    ]],
      unpack(many)
    )
    session.typed(keys)
    local left = session.lua("return { vim.wo.foldmethod, Closed() }")
    session.lua("vim.cmd('diffoff! | only')")
    return left
  end
  check("typed, in a window that folds by its differences: the fold keys are Vim's own there", {
    diffed("zc"),
    diffed("za"),
    diffed("zC"),
    diffed("zczo"),
  }, { { "diff", "1..8" }, { "diff", "1..8" }, { "diff", "1..8" }, { "diff", "" } })
  local nested = { "a", "  b", "    c", "      d", "      d2", "    c2", "  b2", "a2" }
  local function off(...)
    session.lua("Served(...)", nested, { { 1, 6 }, { 2, 5 }, { 3, 4 } })
    session.lua("vim.api.nvim_win_set_cursor(0, { 4, 6 })")
    for _, keys in ipairs({ ... }) do
      session.typed(keys)
    end
    return session.lua("return Closed()")
  end
  -- (with folding off Vim takes every fold for open, and what a command
  -- then does it does: each of these is what Vim's own keys leave on the
  -- same nesting made by indentation)
  check("typed, folding switched off over a fold closed before: the commands act, as Vim's do", {
    off("zc", "zn"),
    off("zc", "zn", "zc"),
    off("zc", "zn", "za"),
    off("zc", "zn", "zA"),
    off("zc", "zc", "zn", "zc"),
    off("zc", "zn", "zC", "zo"),
    off("zn", "zc"),
    off("zn", "2zc"),
    off("zC", "zn", "za"),
  }, { "off ", "3..6", "3..6", "2..7", "2..7", "3..6", "4..5", "3..6", "2..7" })
  -- The cursor's place across a fold key: closed around it, the fold has
  -- the caret; opened again by a fold key, with the caret not moved, the
  -- cursor is where it was, as Vim keeps it. Where a check says "as
  -- Vim's", its values are what Vim's own keys leave on the same nesting
  -- made by indentation, with no plugin. Where the cursor is in a closed
  -- fold still, it is on the caret; Vim's is hidden at the place.
  local two = vim.list_extend(vim.deepcopy(nested), { "x", "  y", "    z", "    z2", "  y2", "x2" })
  local function placed(lnum, ...)
    session.typed("<Esc>")
    session.lua("Served(...)", two, { { 1, 6 }, { 2, 5 }, { 3, 4 }, { 9, 12 }, { 10, 11 } })
    session.lua("vim.fn.winrestview({ lnum = ..., col = 6, curswant = 9 })", lnum)
    for _, keys in ipairs({ ... }) do
      session.typed(keys)
    end
    local c = session.lua("return vim.fn.getcurpos()")
    return ("%d:%d heading %d [%s]"):format(c[2], c[3] - 1, c[5], session.lua("return Closed()"))
  end
  local function place(...)
    return placed(4, ...)
  end
  -- (The keys of Vim's that put every fold to a level, or switch folding
  -- off or on, keep the column the cursor heads for in one Neovim and
  -- not in another. Where a check says "as Vim's" of them, the column is
  -- taken from the Neovim that runs the suite: the same keys in a session
  -- with no plugin, on the same nesting made by indentation.)
  local bare = lib.child({
    init = [[
      vim.o.shiftwidth = 2
      function Bare(lines)
        vim.cmd("silent %bwipeout!")
        vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
        vim.cmd("setlocal foldmethod=indent foldenable | normal! zR")
        vim.fn.winrestview({ lnum = 4, col = 6, curswant = 9 })
      end
    ]],
  })
  local function as_vims(...)
    bare.typed("<Esc>")
    bare.lua("Bare(...)", two)
    for _, keys in ipairs({ ... }) do
      bare.typed(keys)
    end
    return bare.lua("return vim.fn.getcurpos()[5]")
  end
  check(
    "typed: a fold closed around the cursor has the caret: on the cursor's character, or the fold line's first that is no blank",
    {
      place("zc"),
      place("zc", "zc"),
      place("zc", "zc", "zz"), -- (a z command that opens nothing leaves the caret where it is)
    },
    { "4:6 heading 10 [4..5]", "3:4 heading 10 [3..6]", "3:4 heading 10 [3..6]" }
  )
  -- (from a line the fold hides, where the caret and the kept place are
  -- two places: a z command that opens nothing does not go back to the
  -- place)
  check("typed: closed from a hidden line, then a z command that opens nothing: the caret stays where it is", {
    placed(5, "zc"),
    placed(5, "zc", "zz"),
    placed(5, "zc", "zt"),
  }, { "4:6 heading 10 [4..5]", "4:6 heading 10 [4..5]", "4:6 heading 10 [4..5]" })
  -- (a cursor on a line the fold hides has no character on the fold line:
  -- the caret is where `_` would put it, and not in the indentation. On
  -- the fold's first line it stays on its character, a blank too.)
  local function from(lines, ranges, lnum, col, ...)
    session.typed("<Esc>")
    session.lua("Served(...)", lines, ranges)
    session.lua("vim.fn.winrestview(...)", { lnum = lnum, col = col, curswant = col })
    for _, keys in ipairs({ ... }) do
      session.typed(keys)
    end
    local c = session.lua("return vim.fn.getcurpos()")
    return ("%d:%d [%s]"):format(c[2], c[3] - 1, session.lua("return Closed()"))
  end
  local all = { { 1, 6 }, { 2, 5 }, { 3, 4 }, { 9, 12 }, { 10, 11 } }
  local tabbed = { "a", "\tb {", "\t\tc", "\t}", "a2" }
  check(
    "typed: closed around a cursor on a line it hides, the caret is on the fold line's first character that is no blank",
    {
      from(two, all, 5, 6, "zc"),
      from(two, all, 12, 4, "zc"),
      from(two, all, 5, 6, "zC"),
      from(two, all, 5, 6, "za"),
      from(tabbed, { { 1, 3 } }, 3, 2, "zc"),
      from({ "a {", "  b", "}" }, { { 0, 2 } }, 2, 2, "zc"), -- (no indentation: the first cell)
    },
    { "4:6 [4..5]", "11:4 [11..12]", "2:2 [2..7]", "4:6 [4..5]", "2:1 [2..4]", "1:0 [1..3]" }
  )
  -- A chain of more than two branches: a branch folded beside a closed
  -- neighbour makes one fold of the two, and takes no third along. (The
  -- steps: a number puts the cursor on that line, a string is typed.)
  local three = { "if a {", "  x", "} else if b {", "  y", "} else {", "  z", "}", "after" }
  local four = { "if a {", "  x", "} else if b {", "  y", "} else if c {", "  z", "} else {", "  w", "}", "after" }
  -- (the three inside a function)
  local within = { "fn f() {", "if a {", "  x", "} else if b {", "  y", "} else {", "  z", "}", "}", "after" }
  within.served = { { 0, 7 }, { 1, 2 }, { 3, 4 }, { 5, 6 } }
  -- (and the three with another block after them)
  local beside = { "if a {", "  x", "} else if b {", "  y", "} else {", "  z", "}", "fn g() {", "  q", "}" }
  beside.served = { { 0, 1 }, { 2, 3 }, { 4, 5 }, { 7, 8 } }
  local function chain(lines, ...)
    session.typed("<Esc>")
    local served = lines.served or {}
    for row = 0, lines.served and -1 or #lines - 3, 2 do
      served[#served + 1] = { row, row + 1 }
    end
    session.lua("Served(...)", vim.list_slice(lines), served)
    for _, step in ipairs({ ... }) do
      if type(step) == "number" then
        session.lua("vim.api.nvim_win_set_cursor(0, { ..., 0 })", step)
      elseif type(step) == "table" then
        session.lua(step[1])
      else
        session.typed(step)
      end
    end
    return session.lua([[
      local out, l = {}, 1
      while l <= vim.fn.line("$") do
        local s = vim.fn.foldclosed(l)
        if s ~= -1 then
          out[#out + 1] = s .. ".." .. vim.fn.foldclosedend(l) .. " " .. vim.trim(vim.fn.foldtextresult(s))
          l = vim.fn.foldclosedend(l) + 1
        else
          l = l + 1
        end
      end
      local c = vim.api.nvim_win_get_cursor(0)
      return c[1] .. ":" .. c[2] .. " " .. table.concat(out, " | ")
    ]])
  end
  check("typed: the first branch closed, then the second: the two are one fold, and the third is left open", {
    chain(three, 2, "zc", 4, "zc"),
    chain(three, 4, "zc", 2, "zc"),
    chain(three, 2, "za", 4, "za"),
  }, {
    "1:0 1..5 if a { ... } else if b { ... } else {",
    "1:0 1..5 if a { ... } else if b { ... } else {",
    "1:0 1..5 if a { ... } else if b { ... } else {",
  })
  check("typed: the third folded after them, the chain is closed whole; and the last two by themselves", {
    chain(three, 2, "zc", 4, "zc", 6, "zc"),
    chain(three, 6, "zc", 4, "zc"),
    chain(three, 6, "zc", 4, "zc", 2, "zc"),
  }, {
    "1:0 1..7 if a { ... } else if b { ... } else { ... }",
    "3:0 3..7 } else if b { ... } else { ... }",
    "1:0 1..7 if a { ... } else if b { ... } else { ... }",
  })
  check("typed: the fold of two branches opened again: the one closed first is closed still", {
    chain(three, 2, "zc", 4, "zc", "zo"),
    chain(three, 4, "zc", 2, "zc", "zo"),
    chain(three, 2, "zc", 4, "zc", "zo", { [[vim.api.nvim_exec_autocmds("SafeState", {})]] }), -- (and once Vim is idle)
  }, {
    "4:0 1..3 if a { ... } else if b {",
    "2:0 3..5 } else if b { ... } else {",
    "4:0 1..3 if a { ... } else if b {",
  })
  -- (the fold of two is gone once Vim is idle, and the range it stood in
  -- the way of, the second branch with the third, is a fold again: the
  -- third branch's lines lie one level deeper for it. While it is held
  -- closed it is no region of the server's, for whoever asks for those.)
  local function made(...)
    chain(three, ...)
    return session.lua([[
      local mine = false
      for _, r in ipairs(require("crease.ranges").ranges(0)) do
        mine = mine or (r[1] == 1 and r[2] == 5)
      end
      return { vim.fn.foldlevel(6), mine }
    ]])
  end
  check("typed: the fold of two branches, held closed and opened again: its level gone, and never a region", {
    made(2, "zc", 4, "zc"),
    made(2, "zc", 4, "zc", "zo"),
    made(),
  }, { { 2, false }, { 3, false }, { 3, false } })
  check("typed: and with it open, the third branch folds by itself", {
    chain(three, 2, "zc", 4, "zc", "zo", 6, "zc"),
  }, { "5:0 1..3 if a { ... } else if b { | 5..7 } else { ... }" })
  -- (whoever closes a fold by its lines asks for it first: what puts
  -- back the folds kept from the last session, a snapshot's restore, the
  -- caret after an insert. The lines of two branches are made a fold of.)
  check("the fold of two branches is made for whoever asks for its lines, with everything open", {
    chain(three, {
      [[
        local s, e = require("crease.ranges").fold(0, vim.api.nvim_get_current_win(), 0, 4)
        require("crease.window.folds").close_exact(s, e)
      ]],
    }),
    chain(three, { [[return require("crease.ranges").fold(0, vim.api.nvim_get_current_win(), 0, 3)]] }), -- (no run of branches)
  }, { "1:0 1..5 if a { ... } else if b { ... } else {", "1:0 " })
  -- (a new answer from the server: the folds are worked out again, and the
  -- fold of two branches is among them still, a line further down)
  check("typed: the server answers again for a text a line longer: the fold of two branches is closed still", {
    chain(three, 2, "zc", 4, "zc", {
      [[
        Server.ranges = dofile(Here .. "/helpers/server.lua").ranges({ { 1, 2 }, { 3, 4 }, { 5, 6 } })
        Answered(function()
          vim.api.nvim_buf_set_lines(0, 0, 0, false, { "top" })
        end)
      ]],
    }),
    -- (with another fold closed beside it: both are put back, and the
    -- answer that no longer has the second branch takes the fold of two
    -- with it)
    chain(beside, 9, "zc", 2, "zc", 4, "zc", {
      [[
        Server.ranges = dofile(Here .. "/helpers/server.lua").ranges({ { 1, 2 }, { 3, 4 }, { 5, 6 }, { 8, 9 } })
        Answered(function()
          vim.api.nvim_buf_set_lines(0, 0, 0, false, { "top" })
        end)
      ]],
    }),
    chain(three, 2, "zc", 4, "zc", {
      [[
        Server.ranges = dofile(Here .. "/helpers/server.lua").ranges({ { 0, 1 }, { 4, 5 } })
        Answered(function()
          vim.api.nvim_buf_set_lines(0, 3, 4, false, { "  y2" })
        end)
      ]],
    }),
    session.lua("return Came"),
  }, {
    "2:0 2..6 if a { ... } else if b { ... } else {",
    "2:0 2..6 if a { ... } else if b { ... } else { | 9..11 fn g() { ... }",
    "1:0 ",
    3, -- (each of the three had its answer: none is the edit's shift alone)
  })
  -- (the fold of two branches is one for as long as a window holds it
  -- closed. Opened, it is gone once Vim is idle; inside a closed fold it
  -- is kept, and so it is while a search has it open for a visit.)
  local idle = { [[vim.api.nvim_exec_autocmds("SafeState", {})]] }
  check("typed: closed inside the function closed around it, the fold of two branches is there when that is opened", {
    chain(within, 3, "zc", 5, "zc", 1, "zc", idle),
    chain(within, 3, "zc", 5, "zc", 1, "zc", idle, "zo", idle),
  }, { "1:0 1..9 fn f() { ... }", "1:0 2..6 if a { ... } else if b { ... } else {" })
  -- (a match in one branch opens every fold of the chain: both branches)
  check(
    "typed: a search that visits a match inside it opens both branches and leaves it one fold: closed again when the cursor goes",
    {
      chain(three, 2, "zc", 4, "zc", "/y<CR>", idle),
      chain(three, 2, "zc", 4, "zc", "/y<CR>", idle, "8G", idle),
    },
    { "4:2 ", "8:2 1..5 if a { ... } else if b { ... } else {" }
  )
  -- A command of Vim's own closes by line or by level and asks no
  -- region: in a branch that is not the first it closes what is left of
  -- the branch, its first line being its neighbour's. The branch then
  -- takes its first line, and reads as by the plugin's key. (These say
  -- that it does, by whichever of the two ways comes first here: when
  -- Vim is idle after the keys, or as the fold line is drawn. Each way
  -- by itself is held further down, by `idle` and by `ex`.)
  local pair = { "if a {", "  x", "} else {", "  y", "}", "after" }
  -- (an idle moment, said. A session driven by calls has idle moments of
  -- its own, on 0.11 not after every call: a check that needs one says
  -- it, and one that is to see what happens with none makes its command
  -- and reads the folds in a single call)
  local still = { [[vim.api.nvim_exec_autocmds("SafeState", {})]] }
  local function own(command)
    return { ("vim.cmd('normal! %s') vim.cmd('redraw') vim.wait(60, function() return false end)"):format(command) }
  end
  check("Vim's own zc in a branch that is not the first: the branch whole, from its own first line", {
    chain(three, 6, own("zc")),
    chain(three, 4, own("zc")),
    chain(three, 2, own("zc")), -- (the first branch has its first line: as it was)
  }, {
    "6:0 5..7 } else { ... }",
    "4:0 3..5 } else if b { ... } else {",
    "2:0 1..3 if a { ... } else if b {",
  })
  check("Vim's own za beside a branch the plugin's key closed: both closed, each from its own first line", {
    chain(pair, 2, "zc", 4, own("za")),
    chain(three, 2, "zc", 6, own("za")),
  }, {
    "4:0 1..2 if a { ... | 3..5 } else { ... }",
    "6:0 1..3 if a { ... } else if b { | 5..7 } else { ... }",
  })
  check(
    "every fold closed by zM, then the chain opened by zo, its two fold lines drawn before Vim is idle: every branch open",
    {
      chain(three, own("zM"), 1, own("zo"), still),
    },
    { "1:0 " }
  )
  -- (a server's answer comes to nothing between a fold line of what is
  -- left being drawn and the moment after, and the file's own folds have
  -- one of those very lines: what was noted is of ranges that are no
  -- more, and nothing is done or said)
  local indented = { "if a {", "  x", "} else {", "  y", "  }", "after" }
  indented.served = { { 0, 1 }, { 2, 3 } }
  local emptied = chain(indented, 4, {
    [[local opt, more = vim.o.messagesopt, vim.o.more
      -- (an error of many lines is not to be waited on, nor paged)
      vim.o.messagesopt, vim.o.more = 'wait:0,history:500', false
      vim.cmd('normal! zc') vim.cmd('redraw')
      local buf = vim.api.nvim_get_current_buf()
      local st = require('crease.ranges.state').states[buf]
      st.answers = {}
      require('crease.ranges.server').apply(buf, st)
      vim.wait(60, function() return false end)
      Said = vim.trim(vim.fn.execute('messages')):sub(1, 120)
      vim.o.messagesopt, vim.o.more = opt, more]],
  })
  check("a server's answer come to nothing after a fold line of what is left was drawn: nothing is said", {
    emptied,
    session.lua("return Said"),
  }, { "4:0 4..5 y ... }", "" })
  -- (a region that begins one line under the region around it and ends
  -- with it is no leftover of that one: its lines are its own)
  local calls = { "foo(", "  bar(", "    x", "  ))", "after" }
  calls.served = { { 0, 2 }, { 1, 2 } }
  check("Vim's own zc in a region that ends where the region around it ends: that region, and no more", {
    chain(calls, 3, own("zc")),
  }, { "3:0 2..4 bar( ... ))" })
  -- Where the command was read as keys it is put right sooner: when Vim
  -- is idle after it, which is before anything is drawn. (Nothing is
  -- drawn here: no fold line was asked for.)
  local function idle(command)
    return { ("vim.cmd('normal! %s') vim.api.nvim_exec_autocmds('SafeState', {})"):format(command) }
  end
  check("Vim's own fold command read as keys: put right once Vim is idle after it, with nothing drawn yet", {
    chain(three, 6, idle("zc")),
    chain(three, 4, idle("zc")),
    chain(pair, 2, "zc", 4, idle("za")),
    chain(three, idle("zM"), 1, idle("zo")),
  }, {
    "6:0 5..7 } else { ... }",
    "4:0 3..5 } else if b { ... } else {",
    "4:0 1..2 if a { ... | 3..5 } else { ... }",
    "1:0 ",
  })
  -- A command of Vim's own that closes or opens by level ('foldlevel'
  -- less or more: `zm`, `zr`, `zM`, `zR`) closes the branches of a chain
  -- at two or three depths, the chain being folds one in another. After
  -- it a chain is all open or on its one line, and no state between: on
  -- its one line as soon as the level closes its first branch.
  local whole = "1..7 if a { ... } else if b { ... } else { ... }"
  check(
    "a chain of three, every fold open, then zm once, twice, three times: all open, then its one line, and that still",
    {
      chain(three, idle("zR"), idle("zm")),
      chain(three, idle("zR"), idle("zm"), idle("zm")),
      chain(three, idle("zR"), idle("zm"), idle("zm"), idle("zm")),
    },
    { "1:0 ", "1:0 " .. whole, "1:0 " .. whole }
  )
  check("the same with the fold lines drawn first, and Vim idle after them", {
    chain(three, own("zR"), own("zm"), still),
    chain(three, own("zR"), own("zm"), still, own("zm"), still),
  }, { "1:0 ", "1:0 " .. whole })
  check("every fold closed, then zr once and twice: its one line, then all open", {
    chain(three, idle("zM"), idle("zr")),
    chain(three, idle("zM"), idle("zr"), idle("zr")),
  }, { "1:0 " .. whole, "1:0 " })
  check("a chain of four: two levels of it with nothing to see, then its one line", {
    chain(four, idle("zR"), idle("zm"), idle("zm")),
    chain(four, idle("zR"), idle("zm"), idle("zm"), idle("zm")),
  }, { "1:0 ", "1:0 1..9 if a { ... } else if b { ... } else if c { ... } else { ... }" })
  local inside = "2..8 if a { ... } else if b { ... } else { ... }"
  check("the chain inside a function: all open, its one line twice, then the function's line", {
    chain(within, idle("zR"), idle("zm")),
    chain(within, idle("zR"), idle("zm"), idle("zm")),
    chain(within, idle("zR"), idle("zm"), idle("zm"), idle("zm")),
    chain(within, idle("zR"), idle("zm"), idle("zm"), idle("zm"), idle("zm")),
  }, { "1:0 ", "1:0 " .. inside, "1:0 " .. inside, "1:0 1..9 fn f() { ... }" })
  -- (a chain's one line that a level closed, opened: every branch is
  -- open, by Vim's key and by the plugin's)
  check("every fold closed by zM, the function opened, then the chain: its one line, then every branch open", {
    chain(within, idle("zM"), 1, idle("zo")),
    chain(within, idle("zM"), 1, idle("zo"), 2, idle("zo")),
    chain(within, idle("zM"), 1, idle("zo"), 2, "za"),
    chain(within, idle("zM"), 1, idle("zo"), 2, idle("za")),
  }, { "1:0 " .. inside, "2:0 ", "2:0 ", "2:0 " })
  -- (`zX` applies the level anew and leaves it as it is)
  check("the level applied anew by zX, the chain's one line opened by hand before: on its one line again", {
    chain(three, idle("zR"), idle("zm"), idle("zm"), 1, idle("zo"), idle("zX")),
  }, { "1:0 " .. whole })
  -- (what is closed by hand is nobody's to open: a branch closed after
  -- the level was changed and before Vim was idle; and the first branch
  -- beside the rest, closed by Vim's own keys with every level open,
  -- found again when the chain's one line is opened)
  check(
    "a branch closed by hand, the level above it: left closed after the level has changed, and when the chain is opened",
    {
      chain(three, idle("zR"), {
        [[
        vim.cmd("setlocal foldlevel=7")
        vim.api.nvim_win_set_cursor(0, { 4, 0 })
        require("crease.ranges").close()
        vim.api.nvim_exec_autocmds("SafeState", {})
      ]],
      }),
      chain(three, idle("zR"), 2, idle("zc"), 4, idle("2zc"), 1, idle("zc"), idle("zo")),
    },
    { "3:0 3..5 } else if b { ... } else {", "1:0 1..2 if a { ... | 3..7 } else if b { ... } else { ... }" }
  )
  -- (a command that is no key is not read: by its fold line, as drawn)
  local function ex(command)
    return { ("vim.cmd('%s') vim.cmd('redraw') vim.wait(60, function() return false end)"):format(command) }
  end
  check("an Ex command of Vim's own, a fold level set: put right as the fold line is drawn", {
    chain(three, 6, ex("6foldclose")),
    chain(three, 1, ex("setlocal foldlevel=0"), ex("1foldopen")),
  }, {
    "6:0 5..7 } else { ... }",
    "1:0 1..2 if a { ... | 3..7 } else if b { ... } else { ... }",
  })
  -- (several at once, as a command that closes by level leaves them: every
  -- one is put right, by either way)
  local twice = { "if a {", "  x", "} else {", "  y", "}", "if b {", "  z", "} else {", "  w", "}", "after" }
  twice.served = { { 0, 1 }, { 2, 3 }, { 5, 6 }, { 7, 8 } }
  check(
    "two chains of two that a level leaves with both branches closed: each on its one line, by keys and by the option set",
    {
      chain(twice, idle("zM"), idle("zr")),
      chain(twice, still, ex("setlocal foldlevel=1"), still),
    },
    {
      "1:0 1..5 if a { ... } else { ... } | 6..10 if b { ... } else { ... }",
      "1:0 1..5 if a { ... } else { ... } | 6..10 if b { ... } else { ... }",
    }
  )
  -- (two that no level left: closed by Ex commands, which no key tells
  -- of, and seen at the idle moment after a fold key that changes nothing.
  -- Read at once: a moment later the second would be put right anyhow.)
  check("what is left of two branches, seen at one idle moment: both are put right", {
    chain(twice, 11, {
      [[
        vim.cmd("4foldclose")
        vim.cmd("9foldclose")
        vim.cmd("normal! zv")
        vim.api.nvim_exec_autocmds("SafeState", {})
      ]],
    }),
  }, { "11:0 3..5 } else { ... } | 8..10 } else { ... }" })
  -- (Vim's own za on an open line closes: the branch it closes beside the
  -- other, closed, is no chain's one line opened)
  check(
    "with every level closed and a chain opened, Vim's own za in each of its branches: both closed, in two fold lines",
    {
      chain(twice, idle("zM"), 1, idle("zo"), 2, idle("za"), 4, idle("za")),
    },
    { "4:0 1..2 if a { ... | 3..5 } else { ... } | 6..10 if b { ... } else { ... }" }
  )
  -- (the fold the plugin's key made of two branches is no fold after a
  -- level command, which puts every fold back to the level: the chain is
  -- as any other, and its one line opens)
  check("two branches closed as one fold by the plugin's key, then the level changed: as any chain", {
    chain(three, idle("zR"), 2, "zc", 4, "zc", idle("zm")),
    chain(three, idle("zR"), 2, "zc", 4, "zc", idle("zm"), idle("zm")),
    chain(three, idle("zR"), 2, "zc", 4, "zc", idle("zM"), 1, idle("zo")),
  }, { "1:0 ", "1:0 " .. whole, "4:0 " }) -- (the cursor at the place it had when the fold closed round it)
  -- (and nothing else of the window is put back to the level for it: a
  -- fold another command opened in the same breath, in a function under
  -- the chain, is open still)
  check("the level changed with such a fold in a chain, and a fold opened elsewhere before Vim was idle: open still", {
    chain(beside, idle("zR"), 2, "zc", 4, "zc", 9, idle("zMzv")),
  }, { "9:0 1..7 if a { ... } else if b { ... } else { ... }" })
  -- (what is closed by hand in the same breath as the level changes, the
  -- level above it: the second branch with the one after it, which is as
  -- deep as the first branch and not a level deeper)
  check("the level changed, and the branches after the first closed by hand before Vim was idle: closed still", {
    chain(three, idle("zR"), {
      [[
        vim.cmd("normal! zm")
        vim.api.nvim_win_set_cursor(0, { 4, 0 })
        vim.cmd("normal! zc")
        vim.api.nvim_exec_autocmds("SafeState", {})
      ]],
    }),
  }, { "3:0 3..7 } else if b { ... } else { ... }" })
  -- (the level applied anew, a fold of two branches there: that fold is
  -- no more, as after a level that changes)
  check(
    "two branches closed as one fold with a level that closes them, then zX: the chain on its one line, which opens",
    {
      chain(three, idle("zR"), idle("zm"), idle("zm"), 1, idle("zo"), 2, "zc", 4, "zc", idle("zX")),
      chain(three, idle("zR"), idle("zm"), idle("zm"), 1, idle("zo"), 2, "zc", 4, "zc", idle("zX"), 1, idle("zo")),
    },
    { "1:0 " .. whole, "1:0 " }
  )
  -- A comment is closed by a key pressed on it and by no fold level. A
  -- command of Vim's own that closes by level closes every fold, as Vim
  -- has it; when Vim is idle after it every comment is open again, in a
  -- closed fold too, but one that was closed before the command.
  local noted = { "// a note", "// of two lines", "fn f() {", "  // inside,", "  // two more", "  x", "}", "after" }
  noted.served = { { 0, 1, "comment" }, { 2, 5 }, { 3, 4, "comment" } }
  local body = "3..7 fn f() { ... }"
  check("every fold closed by zM: the comment is open, the function closed; and typed", {
    chain(noted, idle("zM")),
    chain(noted, "zM"),
  }, { "1:0 " .. body, "1:0 " .. body })
  -- (a level command in the one command of Insert mode's CTRL-O: read as
  -- one typed in Normal mode, so that a comment closed by a key before it
  -- is closed after it, when the typing has ended)
  check(
    "CTRL-O zM in Insert mode: when the typing has ended the comment is open; one closed by a key before is closed",
    {
      chain(noted, 6, "i<C-o>zM<Esc>", { [[vim.api.nvim_exec_autocmds("SafeState", {})]] }),
      chain(noted, 1, "zc", 6, "i<C-o>zM<Esc>", { [[vim.api.nvim_exec_autocmds("SafeState", {})]] }),
    },
    { "3:0 " .. body, "3:0 1..2 // a note ... | " .. body }
  )
  -- (and in a window that is not the current one, by `:windo` or by a
  -- function: its comments are open when Vim is next idle, not only once
  -- it is entered)
  local two_windows = [[
    local function closed(win)
      return vim.api.nvim_win_call(win, function()
        local out, l = {}, 1
        while l <= vim.fn.line("$") do
          local s = vim.fn.foldclosed(l)
          if s ~= -1 then
            out[#out + 1] = s .. ".." .. vim.fn.foldclosedend(l)
            l = vim.fn.foldclosedend(l) + 1
          else
            l = l + 1
          end
        end
        return table.concat(out, " ")
      end)
    end
    local here = vim.api.nvim_get_current_win()
    vim.cmd("split")
    local other = vim.api.nvim_get_current_win()
    vim.api.nvim_exec_autocmds("SafeState", {})
    vim.cmd("wincmd p")
    vim.api.nvim_exec_autocmds("SafeState", {})
    LEVELED
    vim.api.nvim_exec_autocmds("SafeState", {})
    local at_once = closed(other)
    vim.api.nvim_exec_autocmds("SafeState", {})
    vim.cmd("wincmd p")
    vim.api.nvim_exec_autocmds("SafeState", {})
    Seen = { closed(here), at_once, closed(other) }
    vim.cmd("only")
  ]]
  local function elsewhere(leveled, ...)
    local steps = { ... }
    steps[#steps + 1] = { (two_windows:gsub("LEVELED", leveled)) }
    chain(noted, unpack(steps))
    return session.lua("return Seen")
  end
  check(
    "zM in a window that is not the current one: its comments open at the idle moment after, as once it is entered",
    {
      elsewhere('vim.cmd("windo normal! zM") vim.api.nvim_set_current_win(here)'),
      elsewhere('vim.api.nvim_win_call(other, function() vim.cmd("normal! zM") end)'),
      elsewhere('vim.cmd("windo normal! zM") vim.api.nvim_set_current_win(here)', 1, "zc"),
    },
    { { "3..7", "3..7", "3..7" }, { "", "3..7", "3..7" }, { "1..2 3..7", "1..2 3..7", "1..2 3..7" } }
  )
  check("the level set there by an option's command, with no key read; and zM there a second time at the same level", {
    elsewhere('vim.api.nvim_win_call(other, function() vim.cmd("setlocal foldlevel=0") end)'),
    elsewhere(
      'vim.cmd("windo normal! zM") vim.api.nvim_set_current_win(here) vim.api.nvim_exec_autocmds("SafeState", {}) '
        .. 'vim.cmd("windo normal! zM") vim.api.nvim_set_current_win(here)'
    ),
  }, { { "", "3..7", "3..7" }, { "3..7", "3..7", "3..7" } })
  -- (a window there that does not fold the plugin's way is left as it is:
  -- its folds are Vim's own, whatever lines they are of. And what was seen
  -- of a window from elsewhere is forgotten when Vim is idle in it: the
  -- level set there again later is followed again)
  check("there, a window that folds by hand is left as it is; and the level set again once Vim was idle in it", {
    elsewhere('vim.api.nvim_win_call(other, function() vim.cmd("setlocal foldmethod=manual foldlevel=0") end)'),
    elsewhere(
      'local function level(l) vim.api.nvim_win_call(other, function() vim.cmd("setlocal foldlevel=" .. l) end) end '
        .. 'local function idle() vim.api.nvim_exec_autocmds("SafeState", {}) end '
        .. 'level(0) idle() vim.cmd("wincmd p") idle() vim.cmd("setlocal foldlevel=9") idle() vim.cmd("wincmd p") idle() '
        .. "level(0)"
    ),
  }, { { "", "1..2 3..7", "1..2 3..7" }, { "", "3..7", "3..7" } })
  -- (a level key with a count, and one pressed again and again; a window
  -- that nests no fold in another; and a window whose folds are Vim's own,
  -- where nothing is opened after the key)
  check("a counted zm, and zm pressed four times over: no comment is closed", {
    chain(noted, "zR", "3zm"),
    chain(noted, "zR", "zm", "zm", "zm", "zm"),
  }, { "1:0 " .. body, "1:0 " .. body })
  check("with 'foldnestmax' at 1, zM: the comment before the function is open still", {
    chain(noted, { [[vim.cmd("setlocal foldnestmax=1") vim.cmd("normal! zx") vim.cmd("normal! zR")]] }, "zM"),
    session.lua([[vim.cmd("setlocal foldnestmax<") return vim.wo.foldnestmax]]),
  }, { "1:0 " .. body, 20 })
  check("zM in a window in diff mode, and in one that folds by hand: Vim's own, and no fold is opened after it", {
    chain(
      noted,
      { [[vim.cmd("diffthis")]] },
      "zM",
      { [[vim.api.nvim_exec_autocmds("SafeState", {}) vim.cmd("diffoff")]] }
    ),
    chain(noted, {
      [[vim.cmd("setlocal foldmethod=manual") vim.cmd("normal! zE") vim.cmd("1,2fold") vim.cmd("3,7fold") vim.cmd("normal! zR")]],
    }, "zM", { [[vim.api.nvim_exec_autocmds("SafeState", {})]] }),
  }, { "1:0 ", "1:0 1..2 +--  2 lines: a note | 3..7 +--  5 lines: fn f() {" })
  -- (every comment of the window's buffer, those below what it shows too)
  local tall = { "fn f() {", "  x", "}" }
  for n = 1, 60 do
    tall[#tall + 1] = "filler " .. n
  end
  vim.list_extend(tall, { "// a note", "// of two lines", "after" })
  tall.served = { { 0, 2 }, { 63, 64, "comment" } }
  check(
    "a comment far below what the window shows is open after zM as well",
    chain(tall, idle("zM")),
    "1:0 1..3 fn f() { ... }"
  )
  check("then the function opened: the comment inside it is open", {
    chain(noted, idle("zM"), 3, idle("zo")),
  }, { "3:0 " })
  check("zm from every fold open, once and twice: no comment closed either time", {
    chain(noted, idle("zR"), idle("zm")),
    chain(noted, idle("zR"), idle("zm"), idle("zm")),
  }, { "1:0 ", "1:0 " .. body })
  check("zM where the level is 0 already, and the level applied anew by zX: the comments open still", {
    chain(noted, idle("zM"), idle("zM")),
    chain(noted, idle("zM"), idle("zX")),
  }, { "1:0 " .. body, "1:0 " .. body })
  check("a comment closed by a key before zM is closed after it, one inside the function too; zR opens it", {
    chain(noted, 1, "zc", idle("zM")),
    chain(noted, 4, "zc", idle("zM"), 3, idle("zo")),
    chain(noted, 1, "zc", idle("zM"), idle("zR")),
  }, { "1:0 1..2 // a note ... | " .. body, "3:0 4..5 // inside, ...", "1:0 " })
  -- (no key tells of it before it is carried out: what was closed by a
  -- key is not known, and every comment is opened)
  check("a fold level set by an option's command: every comment open, one closed by a key before it too", {
    chain(noted, 1, "zc", { "vim.wo.foldlevel = 0 vim.api.nvim_exec_autocmds('SafeState', {})" }),
  }, { "1:0 " .. body })
  -- (What was closed is noted for the window the key was read in, and
  -- waits for Vim to be idle in that window: a mapping that goes on to
  -- another window, a command over every window.)
  local away = "vim.cmd('normal! zM') vim.cmd('wincmd w') vim.api.nvim_exec_autocmds('SafeState', {})"
  local back = "vim.cmd('wincmd w') vim.api.nvim_exec_autocmds('SafeState', {})"
  check(
    "zM and then another window before Vim is idle: back in the first, a comment closed by a key is closed still, and the others open",
    {
      chain(noted, { "vim.cmd('split')" }, 1, "zc", { away }, { back }),
      chain(noted, { "vim.cmd('split')" }, idle("zM"), { away }, { back }),
    },
    { "1:0 1..2 // a note ... | " .. body, "1:0 " .. body }
  )
  -- (the note is of the first of them, where two are read before Vim is
  -- idle: what the first one closed was not closed before)
  check("two level commands in one breath: no comment the first closed is taken for one closed before", {
    chain(noted, { "vim.cmd('normal! zMzr') vim.api.nvim_exec_autocmds('SafeState', {})" }),
    chain(noted, { "vim.cmd('normal! zMzM') vim.api.nvim_exec_autocmds('SafeState', {})" }),
  }, { "1:0 ", "1:0 " .. body })
  -- (The same with the keys really typed: the note is made as a key is
  -- read, and a typed key is read another way than one a command runs.)
  check("typed: a comment closed by a key before zM is closed after it, one inside the function too", {
    chain(noted, 1, "zc", "zM"),
    chain(noted, 4, "zc", "zM", 3, "zo"),
  }, { "1:0 1..2 // a note ... | " .. body, "3:0 4..5 // inside, ..." })
  check("typed: zM where the level is 0 already, and zX: the comments open still", {
    chain(noted, "zM", "zM"),
    chain(noted, "zM", "zX"),
  }, { "1:0 " .. body, "1:0 " .. body })
  -- (every key that closes or opens by level: after `zr`, and after `zm`
  -- from where the level leaves it be, one closed by a key is closed)
  check("a comment closed by a key in the function, then zM and zr, or zm from every fold open: closed still", {
    chain(noted, 4, "zc", idle("zM"), idle("zr")),
    chain(noted, idle("zR"), 4, "zc", idle("zm")),
  }, { "4:0 4..5 // inside, ...", "4:0 4..5 // inside, ..." })
  -- (what is closed inside a closed fold is noted too: it is not in sight)
  check("a comment closed by a key inside a function closed by one, then zM and the function opened: closed still", {
    chain(noted, 4, "zc", 3, "zc", idle("zM"), 3, idle("zo")),
  }, { "3:0 4..5 // inside, ..." })
  -- (a note is of one buffer's lines: another file come into the window
  -- before Vim is idle is not held to it)
  local other = [[
    vim.fn.writefile(vim.api.nvim_buf_get_lines(0, 0, -1, false), "other.txt")
    vim.cmd("edit other.txt")
    Server.attach(vim.api.nvim_get_current_buf())
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    vim.cmd("normal! zR")
  ]]
  local swapped = "vim.cmd('normal! zM') vim.cmd('buffer other.txt') vim.api.nvim_exec_autocmds('SafeState', {})"
  check(
    "zM read, then another file in the window before Vim is idle: a comment closed by a key in that file is closed still",
    {
      chain(noted, { other }, 1, "zc", { "vim.cmd('buffer served.txt')" }, "j", { swapped }),
    },
    { "1:0 1..2 // a note ..." }
  )
  local imported = { "import a", "import b", "fn f() {", "  x", "}", "after" }
  imported.served = { { 0, 1, "imports" }, { 2, 3 } }
  check("imports are closed by a level as any fold", {
    chain(imported, idle("zM")),
  }, { "1:0 1..2 import ... | 3..5 fn f() { ... }" })
  session.lua("require('crease').setup({ persist = { enabled = false }, level_comments = true })")
  check("with `level_comments` on, a level closes comments as Vim does", {
    chain(noted, idle("zM")),
  }, { "1:0 1..2 // a note ... | " .. body })
  check("with `level_comments` on, in a window that is not the current one too: its comments are left closed", {
    elsewhere('vim.cmd("windo normal! zM") vim.api.nvim_set_current_win(here)'),
  }, { { "1..2 3..7", "1..2 3..7", "1..2 3..7" } })
  session.lua("require('crease').setup({ persist = { enabled = false } })")
  -- (the chain the cursor is in, and no other: one that an Ex command
  -- opened, which no key tells of, has its two fold lines still)
  check("a chain's one line opened by a key, another chain left in two by an Ex command: that one is as it was", {
    chain(twice, idle("zM"), ex("1foldopen"), 6, idle("zo")),
  }, { "6:0 1..2 if a { ... | 3..5 } else { ... }" })
  -- (chains that stand one right under the other, more of them than the
  -- window shows: putting the shown ones right leaves the next one as it
  -- was, closed. The last line of a chain ends it for Vim by a mark, and
  -- closing what has no line of its own must not take that mark away:
  -- Vim would make one fold of the chain and the one under it.)
  local stacked = {}
  stacked.served = {}
  for k = 0, 9 do
    local b = #stacked
    vim.list_extend(stacked, { "if a {", "  x", "} else if b {", "  y", "} else {", "  z", "}" })
    vim.list_extend(stacked.served, { { b, b + 1 }, { b + 2, b + 3 }, { b + 4, b + 5 } })
  end
  local function shut(...)
    local closed = chain(stacked, { "vim.api.nvim_win_set_height(0, 8)" }, ...)
    return { select(2, closed:gsub(" | ", "")) + 1, closed:match("| (29%.%.%d+) ") or closed:match("| (30%.%.%d+) ") }
  end
  check("ten chains one under the other, their branches closed by a level: every one on its one line, shown or not", {
    shut(still, ex("setlocal foldlevel=1"), still),
    shut(idle("zM"), idle("zr")),
  }, { { 10, "29..35" }, { 10, "29..35" } })
  -- (and two that are drawn at once: closed by Ex commands and drawn in
  -- one call, with no key read and no level changed, so that no idle
  -- moment has anything to do with them)
  check("what is left of two branches, drawn at once: both are put right as they are drawn", {
    chain(twice, 11, {
      [[
        vim.cmd("4foldclose")
        vim.cmd("9foldclose")
        vim.cmd("redraw")
        vim.wait(60, function() return false end)
      ]],
    }),
  }, { "11:0 3..5 } else { ... } | 8..10 } else { ... }" })
  -- (what is left of a branch is put right at the idle moment where the
  -- window shows it; one the window does not show is as it was, until
  -- it is drawn. Closed by Ex commands, which no key tells of, with a
  -- fold key that changes nothing after them; read at that idle moment.)
  check(
    "what is left of a branch in the window and of one far under it, at one idle moment: the shown one is put right",
    {
      chain(stacked, { "vim.api.nvim_win_set_height(0, 8)" }, 1, {
        [[
        vim.cmd("6foldclose")
        vim.cmd("55foldclose")
        vim.cmd("normal! zv")
        vim.api.nvim_exec_autocmds("SafeState", {})
      ]],
      }),
    },
    { "1:0 5..7 } else { ... } | 55..56 z ... }" }
  )
  -- (not while text is being typed: neither for a fold line drawn then,
  -- nor at the idle moment, which comes in Insert mode too. It is closed
  -- by an Ex command here, which no key tells of: what was seen as it
  -- was drawn is put right at the first idle moment after the typing.)
  chain(three, {
    [[
      vim.cmd("6foldclose")
      vim.cmd("startinsert")
    ]],
  }, {
    [[
      vim.api.nvim_exec_autocmds("SafeState", {})
      Typing = { vim.api.nvim_get_mode().mode, Closed() }
      vim.cmd("redraw")
      vim.wait(60, function()
        return false
      end)
      Typing[3] = Closed()
      vim.api.nvim_exec_autocmds("SafeState", {})
      Typing[4] = Closed()
    ]],
  })
  check("what is left of a branch, closed and then drawn while text is typed: left as it is until the typing ends", {
    session.lua("return Typing"),
    (function()
      session.typed("<Esc>")
      return session.lua([[
        vim.cmd("redraw")
        vim.wait(60, function()
          return false
        end)
        return Closed()
      ]])
    end)(),
  }, { { "i", "6..7", "6..7", "6..7" }, "5..7" })
  check("beside two branches the plugin's key made one fold of, Vim's own zc in the third: one fold of the chain", {
    chain(three, 2, "zc", 4, "zc", 6, own("zc")),
    chain(three, 2, "zc", 4, "zc", 6, idle("zc")),
    chain(three, 2, "zc", 4, "zc", 6, ex("6foldclose")),
  }, {
    "6:0 1..7 if a { ... } else if b { ... } else { ... }",
    "6:0 1..7 if a { ... } else if b { ... } else { ... }",
    "6:0 1..7 if a { ... } else if b { ... } else { ... }",
  })
  check("Vim's own zc in two branches of four, in a body under its parameters, and by level inside a function", {
    chain(four, 6, idle("zc"), 8, idle("zc")),
    chain({ "fn f(", "  a,", ") -> R {", "  body", "}", "after" }, 4, own("zc")),
    chain(within, own("zM"), 1, own("zo"), 2, own("zo"), still),
    chain(within, idle("zM"), 1, idle("zo"), 2, idle("zo")),
  }, {
    "8:0 5..6 } else if c { ... | 7..9 } else { ... }",
    "4:0 3..5 ) -> R { ... }",
    "2:0 ", -- (a chain's one line that the level closed, opened: every branch)
    "2:0 ",
  })
  check("typed: the two middle branches of four: one fold of the two, the first and the last open", {
    chain(four, 4, "zc", 6, "zc"),
    chain(four, 6, "zc", 4, "zc"),
    chain(four, 2, "zc", 4, "zc", 6, "zc"),
  }, {
    "3:0 3..7 } else if b { ... } else if c { ... } else {",
    "3:0 3..7 } else if b { ... } else if c { ... } else {",
    "1:0 1..7 if a { ... } else if b { ... } else if c { ... } else {",
  })
  check("typed: $ and End on a chain of three closed branches open the last, and leave the first two one fold", {
    chain(three, 2, "zc", 4, "zc", 6, "zc", "$"),
    chain(three, 2, "zc", 4, "zc", 6, "zc", "<End>"),
  }, {
    "6:2 1..5 if a { ... } else if b { ... } else {",
    "6:2 1..5 if a { ... } else if b { ... } else {",
  })
  -- (what closes a fold is the end of what it hides, in whatever colour
  -- it is drawn: `$` and End on a line that ends in it open the fold, on
  -- a word that closes as on a bracket)
  local function ends(filetype, lines, key)
    session.typed("<Esc>")
    session.lua("Served(...)", lines, { { 0, 2 } })
    session.lua("vim.bo.filetype = ...", filetype)
    session.lua("vim.api.nvim_win_set_cursor(0, { 1, 0 })")
    session.typed("zc")
    local closed = session.lua("return Closed() .. ' ' .. vim.trim(vim.fn.foldtextresult(1))")
    session.typed(key)
    local c = session.lua("return vim.api.nvim_win_get_cursor(0)")
    return ("%s, then %d:%d [%s]"):format(closed, c[1], c[2], session.lua("return Closed()"))
  end
  check("typed: $ and End on a fold line that ends in a word or a tag that closes open the fold, as on a bracket", {
    ends("lua", { "function f()", "  x()", "end", "y()" }, "$"),
    ends("lua", { "function f()", "  x()", "end", "y()" }, "<End>"),
    ends("c", { "void f() {", "  x();", "}", "y();" }, "$"),
    ends("html", { "<a>", "  x", "</a>", "y" }, "$"), -- (and on a closing tag)
    ends("html", { "<a>", "  x", "</a>", "y" }, "<End>"),
  }, {
    "1..3 function f() ... end, then 2:2 []",
    "1..3 function f() ... end, then 2:2 []",
    "1..3 void f() { ... }, then 2:2 []",
    "1..3 <a> ... </a>, then 2:2 []",
    "1..3 <a> ... </a>, then 2:2 []",
  })
  check("typed: on the fold's first line the caret stays on the cursor's character, in the indentation too", {
    from(two, all, 4, 2, "zc"),
    from(two, all, 4, 0, "zc"),
    from(tabbed, { { 1, 3 } }, 2, 0, "zc"),
  }, { "4:2 [4..5]", "4:0 [4..5]", "2:0 [2..4]" })
  check("typed: and from the first that is no blank zo comes back to the hidden line all the same", {
    from(two, all, 5, 6, "zc", "zo"),
    from(two, all, 5, 6, "zC", "3zo"),
    from(tabbed, { { 1, 3 } }, 3, 2, "zc", "zo"),
  }, { "5:6 []", "5:6 []", "3:2 []" })
  check("typed: opened again by a fold key, the cursor is where it was when the fold closed around it, as Vim's", {
    place("zc", "zo"),
    place("zc", "zc", "zo"),
    place("zc", "zc", "zo", "zo"),
    place("zC", "zo"),
    place("zC", "2zo"),
    place("zC", "zO"),
    place("zc", "zv"),
    place("zC", "zv"),
    place("zc", "zR"),
    place("za", "za"),
    place("zA", "zA"),
    place("2zc", "zo"),
    place("zc", "zz", "zo"),
    place("zc", "zo", "j"),
    place("zC", "zo", "zo"),
    place("zC", "zo", "zo", "zo"),
    place("zC", "zo", "zc", "2zo"),
  }, {
    "4:6 heading 10 []",
    "4:6 heading 10 [4..5]",
    "4:6 heading 10 []",
    -- (one level of three opened: the cursor is in a closed fold still,
    -- and the caret is on that fold's line; Vim's cursor is hidden at 4:6)
    "3:4 heading 10 [3..6]",
    "4:6 heading 10 [4..5]",
    "4:6 heading 10 []",
    "4:6 heading 10 []",
    "4:6 heading 10 []",
    ("4:6 heading %d []"):format(as_vims("zc", "zR")),
    "4:6 heading 10 []",
    "4:6 heading 10 []",
    "4:6 heading 10 [4..5]",
    "4:6 heading 10 []",
    "5:7 heading 10 []",
    "4:6 heading 10 [4..5]",
    "4:6 heading 10 []",
    "4:6 heading 10 [4..5]",
  })
  -- (zn and zi switch folding off, zx and zX put the folds as 'foldlevel'
  -- has them: the cursor is to be at its place for each)
  check("typed: the other keys of Vim's that open at the cursor act from the place too, as Vim's", {
    place("zC", "zn"),
    place("zC", "zi"),
    place("zC", "zx"),
    place("zC", "zX"),
    place("zC", "zn", "zN", "zo"),
  }, {
    ("4:6 heading %d [off ]"):format(as_vims("zC", "zn")),
    ("4:6 heading %d [off ]"):format(as_vims("zC", "zi")),
    ("4:6 heading %d []"):format(as_vims("zC", "zx")),
    ("4:6 heading %d []"):format(as_vims("zC", "zX")),
    ("4:6 heading %d [3..6]"):format(as_vims("zC", "zn", "zN", "zo")),
  })
  -- Left and come back to, the fold is one the cursor arrived on: the
  -- place is gone, as Vim's is. (The line, the column and the folds are
  -- Vim's: the cursor goes on from the column it was heading for.)
  check("typed: the cursor gone from the fold and back, the place is no more, as Vim's", {
    place("zC", "k", "j", "zo"),
    place("zc", "zc", "k", "j", "zo"),
    place("zc", "zc", "j", "k", "zo", "zo"),
    place("zc", "j", "k", "zo"),
  }, {
    "2:2 heading 10 [3..6]",
    "3:4 heading 10 [4..5]",
    "3:4 heading 10 [4..5]",
    "4:6 heading 10 []",
  })
  -- (what may have moved the place: its own line changed, or the
  -- buffer longer or shorter)
  check("typed: the place's line changed, or a line added, between the two keys: the place is not gone back to", {
    place("zC", ":call setline(4, '      other')<CR>", "zo"),
    place("zC", ":call append('$', 'more')<CR>", "zo"),
  }, { "2:2 heading 10 [3..6]", "2:2 heading 10 [3..6]" })
  check("typed: a write between the two keys changes no text, and the place is kept, as Vim's", {
    place("zc", "zc", ":setlocal modified|silent write<CR>", "zo"),
  }, { "4:6 heading 10 [4..5]" })
  -- a place is given back only into the closed fold it lies in (the
  -- line, the column and the folds are Vim's)
  check("typed: another closed fold come to by a key that is no fold command is opened where the cursor is", {
    place("11G", "zc", "4G", "zc", "zo", "11G", "zo"),
    place("11G", "zc", "zc", "4G", "zC", ":normal zojjjj<CR>", "zo"),
  }, { "11:4 heading 10 []", "10:2 heading 10 [3..6 11..12]" })
  -- the fold command by itself, called and not typed
  session.typed("<Esc>")
  session.lua("Served(...)", two, { { 1, 6 }, { 2, 5 }, { 3, 4 }, { 9, 12 }, { 10, 11 } })
  session.lua("vim.fn.winrestview({ lnum = 5, col = 6, curswant = 9 })")
  session.lua([[require("crease.ranges").toggle()]])
  local called = { session.lua("return vim.api.nvim_win_get_cursor(0)"), session.lua("return Closed()") }
  session.lua([[require("crease.ranges").toggle()]])
  check("the toggle called by itself gives the fold its caret, and called again goes back to the place", {
    called,
    { session.lua("return vim.api.nvim_win_get_cursor(0)"), session.lua("return Closed()") },
  }, { { { 4, 6 }, "4..5" }, { { 5, 6 }, "" } })
  check("typed: with the caret moved in between, or the text changed, the place is the caret's", {
    place("zC", "h", "zo"),
    -- (a step into the dots is a move as well: the fold it opens is
    -- opened where the caret is, and the next key acts there too)
    place("zC", "l", "zo"),
    place("zC", "_", "l", "zo"),
    place("zC", "x", "zo"),
    -- (an edit that leaves the caret on its cell: a character replaced)
    place("zC", "rQ", "zo"),
  }, {
    "2:1 heading 2 [3..6]",
    "3:4 heading 5 [4..5]",
    "3:4 heading 5 [4..5]",
    "2:1 heading 2 [3..6]",
    "2:2 heading 3 [3..6]",
  })
  -- (a tab is as many cells as it is wide, all standing for the one
  -- character: the caret moved along it has moved, though the cursor has
  -- not. The cursor on the tab of the fold's own first line keeps the
  -- caret there; where the cursor heads for tells the two apart.)
  local function tab(...)
    session.typed("<Esc>")
    session.lua(
      "Served(...)",
      { "a", "\tb", "\t\tc", "\t\t\td", "\t\t\td2", "\t\tc2", "\tb2", "a2" },
      { { 1, 6 }, { 2, 5 }, { 3, 4 } }
    )
    session.lua("vim.fn.winrestview({ lnum = 2, col = 0, curswant = 5 })")
    for _, keys in ipairs({ ... }) do
      session.typed(keys)
    end
    local c = session.lua("return vim.fn.getcurpos()")
    return ("%d:%d heading %d [%s]"):format(c[2], c[3] - 1, c[5], session.lua("return Closed()"))
  end
  check("typed: the caret moved from one cell of a tab to the next has moved: the place is the caret's", {
    tab("zc", "zo"),
    tab("zc", "h", "zo"),
  }, { "2:0 heading 6 []", "2:0 heading 7 []" })
  -- (a key of the user's own, mapped by hand to the function: the same)
  session.typed("<Esc>")
  session.lua("Served(...)", nested, { { 1, 6 }, { 2, 5 }, { 3, 4 } })
  session.lua([[
    vim.keymap.set("n", ",d", function()
      require("crease.ranges").toggle()
      require("crease.caret").refresh()
    end)
    vim.fn.winrestview({ lnum = 5, col = 6, curswant = 9 })
  ]])
  session.typed(",d")
  local folded = { session.lua("return vim.api.nvim_win_get_cursor(0)"), session.lua("return Closed()") }
  session.typed(",d")
  check("typed: a key mapped by hand to the toggle keeps the place as the plugin's own keys do", {
    folded,
    { session.lua("return vim.api.nvim_win_get_cursor(0)"), session.lua("return Closed()") },
  }, { { { 4, 6 }, "4..5" }, { { 5, 6 }, "" } })
  session.lua([[vim.keymap.del("n", ",d")]])
  -- (a fold opened by something that is no key: the place is not gone back to)
  session.typed("<Esc>")
  session.lua("Served(...)", nested, { { 1, 6 }, { 2, 5 }, { 3, 4 } })
  session.lua("vim.fn.winrestview({ lnum = 4, col = 6, curswant = 9 })")
  session.typed("zC")
  session.lua("vim.cmd('foldopen!')")
  session.typed("zc")
  -- (Vim, its cursor hidden at the place, opens every level there and
  -- closes 4..5: an Ex command is no key, and acts where the caret is)
  check("typed: a fold opened by an Ex command, then zc: the region at the caret, where Vim's is at the place", {
    session.lua("return vim.api.nvim_win_get_cursor(0)"),
    session.lua("return Closed()"),
  }, { { 2, 2 }, "2..7" })
  session.lua([[require("crease").setup({ search = { visit = false } })]])
  local unvisited = place("zC", "2zo")
  session.lua([[require("crease").setup({ keys = false })]])
  check("typed: so it is with the search's visit off; and with no key mapped the keys are Vim's, which keeps it", {
    unvisited,
    place("zC", "2zo"),
  }, { "4:6 heading 10 [4..5]", "4:6 heading 10 [4..5]" })
  session.lua([[require("crease").setup()]])

  -- The column the cursor heads for, after a fold has closed around it:
  -- `j` and `k` go on from there as Vim's own do, wherever the caret was
  -- drawn. Against Vim itself, in a Neovim where the plugin is not set
  -- up and the same lines are folded by hand.
  local vims = lib.child({ init = "vim.o.shiftwidth = 2\n" })
  vims.lua(
    [[
      vim.fn.writefile(..., "by_hand.txt")
      vim.cmd.edit("by_hand.txt")
      vim.cmd("setlocal foldmethod=manual")
      vim.cmd("4,5fold | 3,6fold | 2,7fold | 11,12fold | 10,13fold")
      vim.cmd("normal! zR")
    ]],
    two
  )
  local from = "{ lnum = 4, col = 6, curswant = 9 }"
  local function went(child, ...)
    child.typed("<Esc>")
    if child == session then
      session.lua("Served(...)", two, { { 1, 6 }, { 2, 5 }, { 3, 4 }, { 9, 12 }, { 10, 11 } })
    else
      child.lua("vim.cmd('normal! zR')")
    end
    child.lua("vim.fn.winrestview(" .. from .. ")")
    for _, keys in ipairs({ ... }) do
      child.typed(keys)
    end
    local c = child.lua("return vim.fn.getcurpos()")
    return ("%d:%d heading %d"):format(c[2], c[3] - 1, c[5])
  end
  local ways =
    { { "zc", "j" }, { "zc", "k" }, { "zc", "zc", "j" }, { "zc", "zc", "k" }, { "zC", "j" }, { "zC", "k", "j" } }
  local ours, theirs = {}, {}
  for index, keys in ipairs(ways) do
    ours[index], theirs[index] = went(session, unpack(keys)), went(vims, unpack(keys))
  end
  check(
    "typed: after a fold closed around the cursor, j and k go on from the column it was heading for, as Vim's",
    ours,
    theirs
  )
  -- After `$` the column headed for is the line's end, however long the
  -- line: a j or k that lands on a closed fold, and one that goes on
  -- from it, head there still.
  local ends = { { "zc", "gg", "$", "3j", "j" }, { "zc", "G", "$", "9k", "k" }, { "zc", "gg", "$", "3j", "2j" } }
  ours, theirs = {}, {}
  for index, keys in ipairs(ends) do
    ours[index], theirs[index] = went(session, unpack(keys)), went(vims, unpack(keys))
  end
  check("typed: after $, j and k onto a closed fold and on from it head for the line's end, as Vim's", ours, theirs)
  -- From a line's first column the cursor heads for the column the fold
  -- line begins in: gone from the fold and back, the caret is on the very
  -- cell the fold key left it on, and the place is gone all the same.
  from = "{ lnum = 4, col = 0, curswant = 0 }"
  local back = { { "zC", "k", "j", "zo" }, { "zc", "zc", "k", "j", "zo" }, { "zC", "j", "k", "zo", "zo" } }
  ours, theirs = {}, {}
  for index, keys in ipairs(back) do
    ours[index], theirs[index] = went(session, unpack(keys)), went(vims, unpack(keys))
  end
  check("typed: from a line's first column, gone from the fold and back, the place is no more, as Vim's", ours, theirs)
  vims.stop()
  session.stop()
end)
