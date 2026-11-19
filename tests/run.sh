#!/usr/bin/env bash
# Headless test suites. Each one runs in a Neovim that loads nothing but
# this plugin (--clean) and prints PASS/FAIL lines.
#
#   tests/run.sh          # everything
#   tests/run.sh setup    # one suite (the names are in `suites` below)
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
suites="setup"
want=${1:-all}
if [[ $want != all ]] && ! grep -qw -- "$want" <<< "$suites"; then
  echo "usage: tests/run.sh [all | $(echo $suites | tr ' ' '|')]" >&2; exit 2
fi
work=$(mktemp -d "${TMPDIR:-/tmp}/crease-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT
# the suites' state never touches the real ~/.local
export XDG_STATE_HOME="$work/state" XDG_DATA_HOME="$work/data" XDG_CACHE_HOME="$work/cache"
status=0

run() { # suite name: a headless nvim, killed after 60s (macOS ships no `timeout`)
  local name=$1 log="$work/$1.log"
  (cd "$work" && CREASE_LOG="$log" exec nvim --clean --headless \
    --cmd "set rtp^=$root" -c "luafile $here/$name.lua" >/dev/null 2>&1) &
  local pid=$!
  for _ in $(seq 1 600); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  echo "== $name"
  if [[ -f $log ]]; then
    cat "$log"
    grep -qE '^(FAIL|ERROR)' "$log" && status=1
    grep -qx 'DONE' "$log" || { echo "did not finish"; status=1; }
  else
    echo "no result written"; status=1
  fi
}

for suite in $suites; do
  [[ $want == all || $want == "$suite" ]] && run "$suite"
done
exit $status
