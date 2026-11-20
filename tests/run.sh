#!/usr/bin/env bash
# Headless test suites. Each one runs in a Neovim that loads nothing but
# this plugin (--clean) and prints PASS/FAIL lines.
#
#   tests/run.sh          # everything
#   tests/run.sh setup    # one suite (the names are in `suites` below)
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
suites="setup languages ranges rules"
want=${1:-all}
known=no
for suite in $suites; do [[ $suite == "$want" ]] && known=yes; done
if [[ $want != all && $known == no ]]; then
  echo "usage: tests/run.sh [all | $(echo $suites | tr ' ' '|')]" >&2; exit 2
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/crease-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT
# the suites' state never touches the real ~/.local
export XDG_STATE_HOME="$work/state" XDG_DATA_HOME="$work/data" XDG_CACHE_HOME="$work/cache"
status=0

# The plugin joins the runtimepath and the suite is loaded from Lua, with the
# paths passed in the environment: they may hold spaces, or commas (escaped
# for 'runtimepath', which is a comma-separated list). A suite that fails
# to load (a syntax error) is logged and ends the run at once.
prepend='lua vim.o.runtimepath = vim.env.CREASE_ROOT:gsub(",", "\\,") .. "," .. vim.o.runtimepath'
load='lua local ok, err = pcall(dofile, vim.env.CREASE_SUITE)
  if not ok then
    local f = assert(io.open(vim.env.CREASE_LOG, "a"))
    f:write("ERROR: ", tostring(err), "\n")
    f:close()
    vim.cmd("qall!")
  end'

run() { # suite name: a headless nvim, killed after 60s (macOS ships no `timeout`)
  local name=$1 log="$work/$1.log"
  (cd "$work" && CREASE_ROOT="$root" CREASE_SUITE="$here/$name.lua" CREASE_LOG="$log" \
    exec nvim --clean --headless --cmd "$prepend" -c "$load" >/dev/null 2>&1) &
  local pid=$!
  for _ in $(seq 1 600); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  echo "== $name"
  if [[ ! -f $log ]]; then
    echo "no result written"; status=1
    return
  fi
  cat "$log"
  if grep -qE '^(FAIL|ERROR)' "$log"; then
    status=1
  elif ! grep -qx 'DONE' "$log"; then
    echo "did not finish"; status=1
  fi
}

for suite in $suites; do
  [[ $want == all || $want == "$suite" ]] && run "$suite"
done
exit $status
