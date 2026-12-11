-- The ranges moved with their lines, against what gopls then says: after
-- an edit that changes no structure (blank lines come and go), the folds
-- the plugin holds before the server has answered are the ones it holds
-- after. (tests/rebuild.lua stages the same on the stand-in server, which
-- answers what it is told to.)
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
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

lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  local check = t.check
  local buf = vim.api.nvim_get_current_buf()
  local original = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local params = { textDocument = vim.lsp.util.make_text_document_params(buf) }
  local function known()
    local out = {}
    for _, r in ipairs(ranges.ranges(0) or {}) do
      out[#out + 1] = r[1] .. ".." .. r[2]
    end
    return table.concat(out, " ")
  end
  local function levels()
    local out = {}
    for line = 1, vim.api.nvim_buf_line_count(buf) do
      out[line] = vim.fn.foldlevel(line)
    end
    return table.concat(out, "")
  end
  --- Wait until gopls has answered a request made after the last edit, and
  --- that answer has been handled (answers are handled in order: one more
  --- round trip).
  local function answered(before)
    vim.wait(20000, function()
      return asked ~= before and done[asked]
    end, 10)
    assert(asked ~= before and done[asked], "gopls was not asked again, or did not answer")
    t.request("textDocument/foldingRange", params)
  end
  local normalised = "3..6 8..9 10..13 15..23 16..22 16..18 18..22 18..20 20..22 25..33 26..29 30..32"
  vim.wait(20000, function()
    return known() == normalised
  end, 20)
  check("the fixture's folds, from gopls", known(), normalised)

  --- The file as it was, gopls's answer for it, nothing to undo.
  local function reset()
    if table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") ~= table.concat(original, "\n") then
      local before, undolevels = asked, vim.bo.undolevels
      vim.bo.undolevels = -1
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, original)
      vim.bo.undolevels = undolevels
      answered(before)
    end
    vim.cmd("normal! zR")
    assert(known() == normalised, "the buffer was not put back: " .. known())
  end
  --- One edit: the ranges and Vim's folds before gopls has answered for
  --- it, against those after. `stay`: the edit moves no fold.
  local function edit(name, line, keys, stay)
    reset()
    local before = asked
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    if type(keys) == "function" then
      keys()
    else
      vim.cmd('silent execute "normal! ' .. keys .. '"')
    end
    vim._foldupdate(vim.api.nvim_get_current_win(), 0, vim.api.nvim_buf_line_count(buf))
    local moved, held = known(), levels()
    answered(before)
    check(name, { moved == normalised, moved, held }, { stay == true, known(), levels() })
  end
  edit("a blank line opened below a function's first line", 15, "o\\<Esc>")
  edit("Enter at the end of a function's first line", 15, "A\\<CR>\\<Esc>")
  edit("a blank line opened above a function", 15, "O\\<Esc>")
  edit("a blank line opened below a function's last line", 23, "o\\<Esc>")
  edit("Enter at the end of `} else if ... {`", 18, "A\\<CR>\\<Esc>")
  edit("a blank line opened below `} else {`", 20, "o\\<Esc>")
  edit("Enter at the end of the last branch's closer", 22, "A\\<CR>\\<Esc>")
  edit("Enter at the end of the file", 33, "A\\<CR>\\<Esc>", true)
  edit("a blank line opened inside the imports", 4, "o\\<Esc>")
  edit("the blank line between a type and a function deleted", 14, "dd")
  edit("that, and a blank line opened in its place", 14, "ddko\\<Esc>", true)
  edit("that, and Enter at the end of the type's closer", 14, "ddkA\\<CR>\\<Esc>", true)
  edit("a blank line joined to a function's first line", 14, "J")
  edit("a blank line moved to the top", 14, function()
    vim.cmd("14move 0")
  end)
  edit("a blank line moved to the bottom", 14, function()
    vim.cmd("14move $")
  end)
  edit("three blank lines set above everything", 1, function()
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "", "", "" })
  end)
  edit("a blank line deleted, and another pasted inside a literal", 14, "dd26Gp")

  -- many in a row, gopls answering when it will: blank lines set, opened
  -- and split off with Enter anywhere but inside the comment above the
  -- type (a blank line there makes two comments of it), and blank lines
  -- deleted again
  reset()
  math.randomseed(20261120)
  local steps, wrong = 80, {}
  local function content(line)
    return vim.api.nvim_buf_get_lines(buf, line - 1, line, false)[1]
  end
  for step = 1, steps do
    local count = vim.api.nvim_buf_line_count(buf)
    local line = math.random(1, count)
    local kind = math.random(1, 4)
    local before, what = asked, nil
    if content(line):find("// Config", 1, true) then
      kind = 0 -- below it is the comment's second line
    end
    if kind == 1 then
      what = "a blank line set above line " .. line
      if not content(line):find("// and what", 1, true) then
        vim.api.nvim_buf_set_lines(buf, line - 1, line - 1, false, { "" })
      else
        what = nil
      end
    elseif kind == 2 then
      what = "o on line " .. line
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      vim.cmd('silent execute "normal! o\\<Esc>"')
    elseif kind == 3 then
      what = "Enter at the end of line " .. line
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      vim.cmd('silent execute "normal! A\\<CR>\\<Esc>"')
    elseif kind == 4 and content(line) == "" and count > #original then
      what = "blank line " .. line .. " deleted"
      vim.api.nvim_buf_set_lines(buf, line - 1, line, false, {})
    end
    if what then
      local moved = known()
      answered(before)
      if moved ~= known() then
        wrong[#wrong + 1] = ("step %d, %s: %s (gopls: %s)"):format(step, what, moved, known())
      end
    end
  end
  check(steps .. " edits in a row: the moved ranges were gopls's every time", { #wrong, wrong[1] }, { 0, nil })
end)
