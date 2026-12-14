#!/usr/bin/env bash
# The runner, tested. tests/run.sh is run on the suites in tests/selftest,
# written to go wrong one way each, and its verdict and exit status are
# checked (and for what the suites load, a copy of it beside files of its
# own). Every other suite is only as good as what this proves: that a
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
mkdir -p "$mine/tmp" "$mine/bin" "$mine/exit3" "$mine/cwd"

# A PATH with Neovim, what the runner itself calls, and nothing else: the
# way to be sure no language server is found, wherever this machine keeps its
# tools.
for tool in nvim bash dirname mktemp seq sleep grep sed awk head cp mkdir rm pgrep cat; do
  where=$(command -v "$tool") || { echo "tests/selftest.sh: $tool is not on PATH" >&2; exit 2; }
  ln -s "$where" "$mine/bin/$tool"
done

export CREASE_TEST_SUITES="$here/selftest"
export CREASE_TEST_PLAIN="pass fail error empty syntax nobody twice prints callback late leave deadline returned spin spin_child spin_grandchild leave_grandchild after_grandchild skip skip_part breaks silenced silenced_short silenced_mods silent_raise silent_child own_dirs wait needs_bench child_noisy child_session child_session_said child_status child_left child_spin child_kept child_expected child_unfailing child_other own_kept health_said health_during health_raised health_error real_fixtures wait_elsewhere spin_elsewhere"
export CREASE_TEST_BENCH="b_plain b_write b_zread b_unknown b_server"
unset CREASE_TEST_NO_SKIP CREASE_TEST_LIMIT
ok=0 bad=0

# The runner's output and exit status for the arguments given. It is run
# from a directory made for it: a runner that once got its cleanup wrong
# removed the directory it was run from.
status= output=
runner() {
  output=$(cd "$mine/cwd" && "$runner" "$@" 2>&1)
  status=$?
}
expect() { # case name, wanted exit status, texts the output must hold...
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
    awk '{ print "    | " $0 }' <<< "$output" | head -30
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
gone() { # a file of process ids: all written, and all ended (given a moment)
  local pids pid alive
  pids=$(cat "$1" 2>/dev/null)
  [[ -n $pids ]] || return 1
  for _ in $(seq 1 20); do
    alive=
    for pid in $pids; do kill -0 "$pid" 2>/dev/null && alive=1; done
    [[ -z $alive ]] && return 0
    sleep 0.1
  done
  return 1
}
no_work_dirs() { # a directory the runner used as TMPDIR
  set -- "$1"/crease-tests.*
  [[ ! -e $1 ]]
}

# what a run says and how it ends ---------------------------------------------

runner pass
expect "a suite that passes" 0 "PASS tables alike" "1 passed, 0 failed, 0 skipped"
expect "the runner says when its suites come from the environment" 0 "taken from the environment"
runner fail
expect "a failing check" 1 "FAIL two: 1 (want 2)" "0 passed, 1 failed, 0 skipped"
expect "tables that differ fail" 1 "FAIL tables that differ"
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
runner health_said
expect "a notice while the health check is waited for" 1 "Neovim printed something" "said while the report is made" "0 passed, 1 failed"
runner health_during
expect "a notice while the health check runs" 1 "Neovim printed something" "said while the checks run" "0 passed, 1 failed"
runner health_error
expect "an error notified then, as a warning is" 1 "Neovim printed something" "an error said as the report is made" "0 passed, 1 failed"
runner health_raised
expect "an error raised while the health check's report is waited for" 1 "ERROR:" "raised while the report is waited for" "0 passed, 1 failed"
runner late
expect "a failure due just after the last step" 1 "FAIL due just after the last step" "0 passed, 1 failed"
runner leave
expect "an error while Neovim quits" 1 "PASS a name that says QUIT" "Neovim did not quit cleanly" "0 passed, 1 failed"
runner deadline
expect "a suite past its own deadline" 1 "ERROR: not finished after 1 seconds, seen at " "0 passed, 1 failed"
shaped() { grep -qE -- "$1" <<< "$output"; }
check "which says where it stands, innermost first: the wait, the suite's two lines, the body's call" \
  shaped '^ERROR: not finished after 1 seconds, seen at lib\.lua:[0-9]+ < deadline\.lua:5 < deadline\.lua:7 < lib\.lua:[0-9]+$'
runner returned
expect "one past its deadline in a call that lets nothing in, and back from its body since" 1 "ERROR: not finished after 1 seconds, seen after its body had returned" "0 passed, 1 failed"
runner breaks
roomy() { # the runner's limit for a suite of either kind is longer than the longest deadline a suite gives itself
  local longest shortest
  longest=$(grep -hoE '^end, [0-9]+\)' "$here"/*.lua | grep -oE '[0-9]+' | sort -n | tail -1)
  shortest=$(grep -oE 'limit=\$\{CREASE_TEST_LIMIT:-[0-9]+\}' "$runner" | grep -oE '[0-9]+\}' | grep -oE '[0-9]+' | sort -n | head -1)
  [[ -n $longest && -n $shortest && $((shortest * 1000)) -gt $longest ]]
}
check "the runner waits longer for a suite than the longest deadline a suite gives itself" roomy

expect "line breaks in a name and a value forge nothing" 0 'a name\nDONE\nERROR: forged' "1 passed, 0 failed, 0 skipped"
runner silenced
expect "a suite that silences errors" 1 "the suite silences errors" "0 passed, 1 failed"
runner silenced_short
expect "the same by the command's short name" 1 "the suite silences errors" "0 passed, 1 failed"
runner silenced_mods
expect "the same by the modifier" 1 "the suite silences errors" "0 passed, 1 failed"
runner silent_raise
expect "an error raised in a callback under a plain silent" 1 "raised as a window closed" "0 passed, 1 failed"
runner silent_child
expect "the same in a child Neovim" 1 "raised as a window closed" "0 passed, 1 failed"

# What the suites load is looked through as well: every Lua file of
# helpers/ beside the runner, and every one of the runner's own folder
# that is not named as a suite is. Here a copy of the runner stands
# beside two such files of its own, each named as suites of tests/selftest
# begin, and runs a suite of that folder. First neither file silences
# anything; then each does in its turn. Last, a third file, of helpers/,
# silences an error and has the very name of the suite that is run.
copy="$mine/copy/tests"
mkdir -p "$copy/helpers"
cp "$runner" "$copy/run.sh"
printf 'return {}\n' > "$copy/child.lua"
printf 'return {}\n' > "$copy/helpers/own.lua"
runner="$copy/run.sh" runner pass
expect "a copy of the runner passes a suite beside files of its own that silence nothing" 0 "1 passed, 0 failed, 0 skipped"
printf 'vim.cmd("silent! lua error()")\n' > "$copy/helpers/own.lua"
runner="$copy/run.sh" runner pass
expect "a file of helpers/ that silences errors" 1 "the suite silences errors" "0 passed, 1 failed"
printf 'return {}\n' > "$copy/helpers/own.lua"
printf 'vim.cmd("silent! lua error()")\n' > "$copy/child.lua"
runner="$copy/run.sh" runner pass
expect "the same in a file beside the runner that is no suite" 1 "the suite silences errors" "0 passed, 1 failed"
printf 'return {}\n' > "$copy/child.lua"
printf 'vim.cmd("silent! lua error()")\n' > "$copy/helpers/pass.lua"
runner="$copy/run.sh" runner pass
expect "and in a file of helpers/ that has the suite's own name" 1 "the suite silences errors" "0 passed, 1 failed"
# And under each name a file of the real helpers/ has: in the copy's
# folder a file of that name silences an error in its turn, the others
# silencing nothing, and the copy of the runner refuses each.
printf 'return {}\n' > "$copy/helpers/pass.lua"
tried=0 unseen=
for real in "$here"/helpers/*.lua; do
  [[ -e $real ]] || continue
  name=${real##*/} tried=$((tried + 1))
  printf 'vim.cmd("silent! lua error()")\n' > "$copy/helpers/$name"
  runner="$copy/run.sh" runner pass
  [[ $status -eq 1 ]] && grep -qF "the suite silences errors" <<< "$output" || unseen="$unseen $name"
  printf 'return {}\n' > "$copy/helpers/$name"
done
each() { [[ $tried -gt 0 && -z $unseen ]]; }
check "and in a file named as each of the real helpers is${unseen:+ (let through:$unseen)}" each

runner own_dirs
expect "a suite has its own directories and a started Neovim" 0 "1 passed, 0 failed, 0 skipped"

# a Neovim that does everything right and then exits 3
printf '#!/bin/sh\n"%s" "$@"\nexit 3\n' "$(command -v nvim)" > "$mine/exit3/nvim"
chmod +x "$mine/exit3/nvim"
PATH="$mine/exit3:$PATH" runner pass
expect "a Neovim that exits with a status" 1 "Neovim exited with status 3" "0 passed, 1 failed"

# suites the runner has to kill
CREASE_TEST_LIMIT=1 runner nobody
expect "a file that hands over no body" 1 "no result written" "0 passed, 1 failed"
CREASE_TEST_LIMIT=4 runner spin
expect "a suite that never yields is killed" 1 "PASS a name that says DONE" "did not finish" "0 passed, 1 failed"
CREASE_TEST_LIMIT=4 CREASE_SELFTEST_PID="$mine/child.pid" runner spin_child
expect "a suite killed with a process of its own running" 1 "did not finish" "0 passed, 1 failed"
check "and that process is not left running" gone "$mine/child.pid"
CREASE_TEST_LIMIT=4 CREASE_SELFTEST_PID="$mine/elsewhere_child.pid" runner spin_elsewhere
expect "a suite killed with a process of its own that works in another directory" 1 "did not finish" "0 passed, 1 failed"
check "nor is that process left running" gone "$mine/elsewhere_child.pid"
CREASE_TEST_LIMIT=4 CREASE_SELFTEST_PID="$mine/grandchild.pid" runner spin_grandchild
expect "a suite killed with a process running that one of its own started" 1 "did not finish" "0 passed, 1 failed"
check "and that one is not left running either" gone "$mine/grandchild.pid"
CREASE_SELFTEST_PID="$mine/left_grandchild.pid" runner leave_grandchild
expect "a suite that finishes with such a process running" 0 "1 passed, 0 failed, 0 skipped"
check "which is stopped for it" gone "$mine/left_grandchild.pid"
CREASE_SELFTEST_PID="$mine/between.pid" runner leave_grandchild after_grandchild
expect "and stopped before the next suite of the run begins" 0 "2 passed, 0 failed, 0 skipped"

# a suite's child Neovim is held to the same rules
runner child_noisy
expect "an error in a child Neovim's callback" 1 "a child Neovim had something to say" "raised in the child" "0 passed, 1 failed"
runner child_session
expect "a child Neovim started from a session, whose file Neovim announces" 0 "PASS named" "1 passed, 0 failed, 0 skipped"
runner child_session_said
expect "one that says something of its own as it starts" 1 "a child Neovim had something to say" "said as it started" "0 passed, 1 failed"
runner child_status
expect "a child Neovim that leaves with a status" 1 "a child Neovim left with status 4" "0 passed, 1 failed"
CREASE_SELFTEST_PID="$mine/left.pid" runner child_left
expect "a child Neovim the suite never stopped" 0 "1 passed, 0 failed, 0 skipped"
check "is stopped for it" gone "$mine/left.pid"
runner child_kept
expect "an error the plugin caught in a child Neovim as it left" 1 "the plugin in a child Neovim caught as it left [the staged failure: " "and was expected to catch []" "0 passed, 1 failed"
runner child_expected
expect "the same, where the suite says it is to happen" 0 "PASS stopped" "1 passed, 0 failed, 0 skipped"
runner child_unfailing
expect "an error the plugin was to catch in a child, and did not" 1 "caught as it left [], and was expected to catch [the staged failure: staged]" "0 passed, 1 failed"
runner child_other
expect "another error than the one expected, under its name" 1 "and was expected to catch [the staged failure: another]" "0 passed, 1 failed"
runner own_kept
expect "an error the plugin caught as the suite's own Neovim left" 1 "ERROR: the plugin caught an error as Neovim left, in the staged failure" "0 passed, 1 failed"
CREASE_TEST_LIMIT=4 CREASE_SELFTEST_PID="$mine/spun.pid" runner child_spin
expect "a suite killed with a child Neovim running" 1 "did not finish" "0 passed, 1 failed"
check "and the child is not left running" gone "$mine/spun.pid"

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
CREASE_TEST_PLAIN="pass own_dirs" CREASE_TEST_BENCH="b_plain" runner
expect "no arguments: the suites that need nothing" 0 "== pass" "== own_dirs" "2 passed, 0 failed, 0 skipped"
CREASE_TEST_PLAIN="pass own_dirs" CREASE_TEST_BENCH="b_plain" runner --bench
expect "--bench: the others" 0 "== b_plain" "1 passed, 0 failed, 0 skipped"
CREASE_TEST_PLAIN="pass own_dirs" CREASE_TEST_BENCH="b_plain" runner --all
expect "--all: both" 0 "== pass" "== own_dirs" "== b_plain" "3 passed, 0 failed, 0 skipped"
runner nosuchsuite
expect "an unknown suite" 2 "usage:"
runner 'pas.'
expect "a name is not a regular expression" 2 "usage:"
runner 'pas?'
expect "nor a glob" 2 "usage:"
runner pass nosuchsuite
expect "an unknown suite among known ones" 2 "usage:"
runner "" pass
expect "an empty name" 2 "usage:"
runner --all pass
expect "a suite named after --all" 2 "usage:"
runner --bench pass
expect "a suite named after --bench" 2 "usage:"
runner --nosuchflag
expect "an unknown flag" 2 "usage:"

# the bench tier ----------------------------------------------------------------

runner needs_bench
expect "a bench suite outside the bench" 1 "CREASE_FIXTURES is not set" "0 passed, 1 failed"
CREASE_FIXTURES="$here/fixtures" runner needs_bench
expect "even with fixtures named in the environment" 1 "CREASE_FIXTURES is not set" "0 passed, 1 failed"
runner real_fixtures
expect "a suite that names the repository's own fixtures itself" 1 "the suite would run in the repository's own fixtures" "0 passed, 1 failed"
runner b_plain
expect "a bench suite runs in a copy of the fixtures" 0 "1 passed, 0 failed, 0 skipped"
runner b_write b_zread
expect "what one suite writes the next does not see" 0 "PASS the next suite sees the original" "2 passed, 0 failed, 0 skipped"
runner b_unknown
expect "a server the bench does not know" 1 "nosuchserver is not configured" "0 passed, 1 failed"

# gopls arranged: first missing, then a program that starts and never speaks
PATH="$mine/bin" runner b_server
expect "a server that is not installed skips the suite" 1 "SKIP gopls is not installed" "0 passed, 0 failed, 1 skipped"
printf '#!/bin/sh\necho $$ > "%s"\nexec sleep 30\n' "$mine/mute.pid" > "$mine/bin/gopls"
chmod +x "$mine/bin/gopls"
PATH="$mine/bin" runner b_server
expect "a server that never answers fails the suite" 1 "ERROR: gopls did not attach to main.go within 1 seconds" "0 passed, 1 failed"
check "and is not left running" gone "$mine/mute.pid"
rm -f "$mine/bin/gopls"

# what the runner leaves behind ---------------------------------------------------

TMPDIR="$mine/tmp" runner pass b_plain
expect "a run in a temporary directory of its choosing" 0 "2 passed, 0 failed, 0 skipped"
check "which it removes when it is done" no_work_dirs "$mine/tmp"

# a temporary directory reached through a link: the run's directory is
# known by its real path, which is how what works in it is found
ln -s "$mine/tmp" "$mine/linked"
CREASE_SELFTEST_PID="$mine/linked_grandchild.pid" TMPDIR="$mine/linked" runner leave_grandchild
expect "a run whose temporary directory is reached through a link" 0 "1 passed, 0 failed, 0 skipped"
check "stops what a suite left running there" gone "$mine/linked_grandchild.pid"
check "and removes its directory" no_work_dirs "$mine/tmp"

# interrupted while a suite runs: Neovim goes with it, and the process the
# suite started, and the work directory.
# The runner is started by a Neovim, which starts a program with every
# signal as it comes. Started from this script it would not hear what the
# script itself was started not to hear: INT as a background command, HUP
# under nohup. The signal is sent to the runner alone, and the Neovim says
# how the runner ended: by its own word, by the signal, or not at all in
# five seconds (it is ended by TERM then, which leaves nothing behind).
cat > "$mine/interrupt.lua" <<'EOF'
local runner, cwd, pids, signal, suite, again = arg[1], arg[2], arg[3], arg[4], arg[5], arg[6]
local ended
local said, out = "", again == "late" and vim.uv.new_pipe() or nil
local _, pid = vim.uv.spawn(runner, { args = { suite }, cwd = cwd, stdio = { nil, out, nil } }, function(code, by)
  ended = { code, by }
end)
local function over()
  return ended ~= nil
end
if out then
  -- late: not before the run has said how it came out, which is the last
  -- thing it does before it clears up
  out:read_start(function(_, data)
    said = said .. (data or "")
  end)
  vim.wait(10000, function()
    return said:find(" passed, ", 1, true) ~= nil or over()
  end, 1)
else
  vim.wait(10000, function()
    return ((vim.uv.fs_stat(pids) or {}).size or 0) > 0
  end, 50)
end
vim.uv.kill(assert(pid, "the runner was not started"), "sig" .. signal:lower())
local function over_or_again()
  if not ended then
    vim.uv.kill(pid, "sig" .. signal:lower())
  end
  return ended ~= nil
end
if vim.wait(5000, again and over_or_again or over, again and 5 or 50) then
  io.write(("exit %d, signal %d\n"):format(ended[1], ended[2]))
else
  vim.uv.kill(pid, "sigterm")
  vim.wait(5000, over, 50)
  io.write("still running five seconds on\n")
end
EOF
for signal in INT TERM HUP; do
  export CREASE_SELFTEST_PID="$mine/nvim.$signal.pid"
  output=$(TMPDIR="$mine/tmp" nvim --clean --headless -l "$mine/interrupt.lua" "$runner" "$mine/cwd" "$CREASE_SELFTEST_PID" "$signal" wait 2>&1)
  status=$?
  expect "a run interrupted by $signal ends with status 130" 0 "exit 130, signal 0"
  check "its Neovim and the suite's own process are not left running" gone "$CREASE_SELFTEST_PID"
  check "its work directory is removed" no_work_dirs "$mine/tmp"
done

# Interrupted where the suite's Neovim and its process work in another
# directory than the run's. What is left over is looked for by where it
# works; these two are stopped as what the runner started.
export CREASE_SELFTEST_PID="$mine/elsewhere.pid"
output=$(TMPDIR="$mine/tmp" nvim --clean --headless -l "$mine/interrupt.lua" "$runner" "$mine/cwd" "$CREASE_SELFTEST_PID" TERM wait_elsewhere 2>&1)
status=$?
expect "a run interrupted while its Neovim works in another directory" 0 "exit 130, signal 0"
check "leaves neither that Neovim nor the suite's own process running" gone "$CREASE_SELFTEST_PID"
check "and removes its work directory" no_work_dirs "$mine/tmp"

# Interrupted again while it clears up, as by CTRL-C pressed twice: the
# clearing up goes on to its end. The signal is sent again every few
# milliseconds until the runner has ended.
for signal in INT TERM; do
  export CREASE_SELFTEST_PID="$mine/again.$signal.pid"
  mkdir "$mine/tmp.$signal"
  output=$(TMPDIR="$mine/tmp.$signal" nvim --clean --headless -l "$mine/interrupt.lua" "$runner" "$mine/cwd" "$CREASE_SELFTEST_PID" "$signal" wait again 2>&1)
  status=$?
  expect "a run interrupted by $signal again and again ends with status 130" 0 "exit 130, signal 0"
  check "its Neovim and the suite's own process stopped all the same" gone "$CREASE_SELFTEST_PID"
  check "and its work directory removed" no_work_dirs "$mine/tmp.$signal"
done
# And interrupted so as it ends by itself, its suite done: it clears up all
# the same, and its status is its own.
mkdir "$mine/tmp.late"
output=$(TMPDIR="$mine/tmp.late" nvim --clean --headless -l "$mine/interrupt.lua" "$runner" "$mine/cwd" "" TERM pass late 2>&1)
status=$?
expect "a run interrupted again and again as it ends by itself ends with its own status" 0 "exit 0, signal 0"
check "with its work directory removed" no_work_dirs "$mine/tmp.late"

# and what the suite's own process started in its turn
export CREASE_SELFTEST_PID="$mine/interrupted_grandchild.pid"
(cd "$mine/cwd" && TMPDIR="$mine/tmp" exec "$runner" spin_grandchild >/dev/null 2>&1) &
runner_pid=$!
for _ in $(seq 1 100); do [[ -s $CREASE_SELFTEST_PID ]] && break; sleep 0.1; done
kill -TERM "$runner_pid" 2>/dev/null
wait "$runner_pid" 2>/dev/null
status=$? output=
expect "a run interrupted while a process runs that a suite's own process started" 130
check "does not leave that one running" gone "$CREASE_SELFTEST_PID"

# a temporary directory of another name than the one asked for (a mktemp
# of this script's stands in): the runner stops, and uses none of it
mkdir -p "$mine/odd/bin" "$mine/odd/elsewhere"
printf '#!/bin/sh\necho "%s"\n' "$mine/odd/elsewhere" > "$mine/odd/bin/mktemp"
chmod +x "$mine/odd/bin/mktemp"
PATH="$mine/odd/bin:$PATH" runner pass
expect "a temporary directory of another name than was asked for" 2 "unexpected temporary directory"
unused() { [[ -d $1 ]] && set -- "$1"/* && [[ ! -e $1 ]]; }
check "which is there still, with nothing put in it" unused "$mine/odd/elsewhere"

# no usable temporary directory: it stops, and removes nothing
touch "$mine/cwd/still-here"
TMPDIR="$mine/no/such/dir" runner pass
expect "no temporary directory" 2 "cannot make a temporary directory"
check "and the directory it was run from is untouched" test -f "$mine/cwd/still-here"

echo
echo "$ok ok, $bad not ok"
[[ $bad -eq 0 ]]
