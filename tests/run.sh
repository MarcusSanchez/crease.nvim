#!/usr/bin/env bash
# Headless test suites. Each one runs in its own Neovim, started with
# --clean, and prints PASS/FAIL lines.
#
#   tests/run.sh               # the suites that need nothing but Neovim
#   tests/run.sh --bench       # the ones that need language servers or parsers
#   tests/run.sh --all
#   tests/run.sh ranges rules  # the suites named, of either kind
#
# The second kind run under tests/bench.lua (which says where servers and
# parsers come from), each in its own copy of tests/fixtures. A suite that
# lacks a server or a parser prints SKIP and does not fail the run, unless
# CREASE_TEST_NO_SKIP=1 says that everything has to run. A run in which
# no suite ran in full fails either way.
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
# Where the suites are, which they are, and how long one may take before it
# is killed. tests/selftest.sh points these at suites of its own, written to
# go wrong.
suites=${CREASE_TEST_SUITES:-$here}
plain=${CREASE_TEST_PLAIN-"setup start keys_plug help readme rockspec layout health standin languages ranges rules folds expr claim lifecycle reread rebuild chains toggle persist persist_treesitter persist_live persist_nested sessions caret caret_typed search unfold unfold_served typed keys stock flash_wiring supplements line line_colours line_kept line_diagnostics signs cells drawn foldtext helpers"}
bench=${CREASE_TEST_BENCH-"probe_go probe_rust probe_tsx probe_zig probe_c probe_cpp probe_lua probe_sh probe_python probe_json probe_yaml probe_toml probe_markdown probe_nix probe_nixd probe_proto probe_parsers live_go sources_go lifecycle_go lifecycle_rust rebuild_go toggle_go toggle_rust caret_go flash persist_rust reread_rust sessions_go supplements_parsers shapes_go shapes_rust shapes_tsx shapes_zig shapes_c shapes_cpp shapes_lua shapes_sh shapes_python shapes_json shapes_yaml shapes_toml shapes_markdown shapes_nix shapes_nixd shapes_proto"}
if [[ -n ${CREASE_TEST_SUITES+x}${CREASE_TEST_PLAIN+x}${CREASE_TEST_BENCH+x}${CREASE_TEST_LIMIT+x}${CREASE_TEST_QUICK+x} ]]; then
  # said out loud: left in someone's environment they would change what
  # `make test` runs without a word (CREASE_TEST_QUICK: a suite that
  # repeats itself runs once)
  echo "tests/run.sh: suites or limits taken from the environment (CREASE_TEST_*)"
fi
# only this script says where a bench suite's fixtures are
unset CREASE_FIXTURES

usage() {
  echo "usage: tests/run.sh [--bench | --all | suite ...]   suites: $plain $bench" >&2
  exit 2
}
chosen=
case ${1---} in
  --) [[ $# -eq 0 ]] || usage; chosen=$plain ;;
  --bench) [[ $# -eq 1 ]] || usage; chosen=$bench ;;
  --all) [[ $# -eq 1 ]] || usage; chosen="$plain $bench" ;;
  *)
    for want in "$@"; do
      known=
      for suite in $plain $bench; do [[ $suite == "$want" ]] && known=1; done
      [[ -n $known ]] || usage
      chosen="$chosen $want"
    done ;;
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
nvim_pid=
# Whatever still works in this run's directory is stopped: what a suite
# started and nobody stopped, and what that started in its turn. A
# language server's own helper (the build runner of zls) has no parent
# left to stop it once the server is killed, and goes on for days.
# Everything a suite starts works under the run's directory; this shell
# and what it runs itself do not.
sweep() {
  local line pid=
  # (as with the removal below: nothing is stopped by a name that was
  # not made here. An empty one would be the start of every directory.)
  case $work in
    */crease-tests.*) ;;
    *) return 0 ;;
  esac
  if command -v lsof >/dev/null 2>&1; then
    lsof -a -d cwd -Fpn 2>/dev/null
  else
    for line in /proc/[0-9]*; do
      echo "p${line#/proc/}"
      echo "n$(readlink "$line/cwd" 2>/dev/null)"
    done
  fi | while IFS= read -r line; do
    case $line in
      p*) pid=${line#p} ;;
      n"$work" | n"$work"/*) [[ -n $pid && $pid != "$$" ]] && kill -9 "$pid" 2>/dev/null ;;
    esac
  done
}
cleanup() {
  # interrupted mid-suite: the Neovim still running and the servers it started
  if [[ -n $nvim_pid ]] && kill -0 "$nvim_pid" 2>/dev/null; then
    kill -9 "$nvim_pid" $(pgrep -P "$nvim_pid") 2>/dev/null
  fi
  sweep
  case $work in */crease-tests.*) rm -rf "$work" ;; esac
}
# (ignored from the first one on: a second, CTRL-C pressed twice, would
# end the shell inside cleanup, or before it, and leave the rest undone)
trap cleanup EXIT
trap 'trap "" INT TERM HUP; exit 130' INT TERM HUP
passed=0 failed=0 skipped=0

# A suite does not silence errors. Under `silent!` (or the `emsg_silent`
# modifier) an error is not raised, not said and not kept among the
# messages: one raised by a callback of the plugin's while such a command
# runs (an autocommand as a window closes) would go unseen, and the suite
# would pass over it. `silent` hides what a command says and nothing
# else; an error a command may rightly end in is caught by name.
silences='(^|[^[:alnum:]_])sil(e|en|ent)?!|emsg_silent'
# (looked for in the suite's file; in every Lua file of helpers/, whatever
# its name: the library, the stand-in server and what else the suites
# load; and in every Lua file here that is not named as a suite: the
# bench's init)
helpers=("$here"/helpers/*.lua)
for file in "$here"/*.lua; do
  name=${file##*/}
  [[ " $plain $bench " == *" ${name%.lua} "* ]] || helpers+=("$file")
done

# The plugin joins the runtimepath and the suite is loaded from Lua, with the
# paths passed in the environment: they may hold spaces, or commas (escaped
# for 'runtimepath', which is a comma-separated list). A suite that fails
# to load (a syntax error) is logged and ends the run at once. The plugin is
# kept from starting by itself: a suite starts it when it means to, by
# setup(), and what it opens before that is read with no plugin.
# (tests/start.lua has it start by itself, in Neovims of its own.)
prepend='lua vim.g.loaded_crease = true; vim.o.runtimepath = vim.env.CREASE_ROOT:gsub(",", "\\,") .. "," .. vim.o.runtimepath'
load='lua local ok, err = pcall(dofile, vim.env.CREASE_SUITE)
  if not ok then
    local f = assert(io.open(vim.env.CREASE_LOG, "a"))
    f:write("ERROR: ", tostring(err), "\n")
    f:close()
    vim.cmd("qall!")
  end'

run() { # suite name
  local name=$1 dir="$work/$1" log="$work/$1/result.log" out="$work/$1/nvim.out" limit code
  mkdir -p "$dir/xdg/none"
  # Nothing a suite writes outlives it or reaches the next one, and nothing
  # of the machine's Neovim setup reaches the suite: its config, state, data
  # and cache directories are its own, and the system-wide ones (where a
  # distribution installs plugins and parsers) are an empty directory.
  export XDG_CONFIG_HOME="$dir/xdg/config" XDG_STATE_HOME="$dir/xdg/state"
  export XDG_DATA_HOME="$dir/xdg/data" XDG_CACHE_HOME="$dir/xdg/cache"
  export XDG_CONFIG_DIRS="$dir/xdg/none" XDG_DATA_DIRS="$dir/xdg/none"
  export CREASE_ROOT="$root" CREASE_SUITE="$suites/$name.lua" CREASE_LOG="$log"
  if [[ " $bench " == *" $name "* ]]; then
    cp -R "$here/fixtures" "$dir/fixtures"
    (cd "$dir/fixtures" && CREASE_FIXTURES="$dir/fixtures" \
      exec nvim --clean -u "$here/bench.lua" --headless -c "$load" >"$out" 2>&1) &
    limit=${CREASE_TEST_LIMIT:-180}
  else
    (cd "$dir" && exec nvim --clean --headless --cmd "$prepend" -c "$load" >"$out" 2>&1) &
    limit=${CREASE_TEST_LIMIT:-120}
  fi
  nvim_pid=$!
  for _ in $(seq 1 $((limit * 10))); do kill -0 "$nvim_pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$nvim_pid" 2>/dev/null; then
    # past its limit (macOS ships no `timeout`): killed, with the servers it
    # started, which a killed Neovim cannot shut down
    kill -9 "$nvim_pid" $(pgrep -P "$nvim_pid") 2>/dev/null
  fi
  wait "$nvim_pid" 2>/dev/null
  code=$?
  nvim_pid=
  # what is left of the processes the suite's Neovim started (the suite
  # lists them as it finishes): a server that never answered is still there
  [[ -s $log.children ]] && kill -9 $(cat "$log.children") 2>/dev/null
  # and of what those started, which no list has
  sweep
  echo "== $name"
  [[ -f $log ]] && cat "$log"
  if [[ ! -f $log ]]; then
    echo "no result written"
  elif grep -qE '^(FAIL|ERROR)' "$log"; then
    :
  elif grep -qE "$silences" "$suites/$name.lua" "${helpers[@]}"; then
    echo "the suite silences errors (silent!, emsg_silent): what is raised under those goes unseen"
  elif ! grep -qx 'DONE' "$log"; then
    echo "did not finish"
  elif ! grep -qx 'QUIT' "$log"; then
    echo "Neovim did not quit cleanly: an error in an exit autocommand stops the ones after it"
  elif [[ $code -ne 0 ]]; then
    echo "Neovim exited with status $code"
  elif [[ -s $out ]]; then
    # an error in a callback, a timer, an autocommand or a mapping does not
    # stop a suite: Neovim prints it and carries on. So does a warning.
    echo "Neovim printed something: a suite that passes is silent"
  elif grep -q '^SKIP' "$log"; then
    skipped=$((skipped + 1)); return
  else
    passed=$((passed + 1)); return
  fi
  failed=$((failed + 1))
  [[ -s $out ]] && awk '{ print "    | " $0 }' "$out" | head -40
}

for suite in $chosen; do run "$suite"; done
# The suites are done: what is left is to say so and to clear up, and no
# interruption cuts that short.
trap '' INT TERM HUP
echo
echo "$passed passed, $failed failed, $skipped skipped"
[[ $failed -eq 0 ]] || exit 1
if [[ $passed -eq 0 ]]; then
  echo "no suite ran in full"; exit 1
fi
if [[ $skipped -gt 0 && ${CREASE_TEST_NO_SKIP:-} == 1 ]]; then
  echo "CREASE_TEST_NO_SKIP=1: a skipped suite fails the run"; exit 1
fi
