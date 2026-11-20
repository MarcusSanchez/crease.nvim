#!/usr/bin/env bash
# The runner, tested. tests/run.sh is run on the suites in tests/selftest,
# written to go wrong one way each, and its verdict and exit status are
# checked. Every other suite is only as good as what this proves: that a
# failure cannot come out as a pass.
#
#   tests/selftest.sh
#
# Needs nothing but Neovim: where a case wants a language server it
# arranges for one that is missing, or one that never answers.
set -u
here=$(cd "$(dirname "$0")" && pwd)
runner="$here/run.sh"

# a directory of this script's own, made and removed with the runner's care
mine=$(mktemp -d "${TMPDIR:-/tmp}/crease-selftest.XXXXXX") || mine=
if [[ -z $mine || ! -d $mine ]]; then
  echo "tests/selftest.sh: cannot make a temporary directory under ${TMPDIR:-/tmp}" >&2
  exit 2
fi
mine=$(cd "$mine" && pwd -P) || mine=
case $mine in
  */crease-selftest.*) ;;
  *) echo "tests/selftest.sh: unexpected temporary directory '$mine'" >&2; exit 2 ;;
esac
trap 'case $mine in */crease-selftest.*) rm -rf "$mine" ;; esac' EXIT
mkdir -p "$mine/tmp" "$mine/bin" "$mine/cwd"

export CREASE_TEST_SUITES="$here/selftest"
export CREASE_TEST_PLAIN="pass fail error empty syntax nobody twice prints callback late leave deadline spin spin_child skip skip_part breaks silenced own_dirs wait needs_bench"
export CREASE_TEST_BENCH="b_plain b_write b_zread b_unknown b_server"
unset CREASE_TEST_NO_SKIP CREASE_TEST_LIMIT
ok=0 bad=0

# The runner's output and exit status for the arguments given, then the
# verdict on them: `said` is a text the output must hold.
status= output=
runner() {
  output=$("$runner" "$@" 2>&1)
  status=$?
}
expect() { # case name, wanted exit status, wanted texts...
  local name=$1 want=$2 missing=
  shift 2
  for said in "$@"; do
    grep -qF -- "$said" <<< "$output" || missing="$missing [$said]"
  done
  if [[ $status -eq $want && -z $missing ]]; then
    ok=$((ok + 1))
    echo "ok      $name"
  else
    bad=$((bad + 1))
    echo "NOT OK  $name: exit status $status (want $want)${missing:+, not said:$missing}"
    sed 's/^/    | /' <<< "$output" | head -30
  fi
}
check() { # case name, a command that must succeed
  local name=$1
  shift
  if "$@"; then
    ok=$((ok + 1))
    echo "ok      $name"
  else
    bad=$((bad + 1))
    echo "NOT OK  $name"
  fi
}

# what a run says and how it ends ---------------------------------------------

runner pass
expect "a suite that passes" 0 "1 passed, 0 failed, 0 skipped"
runner fail
expect "a failing check" 1 "FAIL two: 1 (want 2)" "0 passed, 1 failed, 0 skipped"
runner pass fail
expect "one failure among suites that pass" 1 "1 passed, 1 failed, 0 skipped"
runner error
expect "an error in the body" 1 "ERROR:" "the body gave up" "0 passed, 1 failed"
runner empty
expect "a suite with no checks" 1 "ERROR: the suite ran no checks"
runner syntax
expect "a suite that does not parse" 1 "ERROR:" "0 passed, 1 failed"
runner twice
expect "two bodies in one file" 1 "calls lib.run() or lib.suite() once" "0 passed, 1 failed"
runner prints
expect "a suite whose Neovim prints" 1 "Neovim printed something" "a suite that talks" "0 passed, 1 failed"
runner callback
expect "an error in a callback" 1 "Neovim printed something" "raised in a callback" "0 passed, 1 failed"
runner late
expect "a failure due just after the last step" 1 "FAIL due just after the last step" "0 passed, 1 failed"
runner leave
expect "an error while Neovim quits" 1 "Neovim did not quit cleanly" "0 passed, 1 failed"
runner deadline
expect "a suite past its own deadline" 1 "ERROR: not finished after 1 seconds" "0 passed, 1 failed"
runner breaks
expect "line breaks in a name and a value forge nothing" 0 'a name\nDONE\nERROR: forged' "1 passed, 0 failed, 0 skipped"
runner silenced
expect "a silenced error is not a failure" 0 "1 passed, 0 failed, 0 skipped"
runner own_dirs
expect "a suite has its own directories and a started Neovim" 0 "1 passed, 0 failed, 0 skipped"

# suites the runner has to kill
export CREASE_TEST_LIMIT=2
runner spin
expect "a suite that never yields is killed" 1 "did not finish" "0 passed, 1 failed"
runner nobody
expect "a file that hands over no body" 1 "no result written" "0 passed, 1 failed"
gone() { ! kill -0 "$(cat "$1" 2>/dev/null)" 2>/dev/null; }
CREASE_SELFTEST_PID="$mine/child.pid" runner spin_child
expect "a suite killed with a process of its own running" 1 "did not finish" "0 passed, 1 failed"
check "and that process is not left running" gone "$mine/child.pid"
unset CREASE_TEST_LIMIT

# skips
runner skip
expect "a run where the only suite skipped" 1 "SKIP nothing to run it on" "0 passed, 0 failed, 1 skipped" "no suite ran in full"
runner pass skip
expect "a skip beside a pass does not fail the run" 0 "1 passed, 0 failed, 1 skipped"
runner pass skip_part
expect "a suite that skipped a part counts as skipped" 0 "SKIP this part cannot run here" "1 passed, 0 failed, 1 skipped"
CREASE_TEST_NO_SKIP=1 runner pass skip
expect "CREASE_TEST_NO_SKIP=1 makes a skip a failure" 1 "a skipped suite fails the run"

# what it is asked to run
runner nosuchsuite
expect "an unknown suite" 2 "usage:"
runner 'pas.'
expect "a name is not a pattern" 2 "usage:"
runner pass nosuchsuite
expect "an unknown suite among known ones" 2 "usage:"
runner --all pass
expect "a suite named after --all" 2 "usage:"
runner --nosuchflag
expect "an unknown flag" 2 "usage:"

# the bench tier ----------------------------------------------------------------

runner needs_bench
expect "a bench suite outside the bench" 1 "CREASE_FIXTURES is not set" "0 passed, 1 failed"
runner b_plain
expect "a bench suite runs in a copy of the fixtures" 0 "1 passed, 0 failed, 0 skipped"
runner b_write b_zread
expect "what one suite writes the next does not see" 0 "PASS the next suite sees the original" "2 passed, 0 failed, 0 skipped"
runner b_unknown
expect "a server the bench does not know" 1 "nosuchserver is not configured" "0 passed, 1 failed"

# gopls arranged: first missing, then a program that starts and never speaks.
# The PATH holds Neovim and the system's tools and nothing else.
ln -s "$(command -v nvim)" "$mine/bin/nvim"
if PATH="$mine/bin:/usr/bin:/bin" command -v gopls >/dev/null; then
  echo "        (not run: a missing server; gopls is among the system's tools here)"
else
  PATH="$mine/bin:/usr/bin:/bin" runner b_server
  expect "a server that is not installed skips the suite" 1 "SKIP gopls is not installed" "0 passed, 0 failed, 1 skipped"
fi
printf '#!/bin/sh\necho $$ > "%s"\nexec sleep 300\n' "$mine/mute.pid" > "$mine/bin/gopls"
chmod +x "$mine/bin/gopls"
PATH="$mine/bin:/usr/bin:/bin" runner b_server
expect "a server that never answers fails the suite" 1 "ERROR: gopls did not attach to main.go within 1 seconds" "0 passed, 1 failed"
check "and is not left running" gone "$mine/mute.pid"
rm -f "$mine/bin/gopls"

# what the runner leaves behind ---------------------------------------------------

# interrupted while a suite runs: Neovim goes with it, and its directory
export CREASE_SELFTEST_PID="$mine/nvim.pid"
TMPDIR="$mine/tmp" "$runner" wait >/dev/null 2>&1 &
runner_pid=$!
for _ in $(seq 1 100); do [[ -s $CREASE_SELFTEST_PID ]] && break; sleep 0.1; done
kill -TERM "$runner_pid" 2>/dev/null
wait "$runner_pid" 2>/dev/null
status=$? output=
expect "an interrupted run ends with status 130" 130
check "its Neovim is not left running" gone "$CREASE_SELFTEST_PID"
no_work_dirs() { ! /bin/ls "$1" | grep -q '^crease-tests\.'; }
check "its work directory is removed" no_work_dirs "$mine/tmp"

# no usable temporary directory: it stops, and removes nothing. This is run
# from a directory made for the purpose, because a runner that got this
# wrong removed the directory it was run from.
touch "$mine/cwd/still-here"
output=$(cd "$mine/cwd" && TMPDIR="$mine/no/such/dir" "$runner" pass 2>&1)
status=$?
expect "no temporary directory" 2 "cannot make a temporary directory"
check "and the directory it was run from is untouched" test -f "$mine/cwd/still-here"

echo
echo "$ok ok, $bad not ok"
[[ $bad -eq 0 ]]
