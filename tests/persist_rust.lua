-- Closed folds survive leaving Neovim where a real server folds the file:
-- rust-analyzer answers seconds after the file is shown, and a fold of its
-- own (a wrapped signature) has nothing to close until then.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.suite({ dir = "rust" }, function(t)
  local check = t.check
  if vim.fn.executable("rust-analyzer") == 0 then
    lib.skip("rust-analyzer is not installed")
  end
  local path = t.fixtures .. "/rust/src/lib.rs"
  local state = vim.fn.stdpath("state") .. "/crease/" .. path:gsub("[/\\:]", "%%") .. ".json"

  --- A Neovim as the bench makes it, with the plugin set up, on the file.
  local function session()
    return lib.child({
      cwd = t.fixtures .. "/rust",
      init = ("dofile(%q)\nrequire('crease').setup()\n"):format(here .. "/bench.lua"),
      args = { "src/lib.rs" },
    })
  end
  local closed = [[
    local out = {}
    for _, fold in ipairs(require("crease.window.folds").closed(0)) do
      out[#out + 1] = fold.start .. ".." .. fold.stop
    end
    return table.concat(out, " ")
  ]]
  local answered = "return require('crease.ranges').has(0)"
  -- (a fold line fills its row with blanks)
  local line = [[return (vim.fn.foldtextresult(17):gsub("%s+$", ""))]]
  --- Wait for rust-analyzer's folds in the child, then until `want` is
  --- what is closed there (or ten seconds more).
  local function folded(child, want)
    assert(
      vim.wait(120000, function()
        return child.lua(answered)
      end, 100),
      "rust-analyzer did not answer"
    )
    vim.wait(10000, function()
      return child.lua(closed) == want
    end, 50)
    return child.lua(closed)
  end
  local function kept()
    if vim.fn.filereadable(state) == 0 then
      return "nothing"
    end
    -- (by their lines: one that still waits for the server is written
    -- before the ones that are closed)
    local entries = vim.json.decode(table.concat(vim.fn.readfile(state), "\n"))
    table.sort(entries, function(a, b)
      return a.start < b.start
    end)
    local out = {}
    for _, fold in ipairs(entries) do
      out[#out + 1] = fold.start .. ".." .. fold.stop
    end
    return table.concat(out, " ")
  end

  -- the first session folds the signature of `add` as a key would, and
  -- leaves
  local first = session()
  check("rust-analyzer's folds: the imports are closed", folded(first, "1..2"), "1..2")
  first.lua([[
    vim.cmd("normal! 18G")
    require("crease.ranges").toggle()
  ]])
  check("the wrapped signature, closed", {
    first.lua(closed),
    first.lua(line),
  }, { "1..2 17..22", "    pub fn add( ... ) -> Result<usize, fmt::Error> {" })
  first.stop()
  check("both are kept", kept(), "1..2 17..22")

  -- the second is left before rust-analyzer has answered
  -- (if it can be: on a file this small the server may be the quicker.
  -- The stand-in server's suite stages the same with a server that waits.)
  local second = session()
  local early = not second.lua(answered)
  second.stop()
  if early then
    check("left before rust-analyzer has answered: what was kept stays kept", kept(), "1..2 17..22")
  else
    t.skip("rust-analyzer had answered already: the early leave was not one")
  end

  -- the third waits for it
  local third = session()
  check("closed again once rust-analyzer has answered", {
    folded(third, "1..2 17..22"),
    third.lua(line),
  }, { "1..2 17..22", "    pub fn add( ... ) -> Result<usize, fmt::Error> {" })
  -- and opened by hand, it is no longer kept (once the watch for
  -- treesitter's rebuilds has ended: until then a rebuild closes it again)
  t.wait(2500)
  third.lua([[vim.cmd("normal! 17Gzo")]])
  third.stop()
  check("opened by hand, it is no longer kept", kept(), "1..2")
end)
