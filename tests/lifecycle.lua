-- A buffer's life with a server that folds, staged on the stand-in server:
-- attach, the first answer, edits and the answers that follow or come too
-- late, answers that are empty, null, errors or nonsense, a second server,
-- reload, detach, and Neovims started with the server there before the
-- plugin or the plugin before the server.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local ranges = require("crease.ranges")
  local folds = require("crease.window.folds")
  require("crease").setup()
  local rebuilt = {}
  vim.api.nvim_create_autocmd("User", {
    pattern = "CreaseRebuilt",
    callback = function(ev)
      rebuilt[#rebuilt + 1] = ev.data.buf
    end,
  })
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local text = { "fn a() {", "  x", "}", "", "fn b() {", "  if y {", "    z", "  }", "}" }

  --- What a server would send for `text` with `above` lines added on top:
  --- 0-based rows, each range a line short of its closer. `which` names the
  --- ranges: "a" (the first function), "b" (the second), "i" (its `if`).
  local function sends(which, above)
    local rows = { a = { 0, 1 }, b = { 4, 7 }, i = { 5, 6 } }
    local out = {}
    for name in which:gmatch(".") do
      out[#out + 1] = { rows[name][1] + (above or 0), rows[name][2] + (above or 0) }
    end
    return standin.ranges(out)
  end
  --- And what the plugin should make of that: 1-based, through the closers.
  local function makes(which, above)
    local lines = { a = { 1, 3 }, b = { 5, 9 }, i = { 6, 8 } }
    local out = {}
    for name in which:gmatch(".") do
      out[#out + 1] = (lines[name][1] + (above or 0)) .. ".." .. (lines[name][2] + (above or 0))
    end
    return table.concat(out, " ")
  end
  local function open(name, lines)
    vim.cmd("silent only")
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/" .. name))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines or text)
    vim.cmd("silent write")
    vim.bo.shiftwidth = 2
    vim.cmd("normal! zx")
    vim.cmd("normal! zR")
    return vim.api.nvim_get_current_buf()
  end
  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local function known(buf) -- what the plugin holds for a buffer
    return ranges.has(buf or 0) and spans(ranges.ranges(buf or 0)) or "none"
  end
  local function settle()
    t.wait(30)
  end
  --- Add a line on top of the buffer and wait until the server has been
  --- asked about it.
  local function edit(server, buf)
    local asked = #server.asked()
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// above" })
    vim.wait(2000, function()
      return #server.asked() > asked
    end, 5)
    settle()
  end
  local function stop(server)
    local client = vim.lsp.get_client_by_id(server.client_id)
    if client then
      client:stop()
      vim.wait(2000, function()
        return vim.lsp.get_client_by_id(server.client_id) == nil
      end, 5)
    end
    settle()
  end

  -- attach, and the first answer ---------------------------------------------------

  local buf = open("first.txt")
  check("before any server, the buffer has no server folds", known(), "none")
  -- its indentation gives it a fold over the same lines as the server's
  -- `if` block; closed now, it should still be closed afterwards
  check("a fold from the indentation, closed before the server is there", folds.close_exact(6, 8), true)
  local server = standin.new()
  server.ranges = sends("abi")
  server.held = true
  server.attach(buf)
  server.release(1) -- the answer to `initialize`
  vim.wait(2000, function()
    return server.waiting > 0
  end, 5)
  settle()
  check("the server is asked for its ranges as it attaches", #server.asked() >= 1, true)
  check("until it answers the buffer has no server folds", { known(), rebuilt }, { "none", {} })
  server.release()
  settle()
  server.release() -- and whatever was asked meanwhile
  settle()
  check("its answer becomes the buffer's folds, each through its closer", known(), makes("abi"))
  check("the rebuild is announced, once", rebuilt, { buf })
  check("a fold closed before the first answer is closed after it", spans(folds.closed(0)), "6..8")
  vim.cmd("normal! zR")
  server.held = false

  -- an edit, and the answer to it -----------------------------------------------------

  server.ranges = sends("ab", 1) -- what the server makes of the new text: no `if` any more
  edit(server, buf)
  check("after an edit the server's new answer replaces the old", known(), makes("ab", 1))
  check("a later answer is no rebuild to announce", #rebuilt, 1)

  -- answers that come too late ---------------------------------------------------------

  server.held = true
  server.ranges = sends("a", 2) -- the answer to the first of two edits
  edit(server, buf)
  check("with the answer held, the folds have only moved with the text", known(), makes("ab", 2))
  server.ranges = sends("b", 3) -- and to the second
  edit(server, buf)
  check("answers are waiting for both edits", server.waiting >= 2, true)
  server.release(server.waiting - 1)
  settle()
  check("an answer for a text that has changed since is not used", known(), makes("ab", 3))
  server.release()
  settle()
  check("the answer for the text as it stands is", known(), makes("b", 3))
  -- the other way round: the newer answer first, then the older
  server.ranges = sends("ab", 4)
  edit(server, buf)
  server.ranges = sends("a", 5)
  edit(server, buf)
  server.release_newest()
  settle()
  check("a newer answer that arrives first is used", known(), makes("a", 5))
  server.release()
  settle()
  check("and the older one arriving after it changes nothing", known(), makes("a", 5))
  server.held = false

  -- answers that are no ranges -----------------------------------------------------------

  -- (a server that has no answer yet is asked again: twice here, soon)
  local again = require("crease.ranges.server").again
  require("crease.ranges.server").again = { 5, 5 }
  local before = #server.asked()
  server.error = { code = -32801, message = "content modified" }
  edit(server, buf)
  t.wait(100)
  check("an error for an answer leaves the folds there are, moved with the text", known(), makes("a", 6))
  check("a server busy with a change is asked again, so often and no more", #server.asked() - before, 3)
  before = #server.asked()
  server.error = { code = -32603, message = "internal error" }
  edit(server, buf)
  t.wait(100)
  check("one that is broken is not asked again", { known(), #server.asked() - before }, { makes("a", 7), 1 })
  server.error = nil
  -- null is no answer yet: rust-analyzer says it of a file opened while it
  -- loads its workspace, and has the folds a moment later
  require("crease.ranges.server").again = { 80 }
  server.ranges = vim.NIL
  edit(server, buf)
  check("a null answer is no answer yet: the folds there are stay", known(), makes("a", 8))
  server.ranges = sends("a", 8)
  t.wait(200)
  check("the server is asked again, and its folds are there with no change to the text", {
    known(),
    vim.fn.foldlevel(9),
  }, { makes("a", 8), 1 })
  require("crease.ranges.server").again = { 5, 5 }
  before = #server.asked()
  server.ranges = vim.NIL
  edit(server, buf)
  t.wait(100)
  -- the server has nothing to fold any more: the buffer is not left
  -- without folds, the other sources have it again (line 14 is indented)
  local function innermost() -- Vim's fold level of the most indented line
    for number, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if line == "    z" then
        return vim.fn.foldlevel(number)
      end
    end
  end
  check("a server that goes on answering null is taken at its word: the other sources fold the buffer", {
    known(),
    innermost(),
    #server.asked() - before,
  }, { "none", 2, 3 })
  require("crease.ranges.server").again = again
  server.ranges = sends("a", 10)
  edit(server, buf)
  check("ranges again", { known(), vim.fn.foldlevel(11), innermost() }, { makes("a", 10), 1, 0 })
  -- A retry is waiting when the text changes, and the server has no answer
  -- for the new text either: it is asked again about that one too. (The
  -- retry that was waiting is for a text that is gone, and asks nothing.)
  require("crease.ranges.server").again = { 500 }
  server.ranges = vim.NIL
  edit(server, buf) -- no answer: to be asked again in half a second
  edit(server, buf) -- before that, another text, and no answer for it either
  server.ranges = sends("ab", 12)
  before = #server.asked()
  t.wait(900)
  check(
    "no answer for a text, nor for the one it became while the server was to be asked again: asked again about that",
    {
      known(),
      #server.asked() - before,
    },
    { makes("ab", 12), 1 }
  )
  require("crease.ranges.server").again = again
  server.ranges = {}
  edit(server, buf)
  check("an empty answer is an answer too", { known(), innermost() }, { "none", 2 })
  stop(server)

  -- written while an answer is on its way: the text is the same, and the
  -- answer is for it
  buf = open("written.txt")
  local slow = standin.new()
  slow.ranges = sends("a")
  slow.attach(buf)
  settle()
  slow.held = true
  slow.ranges = sends("ab", 1)
  edit(slow, buf)
  vim.cmd("silent write")
  slow.release()
  settle()
  check("an answer is used though the file was written while it was on its way", known(), makes("ab", 1))
  slow.held = false
  stop(slow)

  -- an empty first answer: whatever folded the buffer before goes on doing it
  buf = open("empty.txt")
  local quiet = standin.new()
  quiet.attach(buf)
  settle()
  check("a server with nothing to say at first leaves the buffer to the other sources", known(), "none")
  check("which still fold it", vim.fn.foldlevel(7) > 0, true)
  quiet.ranges = sends("a", 1)
  edit(quiet, buf)
  check("until it has something to say", known(), makes("a", 1))
  stop(quiet)
  -- no answer at first: a server still loading says null of a file as it
  -- is opened. It is asked twice then (as it attaches, and when it has been
  -- told of the file), and again once for the two, not once for each
  buf = open("loading.txt")
  local loading = standin.new()
  loading.ranges = vim.NIL
  require("crease.ranges.server").again = { 400, 400 }
  loading.attach(buf)
  vim.wait(2000, function()
    return #loading.asked() >= 2
  end, 5)
  settle()
  check("a server with no answer yet for a file just opened: asked twice, and the buffer is not its", {
    known(),
    #loading.asked(),
  }, { "none", 2 })
  loading.ranges = sends("abi")
  t.wait(800)
  check("it is asked again once for the two, and its folds come with no change to the text", {
    known(),
    #loading.asked(),
  }, { makes("abi"), 3 })
  require("crease.ranges.server").again = again
  stop(loading)
  buf = open("failing.txt")
  local failing = standin.new()
  failing.error = { code = -32603, message = "internal error" }
  failing.attach(buf)
  settle()
  check("a server that fails at first leaves the buffer to the other sources too", known(), "none")
  stop(failing)

  -- nonsense for an answer ----------------------------------------------------------------

  buf = open("nonsense.txt")
  local careless = standin.new()
  careless.ranges = {
    { startLine = 0, endLine = 1 },
    { startLine = 4, endLine = 400 }, -- past the last line
    { startLine = 300, endLine = 310 }, -- nowhere in the buffer
    { startLine = 2 }, -- no end
    { endLine = 3 }, -- no start
    { startLine = "5", endLine = "6" }, -- not numbers
    { startLine = 7, endLine = 5 }, -- backwards
    { startLine = 4.5, endLine = 7 }, -- between two lines
    { startLine = 0, endLine = 1.5 },
    { startLine = -1, endLine = 2 }, -- before the first line
    "a string",
    7,
    { startLine = 5, endLine = 6, kind = 7 }, -- a kind that is no name
  }
  careless.attach(buf)
  settle()
  check("what can be used of a careless answer is used: a range past the end stops at the end", known(), makes("abi"))
  check("a kind that is not a name is no kind", ranges.kind(0, 6, 8), nil)
  careless.ranges = "no list at all"
  edit(careless, buf)
  check("an answer that is no list is an answer with no ranges", known(), "none")
  stop(careless)

  -- a second server ---------------------------------------------------------------------------

  buf = open("two.txt")
  local one, two = standin.new(), standin.new()
  one.ranges = sends("a")
  two.ranges = sends("bi")
  one.attach(buf)
  two.attach(buf)
  settle()
  check("two servers' ranges are one set of folds", known(), makes("abi"))
  -- each server's answer stands until that server gives another
  folds.close_exact(1, 3)
  two.error = { code = -32801, message = "content modified" }
  one.ranges = sends("a", 1)
  local two_asked = #two.asked()
  edit(one, buf)
  vim.wait(2000, function()
    return #two.asked() > two_asked
  end, 5)
  settle()
  check("one server answers and the other fails: the failing one's folds stay, moved with the text", {
    known(),
    spans(folds.closed(0)),
  }, { makes("abi", 1), "2..4" })
  two.error = nil
  two.held = true
  two.ranges = sends("bi", 2)
  one.ranges = sends("a", 2)
  edit(one, buf)
  check("one server answers while the other takes its time: its answer is used at once", {
    known(),
    two.waiting > 0,
  }, { makes("abi", 2), true })
  two.release()
  settle()
  check("and the other's when it comes", known(), makes("abi", 2))
  two.held = false
  two.ranges = sends("b", 3)
  one.ranges = sends("a", 3)
  two_asked = #two.asked()
  edit(one, buf)
  vim.wait(2000, function()
    return #two.asked() > two_asked
  end, 5)
  settle()
  check("each server's new answer replaces its own old one", known(), makes("ab", 3))
  vim.cmd("normal! zR")
  one.ranges = sends("a")
  two.ranges = sends("bi")
  vim.api.nvim_buf_set_lines(buf, 0, 3, false, {})
  vim.wait(2000, function()
    return known() == makes("abi")
  end, 5)
  local asked = #one.asked()
  stop(two)
  check("with one of them gone the folds are the other's alone, and it need not be asked", {
    known(),
    #one.asked() - asked,
  }, { makes("a"), 0 })
  -- a server that does not fold comes and goes: nothing to ask anyone
  asked = #one.asked()
  local mute = standin.new()
  mute.capabilities.foldingRangeProvider = nil
  mute.attach(buf)
  settle()
  stop(mute)
  check("a server that does not fold changes nothing by coming or going, and nobody is asked", {
    known(),
    #mute.asked(),
    #one.asked() - asked,
  }, { makes("a"), 0, 0 })
  -- the last server that folds goes, one that does not stays
  local bystander = standin.new()
  bystander.capabilities.foldingRangeProvider = nil
  bystander.attach(buf)
  settle()
  stop(one)
  check("with the last one that folds gone it has none, whoever else stays", known(), "none")
  check("and the other sources fold it again", vim.fn.foldlevel(8) > 0, true)
  stop(bystander)

  -- a buffer wiped with an answer on its way --------------------------------------------------

  buf = open("wiped.txt")
  local loyal = standin.new()
  loyal.ranges = sends("abi")
  loyal.attach(buf)
  settle()
  loyal.held = true
  edit(loyal, buf)
  vim.cmd("bwipeout!")
  loyal.release()
  settle()
  check("a buffer wiped while an answer was on its way is simply gone", ranges.has(buf), false)
  stop(loyal)

  -- a file read again: Neovim takes its servers away and gives them back ---------------------

  vim.filetype.add({ extension = { sfx = "standinft" } })
  local again = standin.new()
  again.ranges = sends("abi")
  again.enable({ "standinft" })
  buf = open("reload.sfx")
  vim.wait(2000, function()
    return ranges.has(0)
  end, 5)
  check("a server named for a filetype folds a file of it", known(), makes("abi"))
  rebuilt = {}
  again.held = true
  vim.fn.writefile({ "fn c() {", "  w", "}" }, dir .. "/reload.sfx")
  vim.cmd("silent edit!")
  vim.wait(2000, function()
    return again.waiting > 0
  end, 5)
  settle()
  check("a file read again has no server folds until its server is back and has answered", known(), "none")
  again.ranges = sends("a")
  again.release()
  vim.wait(2000, function()
    again.release()
    return ranges.has(0)
  end, 10)
  check("and then the folds of what was read", known(), makes("a"))
  check("which is a rebuild, and announced", rebuilt, { buf })
  again.held = false
  settle()

  -- changed on disk and read again by Neovim itself: the buffer stays, its
  -- server stays, and Vim keeps its closed folds
  check("a fold closed by hand", folds.close_exact(1, 3), true)
  rebuilt = {}
  local before_disk = { asked = #again.asked() }
  again.held = true
  again.ranges = sends("a", 1)
  vim.fn.writefile({ "// new on disk", "fn c() {", "  w", "}" }, dir .. "/reload.sfx")
  vim.cmd("silent checktime")
  vim.wait(2000, function()
    return #again.asked() > before_disk.asked
  end, 5)
  settle()
  check("a file changed on disk is read again, and the server asked about it", {
    vim.api.nvim_buf_line_count(0),
    #again.asked() - before_disk.asked,
    known(),
  }, { 4, 1, "none" })
  again.release()
  settle()
  check("its answer is the buffer's folds, announced as a rebuild", { known(), rebuilt }, { makes("a", 1), { buf } })
  -- Stock Vim keeps a closed fold through this, by its place. Here the
  -- fold is gone while the server is being asked (the lines fold by
  -- indentation for that moment, and the fold is not one of those), and
  -- is closed again in the server's answer, where it is now.
  check("a fold closed by hand is closed again after the file changed on disk", spans(folds.closed(0)), "2..4")
  vim.cmd("normal! zR")

  -- an answer asked for before the file was read again is for the old text
  again.ranges = sends("abi") -- nonsense for this file, and held
  edit(again, buf)
  vim.cmd("silent write")
  local old_answers = again.waiting
  again.ranges = sends("a", 2)
  local asked_again = #again.asked()
  vim.fn.writefile({ "// newer", "// new on disk", "fn c() {", "  w", "}" }, dir .. "/reload.sfx")
  vim.cmd("silent checktime")
  vim.wait(2000, function()
    return #again.asked() > asked_again
  end, 5)
  settle()
  again.release(old_answers)
  settle()
  -- (its one fold stands where it stood in what was read, and is kept
  -- until the server has answered for that)
  check("an answer asked for before the file was read again is not used for what was read", {
    old_answers > 0,
    vim.api.nvim_buf_line_count(0),
    known(),
  }, { true, 5, "3..5" })
  again.release()
  settle()
  check("the one asked for after it is", known(), makes("a", 2))
  -- the same where the fold is not where it was in what is read: there
  -- are no folds of the server's until it has answered for that
  again.ranges = sends("abi")
  edit(again, buf)
  vim.cmd("silent write")
  old_answers = again.waiting
  again.ranges = sends("a", 4)
  asked_again = #again.asked()
  vim.fn.writefile({ "// 1", "// 2", "// 3", "// 4", "fn c() {", "  w", "}" }, dir .. "/reload.sfx")
  vim.cmd("silent checktime")
  vim.wait(2000, function()
    return #again.asked() > asked_again
  end, 5)
  settle()
  again.release(old_answers)
  settle()
  check("an answer asked for before a file was read again with its fold moved is not used either", {
    old_answers > 0,
    vim.api.nvim_buf_line_count(0),
    known(),
  }, { true, 7, "none" })
  again.release()
  settle()
  check("the one asked for after it is", known(), makes("a", 4))
  again.held = false
  -- (and the file as it was, for what follows)
  again.ranges = sends("a", 2)
  asked_again = #again.asked()
  vim.fn.writefile({ "// newer", "// new on disk", "fn c() {", "  w", "}" }, dir .. "/reload.sfx")
  vim.cmd("silent checktime")
  vim.wait(2000, function()
    return #again.asked() > asked_again and known() == makes("a", 2)
  end, 5)
  settle()

  -- a second server on the buffer: what it said of the old text is not
  -- kept for the new one either
  local extra = standin.new()
  extra.ranges = standin.ranges({ { 0, 1 } })
  extra.attach(buf)
  settle()
  check("(two servers on the file)", known(), "1..2 3..5")
  extra.held = true
  asked_again = #again.asked()
  vim.fn.writefile({ "fn d() {", "  v", "}", "", "tail", "tail" }, dir .. "/reload.sfx")
  again.ranges = sends("a")
  vim.cmd("silent checktime")
  vim.wait(2000, function()
    return #again.asked() > asked_again
  end, 5)
  settle()
  check("read again with one server answering: the other's old answer is not mixed in", {
    vim.api.nvim_buf_line_count(0),
    known(),
  }, { 6, makes("a") })
  extra.held = false
  stop(extra)
  vim.lsp.enable(again.name, false)
  -- (Neovim 0.11.0 leaves a server's clients running when it is switched
  -- off; later ones stop them)
  for _, client in ipairs(vim.lsp.get_clients({ name = again.name })) do
    client:stop()
  end
  vim.wait(2000, function()
    return #vim.lsp.get_clients({ name = again.name }) == 0
  end, 5)
  stop(again)

  -- an answer from a server that has been taken off the buffer since
  buf = open("detached.txt")
  local staying, leaving = standin.new(), standin.new()
  staying.ranges = sends("bi")
  leaving.ranges = sends("a")
  staying.attach(buf)
  leaving.attach(buf)
  settle()
  leaving.held = true
  leaving.ranges = sends("a", 1)
  staying.ranges = sends("bi", 1)
  edit(staying, buf)
  vim.wait(2000, function()
    return leaving.waiting > 0
  end, 5)
  vim.lsp.buf_detach_client(buf, leaving.client_id)
  settle()
  check("a server taken off the buffer: its folds go", known(), makes("bi", 1))
  leaving.release()
  settle()
  check("and an answer of its that was still on its way is not used", known(), makes("bi", 1))
  leaving.held = false
  stop(staying)
  stop(leaving)

  -- the server goes and comes back (restarted): what was closed is closed again
  buf = open("restart.txt")
  local before_restart = standin.new()
  before_restart.ranges = sends("abi")
  before_restart.attach(buf)
  settle()
  check(
    "a fold closed that only the server knows",
    { folds.close_exact(5, 9), spans(folds.closed(0)) },
    { true, "5..9" }
  )
  stop(before_restart)
  check("with the server gone that fold is no fold", { known(), spans(folds.closed(0)) }, { "none", "" })
  local after_restart = standin.new()
  after_restart.ranges = sends("abi")
  after_restart.attach(buf)
  settle()
  check("the server back, the text unchanged: the fold is closed again", {
    known(),
    spans(folds.closed(0)),
  }, { makes("abi"), "5..9" })
  -- (the `if` block is closed, lines 6..8; five lines added above put the
  -- first function on just those lines)
  vim.cmd("normal! zR")
  folds.close_exact(6, 8)
  stop(after_restart)
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// 1", "// 2", "// 3", "// 4", "// 5" })
  local third = standin.new()
  third.ranges = sends("abi", 5)
  third.attach(buf)
  settle()
  -- (that block is a fold by its indentation too, so Vim kept it closed
  -- and moved it; what must not happen is the first function closing)
  check("the text changed while it was away: nothing is closed by old line numbers", {
    known(),
    spans(folds.closed(0)),
  }, { makes("abi", 5), "11..13" })
  stop(third)

  -- (and with a server on the buffer all the while that does not fold: it
  -- is none that still folds the buffer, and what was closed is kept for
  -- the one that does to come back to)
  buf = open("restart_beside.txt")
  local onlooker = standin.new()
  onlooker.capabilities.foldingRangeProvider = nil
  onlooker.attach(buf)
  local going = standin.new()
  going.ranges = sends("abi")
  going.attach(buf)
  settle()
  folds.close_exact(5, 9)
  stop(going)
  local gone_for_now = { known(), spans(folds.closed(0)) }
  local coming = standin.new()
  coming.ranges = sends("abi")
  coming.attach(buf)
  settle()
  check("the server that folds gone and back while one that does not fold stays: the fold is closed again", {
    gone_for_now,
    known(),
    spans(folds.closed(0)),
  }, { { "none", "" }, makes("abi"), "5..9" })
  stop(coming)
  stop(onlooker)

  -- imports close when a file is opened, and only then --------------------------------------------

  buf = open("imports.txt")
  -- (and a second window on it, which folds its first three lines by an
  -- expression of its user's)
  local opened_in = vim.api.nvim_get_current_win()
  vim.cmd("split")
  local folds_its_own = vim.api.nvim_get_current_win()
  vim.cmd("setlocal foldmethod=expr foldexpr=v:lnum<=3?1:0 foldlevel=99")
  vim.cmd("normal! zx")
  -- (and a third, which folds them so too, and has shown another buffer
  -- meanwhile by an expression that asks the plugin's: Vim puts the
  -- window's own expression back for this buffer with no word of it)
  vim.cmd("split")
  local back_to_its_own = vim.api.nvim_get_current_win()
  vim.cmd("normal! zx")
  function _G.AsksThePlugins()
    return require("crease").foldexpr()
  end
  vim.cmd("enew")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a", "  b", "c" })
  vim.cmd("setlocal foldmethod=expr foldexpr=v:lua.AsksThePlugins() foldlevel=99")
  vim.cmd("normal! zx")
  local asked_there = require("crease.ranges.expr").folds(back_to_its_own)
  vim.bo.modified = false
  vim.cmd("buffer " .. buf)
  vim.api.nvim_set_current_win(opened_in)
  local importing = standin.new()
  importing.ranges = standin.ranges({ { 0, 1, "imports" }, { 4, 7 } })
  importing.attach(buf)
  settle()
  check("a range the server calls imports is closed as the file opens", spans(folds.closed(0)), "1..3")
  check("not in a window that folds by another expression, though it has a fold on those very lines", {
    vim.api.nvim_win_call(folds_its_own, function()
      return { vim.fn.foldlevel(2), vim.fn.foldclosed(2) }
    end),
  }, { { 1, -1 } })
  check("nor in one that asked the plugin's expression for another buffer, and folds this one its own way", {
    asked_there,
    vim.api.nvim_win_call(back_to_its_own, function()
      return { vim.wo.foldexpr, vim.fn.foldlevel(2), vim.fn.foldclosed(2) }
    end),
  }, { true, { "v:lnum<=3?1:0", 1, -1 } })
  _G.AsksThePlugins = nil
  vim.cmd("only")
  vim.cmd("normal! zR")
  stop(importing)
  local restarted = standin.new()
  restarted.ranges = standin.ranges({ { 0, 1, "imports" }, { 4, 7 } })
  restarted.attach(buf)
  settle()
  check("a server started again does not close imports that were opened since", {
    known(),
    spans(folds.closed(0)),
  }, { "1..3 5..9", "" })
  stop(restarted)

  -- a file shown in a floating window only, as a picker previews one: it
  -- folds the plugin's way, and nothing is closed in it by itself
  vim.cmd("silent only")
  vim.fn.writefile(text, dir .. "/preview.txt")
  local previewed = vim.fn.bufadd(dir .. "/preview.txt")
  vim.fn.bufload(previewed)
  local float =
    vim.api.nvim_open_win(previewed, false, { relative = "editor", row = 1, col = 1, width = 40, height = 8 })
  local previewing = standin.new()
  previewing.ranges = standin.ranges({ { 0, 1, "imports" }, { 4, 7 } })
  previewing.attach(previewed)
  vim.wait(2000, function()
    return known(previewed) ~= "none"
  end, 5)
  settle()
  local function closed_of(win)
    return vim.api.nvim_win_call(win, function()
      return spans(folds.closed(0))
    end)
  end
  check("a file in a floating window alone folds the plugin's way, and its imports are left open there", {
    vim.wo[float].foldexpr == require("crease.window.options").foldexpr,
    known(previewed),
    closed_of(float),
  }, { true, "1..3 5..9", "" })
  vim.api.nvim_win_close(float, true)
  vim.cmd("buffer " .. previewed)
  settle()
  check("shown in a window of the user's after that, it is a file opened: they are closed", closed_of(0), "1..3")
  stop(previewing)

  -- a first answer for a buffer that is shown nowhere
  buf = open("hidden.txt")
  local late_answer = standin.new()
  late_answer.ranges = standin.ranges({ { 0, 1, "imports" }, { 4, 7 } })
  late_answer.held = true
  late_answer.attach(buf)
  late_answer.release(1) -- the answer to `initialize`
  vim.wait(2000, function()
    return late_answer.waiting > 0
  end, 5)
  vim.cmd("enew")
  late_answer.release()
  settle()
  late_answer.release()
  settle()
  check("a first answer for a buffer no window shows is taken", known(buf), "1..3 5..9")
  vim.cmd("buffer " .. buf)
  settle()
  check("and its imports close when the buffer is shown", spans(folds.closed(0)), "1..3")
  late_answer.held = false
  stop(late_answer)

  -- server folds switched off with an answer on its way -----------------------------------------

  buf = open("late.txt")
  local late = standin.new()
  late.ranges = sends("abi")
  late.held = true
  late.attach(buf)
  late.release(1) -- the answer to `initialize`
  vim.wait(2000, function()
    return late.waiting > 0
  end, 5)
  settle()
  rebuilt = {}
  require("crease").setup({ sources = { lsp = false } })
  late.release()
  settle()
  check("an answer that arrives after server folds were switched off is not used", {
    known(),
    rebuilt,
  }, { "none", {} })
  late.held = false
  require("crease").setup()
  settle()
  check("(switched on again, the same server folds the buffer)", { known(), rebuilt }, { makes("abi"), { buf } })
  stop(late)

  -- server folds switched off, and on again -----------------------------------------------------

  buf = open("switch.txt")
  local steady = standin.new()
  steady.ranges = sends("abi")
  steady.attach(buf)
  settle()
  check("a buffer with server folds", known(), makes("abi"))
  require("crease").setup({ sources = { lsp = false } })
  check("setup() with server folds switched off: none, at once", known(), "none")
  local asked_off, told = #steady.asked(), #steady.told("textDocument/didChange")
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// above" })
  vim.wait(2000, function()
    return #steady.told("textDocument/didChange") > told
  end, 5)
  settle()
  check("and none asked for when the text changes", {
    known(),
    #steady.told("textDocument/didChange") - told,
    #steady.asked() - asked_off,
  }, { "none", 1, 0 })
  steady.ranges = sends("abi", 1)
  require("crease").setup()
  settle()
  check("setup() with them on again asks the server that is still there", known(), makes("abi", 1))
  asked_off = #steady.asked()
  require("crease").setup()
  settle()
  check("setup() once more asks nothing: the buffer's folds are known", {
    known(),
    #steady.asked() - asked_off,
  }, { makes("abi", 1), 0 })
  stop(steady)

  -- set up late with two servers there: both are asked
  buf = open("both.txt")
  local left, right = standin.new(), standin.new()
  left.ranges = sends("a")
  right.ranges = sends("bi")
  left.attach(buf)
  right.attach(buf)
  settle()
  require("crease").setup({ sources = { lsp = false } })
  check("(two servers, server folds switched off)", known(), "none")
  require("crease").setup()
  settle()
  check("set up with two servers already there, both are asked", known(), makes("abi"))
  -- (the same where somebody has emptied the place Lua keeps Neovim's
  -- module for servers in: the servers are there still)
  require("crease").setup({ sources = { lsp = false } })
  local module = package.loaded["vim.lsp"]
  package.loaded["vim.lsp"] = nil
  require("crease").setup()
  package.loaded["vim.lsp"] = module
  settle()
  check("and they are asked where Lua no longer knows their module by its name", known(), makes("abi"))
  stop(left)
  stop(right)

  -- buffers that are no files --------------------------------------------------------------------

  vim.cmd("enew")
  vim.bo.buftype = "nofile"
  vim.api.nvim_buf_set_lines(0, 0, -1, false, text)
  local scratch = standin.new()
  scratch.ranges = sends("ab")
  scratch.attach(0)
  settle()
  check("a buffer that is no file gets no server folds", { known(), #scratch.asked() }, { "none", 0 })
  stop(scratch)
  vim.cmd("bwipeout!")

  -- started the way people start: the server, the plugin and the file ---------------------------

  vim.fn.writefile(text, dir .. "/start.sfx")
  local server_at_startup = ([[
    vim.filetype.add({ extension = { sfx = "standinft" } })
    _G.server = dofile(%q).new()
    _G.server.ranges = dofile(%q).ranges({ { 0, 1 }, { 4, 7 }, { 5, 6 } })
    _G.server.enable({ "standinft" })
  ]]):format(here .. "/helpers/server.lua", here .. "/helpers/server.lua")
  local held = [[
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    local out = {}
    for _, r in ipairs(require("crease.ranges").ranges(0) or {}) do
      out[#out + 1] = r[1] .. ".." .. r[2]
    end
    return table.concat(out, " ")
  ]]
  -- the plugin set up in the init, the file on the command line
  local child =
    lib.child({ cwd = dir, init = server_at_startup .. "require('crease').setup()\n", args = { "start.sfx" } })
  check("setup() in the init, a file on the command line: the server's folds", child.lua(held), makes("abi"))
  check(
    "in a window that folds the plugin's way",
    child.lua("return vim.wo.foldexpr"),
    require("crease.window.options").foldexpr
  )
  check("which Vim holds", child.lua("return { vim.fn.foldlevel(1), vim.fn.foldlevel(7) }"), { 1, 2 })
  child.stop()
  -- the plugin set up late: the server has the buffer already, and no
  -- LspAttach is coming
  child = lib.child({ cwd = dir, init = server_at_startup, args = { "start.sfx" } })
  child.lua("vim.wait(2000, function() return #vim.lsp.get_clients({ bufnr = 0 }) == 1 end, 5)")
  check(
    "before a late setup() the buffer has no server folds",
    child.lua("return require('crease.ranges').has(0)"),
    false
  )
  child.lua("require('crease').setup()")
  check("a late setup() asks the servers that are already there", child.lua(held), makes("abi"))
  check("and Vim holds their folds", child.lua("return { vim.fn.foldlevel(1), vim.fn.foldlevel(7) }"), { 1, 2 })
  child.stop()

  -- a fold closed inside a closed one, across a server's first answer ---------------------------

  local nested = open("nested.txt", { "a", "  b {", "    c {", "      d", "    }", "  }", "g" })
  local by_indent = { folds.close_exact(3, 5), folds.close_exact(2, 6) }
  local nesting = standin.new()
  nesting.ranges = standin.ranges({ { 1, 4 }, { 2, 3 } })
  nesting.attach(nested)
  vim.wait(2000, function()
    return known(nested) ~= "none"
  end, 5)
  settle()
  local outer = spans(folds.closed(0))
  vim.cmd("2foldopen")
  check("two folds by indentation, one closed inside the other closed: both are closed in the server's folds", {
    by_indent,
    known(nested),
    outer,
    spans(folds.closed(0)),
  }, { { true, true }, "2..6 3..5", "2..6", "3..5" })
  stop(nesting)

  -- more folds one inside another than Vim holds ---------------------------------------------------

  -- (Vim holds twenty levels: 26 blocks, each inside the one before)
  local deep, deep_rows = {}, {}
  for i = 1, 26 do
    deep[i] = string.rep(" ", i - 1) .. "f" .. i .. "(function() {"
    deep[53 - i] = string.rep(" ", i - 1) .. "})"
    deep_rows[i] = { i - 1, 51 - i }
  end
  local deepest = open("deep.txt", deep)
  local nester = standin.new()
  nester.ranges = standin.ranges(deep_rows)
  nester.attach(deepest)
  vim.wait(2000, function()
    return known(deepest) ~= "none"
  end, 5)
  settle()
  local most = 0
  for l = 1, #deep do
    most = math.max(most, vim.fn.foldlevel(l))
  end
  vim.cmd("26foldclose")
  local at_the_bottom = spans(folds.closed(0))
  vim.cmd("normal! zR")
  vim.cmd("19foldclose")
  check("26 blocks one inside another: twenty are folds, and the twentieth holds the rest", {
    #ranges.ranges(deepest),
    most,
    at_the_bottom,
    spans(folds.closed(0)),
  }, { 20, 20, "20..33", "19..34" })
  stop(nester)

  -- windows that fold the buffer by another expression ------------------------------------------

  local shared = open("others.txt")
  local theirs = standin.new()
  theirs.ranges = sends("ab")
  theirs.attach(shared)
  vim.wait(2000, function()
    return known(shared) == makes("ab")
  end, 5)
  local function closed_in(win)
    return vim.api.nvim_win_call(win, function()
      local out, line = {}, 1
      while line <= vim.fn.line("$") do
        local s = vim.fn.foldclosed(line)
        if s == -1 then
          line = line + 1
        else
          out[#out + 1] = s .. ".." .. vim.fn.foldclosedend(line)
          line = vim.fn.foldclosedend(line) + 1
        end
      end
      return table.concat(out, " ")
    end)
  end
  vim.cmd("split")
  local users = vim.api.nvim_get_current_win()
  -- (the plugin's own until it is told otherwise: its folds have been
  -- worked out by the plugin's expression once)
  vim.cmd("normal! zx") -- (a split copies its folds: worked out here, they are asked for here)
  local was_the_plugins = vim.fn.foldlevel(2)
  vim.cmd("setlocal foldmethod=expr foldexpr=v:lnum>=5&&v:lnum<=9?1:0 foldlevel=0")
  vim.cmd("normal! zx")
  vim.cmd("split")
  local asking = vim.api.nvim_get_current_win()
  function _G.AsksThePlugins()
    return require("crease").foldexpr()
  end
  vim.cmd("setlocal foldmethod=expr foldexpr=v:lua.AsksThePlugins() foldlevel=99")
  vim.cmd("normal! zx")
  local function folded(win)
    return vim.api.nvim_win_call(win, function()
      return { vim.fn.foldlevel(2), vim.fn.foldlevel(3), vim.fn.foldlevel(7) }
    end)
  end
  check("two more windows on a file: one folds by its user's expression, one by an expression that asks the plugin's", {
    was_the_plugins,
    closed_in(users),
    folded(asking),
  }, { 1, "5..9", { 1, 1, 1 } })
  -- (another answer than the folds moved with the text)
  theirs.ranges = sends("a", 1)
  edit(theirs, shared)
  -- (its closed fold has moved down with its lines, as Vim moves a fold
  -- when a line is added above it)
  check("a server's new answer leaves the first to itself: its fold is closed still", closed_in(users), "6..10")
  check("and has the second worked out again", { known(shared), folded(asking) }, { makes("a", 1), { 1, 1, 0 } })
  vim.cmd("silent only")
  stop(theirs)
  _G.AsksThePlugins = nil

  -- a buffer with no name ----------------------------------------------------------------

  -- (it has no address of its own: to a server every such buffer is the
  -- same document)
  vim.cmd("silent only")
  vim.cmd("enew")
  local nameless = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(nameless, 0, -1, false, text)
  local buffers = #vim.api.nvim_list_bufs()
  local unnamed = standin.new()
  unnamed.ranges = sends("ab")
  unnamed.attach(nameless)
  vim.wait(2000, function()
    return known(nameless) == makes("ab")
  end, 5)
  check("a buffer with no name gets its server's folds", { vim.api.nvim_buf_get_name(nameless), known(nameless) }, {
    "",
    makes("ab"),
  })
  -- (another answer than the folds moved with the text: only a new
  -- answer gives it)
  unnamed.ranges = sends("a", 1)
  edit(unnamed, nameless)
  check(
    "and is asked about again after a change, with no buffer made for it",
    { known(nameless), #vim.api.nvim_list_bufs() - buffers },
    { makes("a", 1), 0 }
  )
  -- changed while another buffer is the current one, the server having a
  -- file as well
  vim.cmd("split " .. vim.fn.fnameescape(dir .. "/beside.txt"))
  local beside = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(beside, 0, -1, false, text)
  vim.cmd("silent write")
  vim.lsp.buf_attach_client(beside, unnamed.client_id) -- (the same client: `attach` starts another)
  vim.wait(2000, function()
    return known(beside) ~= "none"
  end, 5)
  t.wait(300) -- (a file just opened is asked about once more, soon)
  local function documents(from)
    return vim.tbl_map(function(request)
      return request.params.textDocument.uri
    end, vim.list_slice(unnamed.asked(), from + 1))
  end
  local asked_before = #unnamed.asked()
  unnamed.ranges = sends("ab", 2)
  edit(unnamed, nameless)
  check("also while a file of the same server is current, and about that document alone", {
    vim.api.nvim_get_current_buf() == beside and vim.lsp.buf_is_attached(beside, unnamed.client_id),
    known(nameless),
    documents(asked_before),
  }, { true, makes("ab", 2), { vim.uri_from_bufnr(nameless) } })
  -- (and told of it by an event that names the current buffer, as Neovim
  -- 0.11 says every such change)
  asked_before = #unnamed.asked()
  vim.api.nvim_exec_autocmds("LspNotify", {
    modeline = false,
    data = {
      client_id = unnamed.client_id,
      method = "textDocument/didChange",
      params = { textDocument = { uri = vim.uri_from_bufnr(nameless) } },
    },
  })
  vim.wait(2000, function()
    return #unnamed.asked() > asked_before
  end, 5)
  settle()
  check("the same by an event that names the file: the nameless buffer alone is asked about", documents(asked_before), {
    vim.uri_from_bufnr(nameless),
  })
  -- two buffers with no name on one server, which have one address
  -- between them: the one that changed is asked about, whichever is the
  -- current one, and the other keeps the folds it has
  vim.cmd("new")
  local second = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(second, 0, -1, false, text)
  unnamed.ranges = sends("ab")
  vim.lsp.buf_attach_client(second, unnamed.client_id)
  vim.wait(2000, function()
    return known(second) ~= "none"
  end, 5)
  t.wait(300) -- (asked about once more, soon)
  -- (told apart by how often each has changed: not the same number here)
  if vim.b[second].changedtick == vim.b[nameless].changedtick + 1 then
    vim.api.nvim_buf_set_lines(second, -1, -1, false, { "" })
    t.wait(300)
  end
  local its_folds = known(second)
  asked_before = #unnamed.asked()
  unnamed.ranges = sends("ab", 3)
  edit(unnamed, nameless)
  check("of two buffers with no name, the one changed is asked about while the other is current and keeps its folds", {
    vim.api.nvim_get_current_buf() == second,
    known(nameless),
    known(second) == its_folds,
    #unnamed.asked() - asked_before,
  }, { true, makes("ab", 3), true, 1 })
  -- (changed equally often they cannot be told apart so: Neovim names
  -- the buffer that changed from 0.12 on, and before it both are asked
  -- about)
  local function versions()
    return vim.lsp.util.buf_versions[nameless], vim.lsp.util.buf_versions[second]
  end
  for _ = 1, 20 do
    local one, other = versions()
    if other == one + 1 then
      break
    end
    vim.api.nvim_buf_set_lines(other < one + 1 and second or nameless, -1, -1, false, { "" })
    t.wait(50)
  end
  t.wait(300)
  asked_before = #unnamed.asked()
  edit(unnamed, nameless)
  t.wait(100)
  local one, other = versions()
  check("changed equally often, the one the event names is asked about, where Neovim names the right one", {
    one == other,
    #unnamed.asked() - asked_before,
  }, { true, vim.fn.has("nvim-0.12") == 1 and 1 or 2 })
  -- told of by an event that names another buffer altogether, as Neovim
  -- 0.11 says a change made while a file is the current buffer
  vim.api.nvim_buf_set_lines(second, -1, -1, false, { "" })
  t.wait(300)
  vim.api.nvim_set_current_win(vim.fn.bufwinid(beside))
  local function told_of(version)
    local before = #unnamed.asked()
    vim.api.nvim_exec_autocmds("LspNotify", {
      modeline = false,
      data = {
        client_id = unnamed.client_id,
        method = "textDocument/didChange",
        params = { textDocument = { uri = vim.uri_from_bufnr(nameless), version = version } },
      },
    })
    t.wait(200)
    return #unnamed.asked() - before
  end
  one, other = versions()
  check("by an event that names a file: the one at the version told of is asked about; with no version, both", {
    one ~= other,
    told_of(one),
    told_of(nil),
  }, { true, 1, 2 })
  vim.api.nvim_set_current_win(vim.fn.bufwinid(second))
  vim.cmd("bwipeout!")
  -- a scratch buffer the server has: the plugin holds nothing for it
  vim.cmd("new")
  vim.bo.buftype = "nofile"
  local scratch = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, text)
  asked_before = #unnamed.asked()
  vim.lsp.buf_attach_client(scratch, unnamed.client_id)
  t.wait(100)
  vim.api.nvim_buf_set_lines(scratch, 0, 0, false, { "// above" })
  t.wait(150)
  check(
    "a scratch buffer of the server's is not asked about, attached or changed, nor is any other for it",
    { vim.lsp.buf_is_attached(scratch, unnamed.client_id), known(scratch), #unnamed.asked() - asked_before },
    { true, "none", 0 }
  )
  vim.cmd("bwipeout!")
  stop(unnamed)
end)
