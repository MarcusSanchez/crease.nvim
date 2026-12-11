-- A session with a real server: a closed fold that only gopls makes (a
-- struct literal) is a line number to the session, and at the moment the
-- session is loaded that line is in another fold, gopls having yet to
-- answer. What is closed in the end is what was closed.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.suite({ dir = "go" }, function(t)
  local check = t.check
  if vim.fn.executable("gopls") == 0 then
    lib.skip("gopls is not installed")
  end
  --- A Neovim as the bench makes it, with the plugin set up.
  local function session(args)
    return lib.child({
      cwd = t.fixtures .. "/go",
      init = ("dofile(%q)\nrequire('crease').setup()\n"):format(here .. "/bench.lua"),
      args = args,
    })
  end
  local closed = [[
    local out = {}
    for _, fold in ipairs(require("crease.window.folds").closed(0)) do
      out[#out + 1] = fold.start .. ".." .. fold.stop
    end
    return table.concat(out, " ")
  ]]
  --- Wait for gopls' folds in the child, then until `want` is what is
  --- closed there (or ten seconds more), and a moment longer.
  local function folded(child, want)
    assert(
      vim.wait(60000, function()
        return child.lua("return require('crease.ranges').has(0)")
      end, 100),
      "gopls did not answer"
    )
    vim.wait(10000, function()
      return child.lua(closed) == want
    end, 50)
    t.wait(500)
    return child.lua(closed)
  end

  local first = session({ "main.go" })
  check("gopls' folds: the imports are closed", folded(first, "3..6"), "3..6")
  first.lua([[
    vim.cmd("normal! 27G")
    require("crease.ranges").toggle()
    vim.cmd("mksession! kept.vim")
  ]])
  check("a struct literal closed, and a session saved", {
    first.lua(closed),
    first.lua([[return (vim.fn.foldtextresult(26):gsub("%s+$", ""))]]),
    first.lua([[return vim.o.sessionoptions:find("folds", 1, true) ~= nil]]),
  }, { "3..6 26..29", "        c := Config{ ... }", true })
  first.stop()

  local second = session({ "-S", "kept.vim" })
  check("the session loaded: the imports and the literal are closed, and nothing else", {
    folded(second, "3..6 26..29"),
    second.lua([[return (vim.fn.foldtextresult(26):gsub("%s+$", ""))]]),
  }, { "3..6 26..29", "        c := Config{ ... }" })
  second.stop()
end)
