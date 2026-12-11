-- What the suites of fold shapes share: fold where a line is, and say
-- which lines closed and what the closed fold reads as. A suite gets
-- these by `dofile(here .. "/helpers/shapes.lua")(t)`.
---@param t tests.Helpers
return function(t)
  local crease = require("crease")
  local ranges = require("crease.ranges")
  local pieces = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/pieces.lua")
  local s = {}

  --- Wait for a server's folds in the current buffer, and for what
  --- follows a first answer (the imports closing) to be over.
  ---@return boolean whether the buffer has them
  function s.ranges(timeout)
    vim.wait(timeout or 15000, function()
      return ranges.has(0)
    end, 50)
    t.wait(300)
    if not ranges.has(0) then
      -- (a note for whoever reads the log: is a server there, and what does
      -- it answer when asked now)
      local params = { textDocument = vim.lsp.util.make_text_document_params(0) }
      local seen = {}
      for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
        local answer, err = client:request_sync("textDocument/foldingRange", params, 5000, 0)
        local said = err
          or (answer and answer.err and vim.inspect(answer.err, { newline = " ", indent = "" }))
          or (answer and type(answer.result) == "table" and (#answer.result .. " ranges"))
          or tostring(answer and answer.result)
        seen[#seen + 1] = ("%s, asked now: %s"):format(client.name, said)
      end
      t.log(
        ("NOTE no folds from a server in %s after the wait. %s"):format(
          vim.fn.expand("%:t"),
          #seen > 0 and table.concat(seen, "; ") or "No server is attached to it."
        )
      )
    end
    return ranges.has(0)
  end

  --- Toggle the fold at a line, as a key for it would.
  function s.fold(l)
    vim.cmd(("normal! %dG"):format(l))
    ranges.toggle()
  end

  --- "first..last" of the closed fold a line is in; "-1..-1" if it is in none.
  function s.span(l)
    return vim.fn.foldclosed(l) .. ".." .. vim.fn.foldclosedend(l)
  end

  --- What the closed fold at a line reads as. (Without the blanks the row
  --- is filled with where 'fillchars' names no fill.)
  function s.text(l)
    return (vim.fn.foldtextresult(l):gsub(" +$", ""))
  end

  --- With everything open: toggle at a line, and check which lines closed
  --- and what they read as.
  function s.shape(name, l, span, text)
    vim.cmd("normal! zR")
    s.fold(l)
    t.check(name, s.span(l) .. " " .. s.text(vim.fn.foldclosed(l)), span .. " " .. text)
  end

  --- The pieces 'foldtext' is given for the closed fold at a line, each as
  --- `{ text, group }` with the topmost of the groups that colour it: a
  --- diagnostic's underline over that, where the server has a diagnostic
  --- there, is no colour of the piece (s.underlined tells of those).
  ---@param under? boolean each as `{ text, whether such an underline is on it }` instead
  function s.pieces(l, under)
    local got
    _G.crease_test_pieces = function()
      got = crease.foldtext()
      return got
    end
    local was = vim.wo.foldtext
    vim.wo[0][0].foldtext = "v:lua.crease_test_pieces()"
    vim.fn.foldtextresult(l)
    vim.wo[0][0].foldtext = was
    local out = {}
    for _, piece in ipairs(got or {}) do
      local group, underlined = piece[2], false
      if type(group) == "table" then
        local top = #group
        while top > 1 and group[top]:match("^DiagnosticUnderline") do
          top, underlined = top - 1, true
        end
        -- (drawn dim, the underline lies under the group that says so)
        underlined = underlined or (top > 1 and group[top - 1]:match("^DiagnosticUnderline") ~= nil)
        group = group[top]
      end
      -- (not `under and underlined or group`: that is the group where no underline is)
      if under then
        group = underlined
      end
      out[#out + 1] = { piece[1], group }
    end
    -- (the blanks a row is filled with are no piece of the line)
    local fill = got and got[#got]
    if fill and fill[1]:match("^ +$") and fill[2] == "Folded" then
      out[#out] = nil
    end
    return out
  end

  --- What of that fold line a diagnostic's underline is on: each stretch
  --- of it as text, in order.
  function s.underlined(l)
    local out, run = {}, nil
    for _, piece in ipairs(s.pieces(l, true)) do
      if piece[2] then
        run = (run or "") .. piece[1]
      elseif run then
        out[#out + 1], run = run, nil
      end
    end
    out[#out + 1] = run
    return out
  end

  --- The same as a table from each piece's text to its group (of two
  --- pieces with one text, the later).
  function s.groups(l)
    local out = {}
    for _, piece in ipairs(s.pieces(l)) do
      out[piece[1]] = piece[2]
    end
    return out
  end

  --- The pieces of the fold line for lines first..last that do not hold
  --- what stands at their place in the buffer.
  function s.unsound(buf, first, last)
    return pieces(buf, first, last, require("crease.line").build(buf, first, last))
  end

  --- The folds of a buffer no server folds (treesitter's): what closes
  --- when each line is toggled in turn, everything else open.
  local function toggled()
    local out, seen = {}, {}
    for l = 1, vim.fn.line("$") do
      if vim.fn.foldlevel(l) > 0 then
        vim.cmd("normal! zR")
        s.fold(l)
        local first, last = vim.fn.foldclosed(l), vim.fn.foldclosedend(l)
        if first > 0 and not seen[first .. ":" .. last] then
          seen[first .. ":" .. last] = true
          out[#out + 1] = { first, last }
        end
      end
    end
    vim.cmd("normal! zR")
    return out
  end

  --- The lines of a buffer no server folds whose fold level is not the one
  --- treesitter's own fold expression gives them. (The folds of such a
  --- buffer are found by closing them, and whatever closes would pass for
  --- a fold: this says they are treesitter's.)
  local function off_treesitter()
    local out = {}
    for l = 1, vim.fn.line("$") do
      local own = tonumber((vim.treesitter.foldexpr(l):match("%d+"))) or 0
      if vim.fn.foldlevel(l) ~= own then
        out[#out + 1] = ("line %d is at level %d, and at %d by treesitter's own folds"):format(
          l,
          vim.fn.foldlevel(l),
          own
        )
      end
    end
    return out
  end

  --- Whether treesitter's folds are there in a buffer no server folds:
  --- waited for, since the tree is parsed after the file is shown.
  function s.folded(timeout)
    return vim.wait(timeout or 5000, function()
      for l = 1, vim.fn.line("$") do
        if vim.fn.foldlevel(l) > 0 then
          return true
        end
      end
      return false
    end, 10)
  end

  --- Every fold of the current buffer, closed by the toggle's own path and
  --- its fold line read: the folds that do not close on exactly their own
  --- lines, the pieces that are out of place, and how many folds there are.
  --- (Where no server folds the buffer the folds are found by closing
  --- them, so each closes by that; their fold lines are read all the same.)
  function s.sweep()
    local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
    local unclosed, unsound, count = {}, {}, 0
    if not ranges.has(0) then
      unclosed = off_treesitter()
      for _, r in ipairs(toggled()) do
        count = count + 1
        vim.list_extend(unsound, s.unsound(buf, r[1], r[2]))
      end
      return unclosed, unsound, count
    end
    for _, r in ipairs(ranges.ranges(0)) do
      count = count + 1
      vim.cmd("normal! zR")
      local from, to = ranges.fold(buf, win, r[1] - 1, r[2] - 1)
      if not (from == r[1] and to == r[2] and require("crease.window.folds").close_exact(from, to)) then
        unclosed[#unclosed + 1] = r[1] .. ".." .. r[2]
      end
      vim.list_extend(unsound, s.unsound(buf, r[1], r[2]))
    end
    vim.cmd("normal! zR")
    return unclosed, unsound, count
  end

  --- The spans of the current buffer's folds, and of those among them
  --- that the server's answer alone does not give: what treesitter adds.
  function s.added()
    local function spans(list)
      local out = {}
      for _, r in ipairs(list) do
        out[#out + 1] = (r.s and r.s + 1 or r[1]) .. ".." .. (r.e and r.e + 1 or r[2])
      end
      return out
    end
    local answer = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
    local alone = {}
    for _, span in ipairs(spans(ranges.normalise(answer, vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.bo.filetype))) do
      alone[span] = true
    end
    local all = spans(ranges.ranges(0))
    return all, vim.tbl_filter(function(span)
      return not alone[span]
    end, all)
  end

  return s
end
