#!/bin/bash
set -u
here=$(cd "$(dirname "$0")" && pwd)
verify=${VERIFY:-$here/../bin/verify}
failures=0

check() {
  local name=$1 want_status=$2 want_first=$3 want_text=$4
  shift 5
  local out status first
  out=$("$verify" "$@" 2>&1)
  status=$?
  first=${out%%$'\n'*}
  if [[ $status == "$want_status" && $first == "$want_first"* && $out == *"$want_text"* ]]; then
    echo "ok    $name"
  else
    echo "FAIL  $name: status=$status (want $want_status), first line: $first (want $want_first...)"
    failures=$((failures + 1))
  fi
  local block
  block=$(sed -n 's/^pane: \(block:[0-9a-f-]*\).*/\1/p' <<<"$out")
  if [[ -n $block ]]; then rex block close "$block" || failures=$((failures + 1)); fi
}

check "success"                 0   "PASS"        "hello"       -- echo hello
check "silent success is named" 0   "PASS"        "(no output)" -- true
check "exit 7"                  1   "FAIL exit=7" "boom"        -- sh -c 'echo boom; exit 7'
check "exit 1 is a failure"     1   "FAIL exit=1" "(no output)" -- sh -c 'exit 1'
check "timeout is not failure"  124 "TIMEOUT"     "still running" -- --for 2s sleep 20
check "missing command"         1   "FAIL exit=127" "not found" -- no_such_command_xyz
check "command keeps its flags" 0   "PASS"        "--for"       -- echo --for 2s
check "runs in caller's folder" 0   "PASS"        "$PWD"        -- pwd
check "bad duration"            126 "NOT STARTED" "--for"       -- --for soon true
check "no command"              126 "NOT STARTED" "usage"       --

if ((failures)); then echo "$failures failed"; exit 1; fi
echo "all passed"
