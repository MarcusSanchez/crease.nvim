-- Fold shapes in a shell script, with treesitter: bash-language-server
-- gives no folds. `fi`, `done` and `esac` close the fold line.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
vim.lsp.enable("bashls")
lib.suite({ server = "bashls", dir = "sh", file = "script.sh", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  if not vim.treesitter.language.add("bash") then
    lib.skip("no treesitter parser for bash")
  end
  t.wait(1500)
  check("folds are treesitter's (no server ranges)", ranges.has(0), false)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.shape("a function", 7, "6..9", "usage() { ... }")
  s.shape(
    "an if with elif and else, which is one fold here",
    14,
    "13..19",
    "  if [[ -d $dir ]]; then ... elif [[ -f $dir ]]; then ... else ... fi"
  )
  s.shape("a for loop", 21, "20..22", '  for f in "$dir"/*; do ... done')
  s.shape("a while loop, with what follows its done", 24, "23..25", "  while read -r line; do ... done < /dev/null")
  s.shape("a case", 27, "26..33", "  case $dir in ... esac")
  s.shape("a heredoc", 35, "34..37", "  cat <<EOT ...")
  s.shape("a function, from a line of it that is in nothing smaller", 12, "11..41", "main() { ... }")
  vim.cmd("normal! zR")

  --- A script of the lines beside the fixture, shown, folded by treesitter.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.folded(), name .. ": no folds from treesitter")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer script.sh")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: a condition wrapped before its
  -- `then`, a `do` on the line under its head, an until loop, a function
  -- whose body is a subshell
  local buf = file("more.sh", {
    "#!/usr/bin/env bash", --        1
    "", --                           2
    "check() {", --                  3
    '  if [ -n "$1" ] &&', --        4
    '     [ -d "$1" ]', --           5
    "  then", --                     6
    "    echo dir", --               7
    "  fi", --                       8
    "  while read -r line", --       9
    "  do", --                      10
    '    echo "$line"', --          11
    "  done", --                    12
    '  until [ "$n" -gt 3 ]; do', -- 13
    "    n=$((n + 1))", --          14
    "  done", --                    15
    '  case "$1" in', --            16
    "    a|b)", --                  17
    "      echo ab", --             18
    "      ;;", --                  19
    "  esac", --                    20
    "}", --                         21
    "", --                          22
    "run() (", --                   23
    "  cd /tmp", --                 24
    "  ls", --                      25
    ")", --                         26
  })
  check("the file is folded by treesitter, with no ranges from a server", {
    ranges.has(buf),
    vim.fn.foldlevel(4) > 0,
  }, { false, true })
  s.shape("a condition wrapped before its then", 7, "4..8", '  if [ -n "$1" ] && ... then ... fi')
  s.shape("a do on the line under its head is not gone on with", 11, "9..12", "  while read -r line ... done")
  s.shape("an until loop", 14, "13..15", '  until [ "$n" -gt 3 ]; do ... done')
  s.shape("a case, from one of its patterns", 18, "16..20", '  case "$1" in ... esac')
  s.shape("a function, from its own line", 3, "3..21", "check() { ... }")
  s.shape("a function whose body is a subshell", 24, "23..26", "run() ( ... )")
  -- where treesitter folds nothing the toggle says so, as Vim says it
  vim.cmd("normal! zR")
  function _G.crease_test_fold()
    s.fold(22)
  end
  local ok, said = pcall(vim.api.nvim_exec2, "lua crease_test_fold()", { output = true })
  check("a toggle on a line in no fold: Vim's own error", { ok, (tostring(said):gsub("^.-Vim%(lua%):", "")) }, {
    false,
    "E490: No fold found",
  })
  local _, unsound, count = s.sweep()
  check("every fold line of the file reads as what is in the buffer", { count > 5, unsound }, { true, {} })
  done(buf, "more.sh")
end)
