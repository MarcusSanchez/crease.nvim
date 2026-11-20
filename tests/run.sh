#!/usr/bin/env bash
# Headless test suites. Each one runs in its own Neovim, started with
# --clean, and prints PASS/FAIL lines.
#
#   tests/run.sh             # the suites that need nothing but Neovim
#   tests/run.sh --bench     # the ones that need language servers or parsers
#   tests/run.sh --all
#   tests/run.sh ranges      # one suite, of either kind
#
# The second kind run under tests/bench.lua (which says where servers and
# parsers come from), each in its own copy of tests/fixtures. A suite that
# lacks a server or a parser prints SKIP and does not fail the run, unless
# CREASE_TEST_NO_SKIP=1 says that everything has to run.
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
plain="setup languages ranges rules"
bench="probe_go probe_rust probe_parsers"

case ${1:-} in
  "") chosen=$plain ;;
  --bench) chosen=$bench ;;
  --all) chosen="$plain $bench" ;;
  *)
    chosen=
    for suite in $plain $bench; do [[ $suite == "$1" ]] && chosen=$1; done
    if [[ -z $chosen ]]; then
      echo "usage: tests/run.sh [--bench | --all | $(echo $plain $bench | tr ' ' '|')]" >&2; exit 2
    fi ;;
esac

# The work directory holds everything a run writes and is removed at the
# end. Nothing is removed that was not made here, by this name: with no
# usable TMPDIR, mktemp fails, and an empty path must never reach `rm -rf`
# by way of `cd ""`, which is the directory the run was started from.
work=$(mktemp -d "${TMPDIR:-/tmp}/crease-tests.XXXXXX") || work=
if [[ -z $work || ! -d $work ]]; then
  echo "tests/run.sh: cannot make a temporary directory under ${TMPDIR:-/tmp}" >&2
  exit 2
fi
# the real path: a server names files by it, whatever link led here
work=$(cd "$work" && pwd -P) || work=
case $work in
  */crease-tests.*) ;;
  *) echo "tests/run.sh: unexpected temporary directory '$work'" >&2; exit 2 ;;
esac
trap 'case $work in */crease-tests.*) rm -rf "$work" ;; esac' EXIT
passed=0 failed=0 skipped=0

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

run() { # suite name
  local name=$1 dir="$work/$1" log="$work/$1/result.log" out="$work/$1/nvim.out" limit
  mkdir -p "$dir"
  # nothing a suite writes outlives it or reaches the next one: its state,
  # data and cache directories are its own (and never the real ~/.local)
  export XDG_STATE_HOME="$dir/xdg/state" XDG_DATA_HOME="$dir/xdg/data" XDG_CACHE_HOME="$dir/xdg/cache"
  export CREASE_ROOT="$root" CREASE_SUITE="$here/$name.lua" CREASE_LOG="$log"
  if [[ " $bench " == *" $name "* ]]; then
    cp -R "$here/fixtures" "$dir/fixtures"
    (cd "$dir/fixtures" && CREASE_FIXTURES="$dir/fixtures" \
      exec nvim --clean -u "$here/bench.lua" --headless -c "$load" >"$out" 2>&1) &
    limit=180
  else
    (cd "$dir" && exec nvim --clean --headless --cmd "$prepend" -c "$load" >"$out" 2>&1) &
    limit=60
  fi
  local pid=$!
  for _ in $(seq 1 $((limit * 10))); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then
    # past its limit (macOS ships no `timeout`): killed, with the servers it
    # started, which a killed Neovim cannot shut down
    kill -9 "$pid" $(pgrep -P "$pid") 2>/dev/null
  fi
  wait "$pid" 2>/dev/null
  echo "== $name"
  [[ -f $log ]] && cat "$log"
  if [[ ! -f $log ]]; then
    echo "no result written"
  elif grep -qE '^(FAIL|ERROR)' "$log"; then
    :
  elif ! grep -qx 'DONE' "$log"; then
    echo "did not finish"
  elif grep -q '^SKIP' "$log"; then
    skipped=$((skipped + 1)); return
  else
    passed=$((passed + 1)); return
  fi
  failed=$((failed + 1))
  # what Neovim itself printed, for a suite that went wrong
  [[ -s $out ]] && sed 's/^/    | /' "$out" | head -40
}

for suite in $chosen; do run "$suite"; done
echo
echo "$passed passed, $failed failed, $skipped skipped"
[[ $failed -eq 0 ]] || exit 1
if [[ $skipped -gt 0 && ${CREASE_TEST_NO_SKIP:-} == 1 ]]; then
  echo "CREASE_TEST_NO_SKIP=1: a skipped suite fails the run"; exit 1
fi
