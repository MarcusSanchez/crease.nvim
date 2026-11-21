-- Fold shapes in a shell script, with treesitter: bash-language-server
-- gives no folds. `fi`, `done` and `esac` close the fold line.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
vim.lsp.enable("bashls")
lib.suite({ server = "bashls", dir = "sh", file = "script.sh", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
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
end)
