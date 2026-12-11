-- What the suites that look at the screen share: the plugin set up on a
-- screen of a known size, files of given lines (folded as a stand-in
-- server says, if wanted), and ways to read a row of the screen and what
-- 'foldtext' is given. (A Neovim with no interface draws nothing until
-- it is told to.) A suite gets these by
-- `dofile(here .. "/helpers/screen.lua")(t, standin)`.
---@param t tests.Helpers
---@param standin table the stand-in server (tests/helpers/server.lua)
return function(t, standin)
  local check = t.check
  local crease = require("crease")
  local line = require("crease.line")
  local guard = require("crease.guard")
  local ours, vims = require("crease.window.options").foldtext, "foldtext()"
  crease.setup()
  vim.o.columns, vim.o.lines = 60, 16
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local function path(name)
    return vim.fn.fnameescape(dir .. "/" .. name)
  end
  --- A file of the lines, shown in the current window; tabs are 4 wide.
  local function file(name, lines)
    vim.fn.writefile(lines, dir .. "/" .. name)
    vim.cmd.edit(path(name))
    vim.bo.tabstop = 4
    return vim.api.nvim_get_current_buf()
  end
  --- The same, folded as a stand-in server says: pairs of 0-based rows.
  local function folded(name, lines, pairs_of_rows)
    local buf = file(name, lines)
    local server = standin.new()
    server.ranges = standin.ranges(pairs_of_rows)
    server.attach(buf)
    vim.wait(2000, function()
      return require("crease.ranges").has(buf)
    end, 5)
    return buf, server
  end
  local function leave(server)
    vim.lsp.get_client_by_id(server.client_id):stop()
    vim.wait(2000, function()
      return vim.lsp.get_client_by_id(server.client_id) == nil
    end, 5)
    t.wait(30)
  end

  -- the screen
  local fill = "\194\183" -- what Vim pads a fold line with
  --- A row of the screen as text, without what pads it on the right.
  local function row(n)
    local out = {}
    for col = 1, vim.o.columns do
      out[#out + 1] = vim.fn.screenstring(n, col)
    end
    local text = table.concat(out)
    while text:sub(-#fill) == fill do
      text = text:sub(1, -#fill - 1)
    end
    return (text:gsub(" +$", ""))
  end
  --- A row of the screen, whole.
  local function whole(n)
    local out = {}
    for col = 1, vim.o.columns do
      out[#out + 1] = vim.fn.screenstring(n, col)
    end
    return table.concat(out)
  end
  --- What 'foldtext' is given for the closed fold at a line, as text,
  --- without the blanks it ends in.
  local function given(lnum)
    return (vim.fn.foldtextresult(lnum):gsub(" +$", ""))
  end
  --- Whether two places on the screen are drawn alike (colours and all).
  local function alike(r, col, other)
    return vim.fn.screenattr(r, col) == vim.fn.screenattr(r, other)
  end
  --- The window scrolled sideways so far, and drawn.
  local function scrolled(leftcol, lnum)
    vim.fn.winrestview({ lnum = lnum, col = leftcol + 2, leftcol = leftcol })
    vim.cmd("redraw")
    assert(vim.fn.winsaveview().leftcol == leftcol, "the window did not scroll to " .. leftcol)
  end
  --- What 'foldtext' is given for the closed fold at a line: the pieces.
  local function pieces(lnum)
    local got
    _G.crease_test_probe = function()
      got = crease.foldtext()
      return got
    end
    local was = vim.wo.foldtext
    vim.wo[0][0].foldtext = "v:lua.crease_test_probe()"
    vim.fn.foldtextresult(lnum)
    vim.wo[0][0].foldtext = was
    return got
  end
  return {
    check = check,
    crease = crease,
    line = line,
    guard = guard,
    ours = ours,
    vims = vims,
    dir = dir,
    path = path,
    file = file,
    folded = folded,
    leave = leave,
    fill = fill,
    row = row,
    whole = whole,
    given = given,
    alike = alike,
    scrolled = scrolled,
    pieces = pieces,
  }
end
