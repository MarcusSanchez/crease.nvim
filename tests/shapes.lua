-- What the suites of fold shapes share: fold where a line is, and say
-- which lines closed and what the closed fold reads as. A suite gets
-- these by `dofile(here .. "/shapes.lua")(t)`.
---@param t tests.Helpers
return function(t)
  local crease = require("crease")
  local ranges = require("crease.ranges")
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
  --- `{ text, group }` with the topmost of the groups that colour it.
  function s.pieces(l)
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
      local group = piece[2]
      out[#out + 1] = { piece[1], type(group) == "table" and group[#group] or group }
    end
    -- (the blanks a row is filled with are no piece of the line)
    if out[#out] and out[#out][1]:match("^ +$") and out[#out][2] == "Folded" then
      out[#out] = nil
    end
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

  return s
end
