-- Server folds in a real buffer: what gopls answers for the Go fixture
-- becomes the folds Vim holds, the imports close, a toggle folds and
-- unfolds, and an edit is followed.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
local ranges = require("crease.ranges")
local folds = require("crease.window.folds")

-- as someone's config would, before any file is open
require("crease").setup()
local rebuilt = {}
-- the folding requests made so far: the latest one's id, and which are done
local asked, done = 0, {}
vim.api.nvim_create_autocmd("LspRequest", {
  callback = function(ev)
    local request = ev.data.request
    if request.method == "textDocument/foldingRange" then
      if request.type == "pending" then
        asked = ev.data.request_id
      elseif request.type == "complete" then
        done[ev.data.request_id] = true
      end
    end
  end,
})
vim.api.nvim_create_autocmd("User", {
  pattern = "CreaseRebuilt",
  callback = function(ev)
    rebuilt[#rebuilt + 1] = ev.data.buf
  end,
})

lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  local check = t.check
  local buf = vim.api.nvim_get_current_buf()
  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local function closed()
    return spans(folds.closed(0))
  end
  local function settled(want) -- the server has answered for the buffer as it is now
    vim.wait(10000, function()
      return ranges.has(0) and spans(ranges.ranges(0)) == want
    end, 20)
  end

  -- every range through its closer; the if / else if / else as three
  -- branches, the chain of all three (16..22) and of the last two (18..22)
  local normalised = "3..6 8..9 10..13 15..23 16..22 16..18 18..22 18..20 20..22 25..33 26..29 30..32"
  settled(normalised)
  check("the buffer's folds come from the server", ranges.has(0), true)
  check("a buffer no server folds has none", ranges.has(vim.api.nvim_create_buf(false, true)), false)
  check("the server's ranges, normalised", spans(ranges.ranges(0)), normalised)
  check("the import block is known as one", ranges.kind(0, 3, 6), "imports")
  check("a range without a kind has none", ranges.kind(0, 10, 13), nil)
  check("lines that start like the imports and end elsewhere are not them", ranges.kind(0, 3, 5), nil)
  check("the rebuild was announced once, for this buffer", rebuilt, { buf })
  check("the imports close when the file opens, and nothing else", closed(), "3..6")

  -- The folds Vim actually holds, against the ranges with their shared
  -- lines dealt out (`} else if` and `} else {` stay with the branch they
  -- end): every pair of lines closes a fold exactly when it is one of them.
  -- Two of them are chains (16..22 and 19..22): every line of a chain lies
  -- in one of its links, and it closes all the same.
  local held = "3..6 8..9 10..13 15..23 16..22 16..18 19..22 19..20 21..22 25..33 26..29 30..32"
  local is_fold = {}
  for span in held:gmatch("%S+") do
    is_fold[span] = true
  end
  local wrong, last = {}, vim.api.nvim_buf_line_count(buf)
  for s = 1, last - 1 do
    for e = s + 1, last do
      vim.cmd("normal! zR")
      local did = folds.close_exact(s, e)
      local now = closed()
      local span = s .. ".." .. e
      if did ~= (is_fold[span] == true) or now ~= (did and span or "") then
        wrong[#wrong + 1] = ("%d..%d: %s, closed %s"):format(s, e, tostring(did), now)
      end
    end
  end
  check("Vim holds exactly the folds the ranges describe", wrong, {})

  -- The chains are folds too: a toggle on a branch beside a closed one
  -- makes one fold of the two, and on the last branch after them closes
  -- the chain they belong to.
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 16, 0 })
  ranges.toggle()
  check("a toggle on the if folds its branch, through `} else if`", closed(), "16..18")
  vim.api.nvim_win_set_cursor(0, { 19, 0 })
  ranges.toggle()
  check("a toggle on the branch beside it folds the two as one, the else left open", closed(), "16..20")
  local two = folds.snapshot(buf)
  vim.cmd("normal! zR")
  folds.restore(buf, two)
  check("and that fold comes back from a snapshot", closed(), "16..20")
  vim.api.nvim_win_set_cursor(0, { 21, 0 })
  ranges.toggle()
  check("a toggle on the last branch after them folds the whole chain", closed(), "16..22")
  local chain = folds.snapshot(buf)
  vim.cmd("normal! zR")
  -- (opened, the fold of two is a fold no more once Vim is idle: the
  -- chain of the last two branches, which it stood in the way of, is)
  vim.api.nvim_exec_autocmds("SafeState", {})
  -- `foldclose` closes the innermost open fold at a line, and a chain has
  -- no line of its own: it is reached another way (tests/chains.lua)
  check("a chain closes with its links open", { folds.close_exact(16, 22), closed() }, { true, "16..22" })
  vim.cmd("16foldopen")
  check("and nothing is closed inside it", closed(), "")
  check("the chain of the last two branches too", { folds.close_exact(19, 22), closed() }, { true, "19..22" })
  vim.cmd("normal! zR")
  folds.restore(buf, chain)
  check("so a closed chain comes back from a snapshot", closed(), "16..22")

  -- a toggle folds the region at the cursor, and opens it again
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 26, 0 })
  ranges.toggle()
  check("a toggle on the struct literal folds it", closed(), "26..29")
  ranges.toggle()
  check("and a second one opens it", closed(), "")
  vim.api.nvim_win_set_cursor(0, { 27, 0 })
  ranges.toggle()
  check("from inside, the smallest region around the cursor", closed(), "26..29")
  vim.cmd("normal! zR")

  -- an edit: the folds move at once, and the server's answer agrees
  folds.close_exact(26, 29)
  local before = asked
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// a line above everything" })
  local moved = "4..7 9..10 11..14 16..24 17..23 17..19 19..23 19..21 21..23 26..34 27..30 31..33"
  check("a line added above moves every range down, before the server answers", spans(ranges.ranges(0)), moved)
  check("and the closed fold with them", closed(), "27..30")
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  -- The request that counts is one made after the edit: the server is told
  -- of a change a moment later, and an answer still on its way from before
  -- is for the old text. A request is complete before its answer is
  -- handled; answers are handled in order, so one more round trip puts
  -- this one behind us.
  vim.wait(10000, function()
    return asked ~= before and done[asked]
  end, 20)
  check("the server was asked again after the change, and answered", asked ~= before and done[asked], true)
  t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(buf) })
  check("and its answer for the edited buffer is the same", spans(ranges.ranges(0)), moved)
  check("the fold is still closed, and nothing else has closed", closed(), "27..30")
  check("the buffer was not touched meanwhile", vim.api.nvim_buf_get_changedtick(buf), tick)
  check("no second rebuild was announced", #rebuilt, 1)
end)
