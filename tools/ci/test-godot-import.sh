#!/usr/bin/env bash
# Tests for godot-import.sh with a fake GODOT (#420): a hung import is retried once with a warning,
# then fails within the time limit, names the last file and leaves no process behind; exit codes
# and error lines still fail.
# Needs no engine. Usage: test-godot-import.sh
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
script="$root/tools/ci/godot-import.sh"
failures=0
ok()   { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; failures=$((failures + 1)); }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# fake <name> <body>: a fake Godot that runs <body> after printing the progress lines of a real one.
fake() {
	cat >"$work/$1" <<EOF
#!/usr/bin/env bash
printf '[   0%% ] \e[90m\e[1mreimport\e[22m | Started (Re)Importing Assets (43 steps)\e[39m\e[0m\n'
printf '[   4%% ] \e[90m\e[1mreimport\e[22m | Preparing files to reimport...\e[39m\e[0m\n'
printf '[   6%% ] \e[90m\e[1mreimport\e[22m | orange.png\e[39m\e[0m\n'
$2
EOF
	chmod +x "$work/$1"
}

# Hangs like CI did: the reimport line repeats every second, and a child keeps running too.
fake hang 'sleep 600 & echo $! >> "'"$work"'/child.pid"
echo $$ >> "'"$work"'/godot.pid"
while :; do printf "[   9%% ] reimport | light.png\n"; sleep 1; done'
alive() { local p; for p in $(cat "$1"); do kill -0 "$p" 2>/dev/null && return 0; done; return 1; }
start=$SECONDS
out="$(COHORS_IMPORT_TIMEOUT=3 GODOT="$work/hang" "$script" "$work" 2>&1)"
status=$?
elapsed=$((SECONDS - start))
check "a hung import fails with exit code 124" '[[ $status -eq 124 ]]'
check "a hung import is retried once, with a warning" '[[ $(wc -l <"$work/godot.pid") -eq 2 ]] && [[ $(grep -c "^::warning::.*light.png.*retrying once" <<<"$out") -eq 1 ]]'
check "a hung import fails within two limits (${elapsed}s for 2 x 3s)" '((elapsed <= 60))'
check "the error names the last file" 'grep -q "::error::.*within 3s; last file being imported: light.png$" <<<"$out"'
check "the import output is still streamed" 'grep -q "orange.png" <<<"$out"'
check "the stacks are printed" 'grep -q "^::group::Stacks of all Godot threads" <<<"$out"'
check "no hung Godot is left" '! alive "$work/godot.pid"'
check "no process Godot started is left" '! alive "$work/child.pid"'

# Hangs on the first attempt only, as the engine deadlock does: the retry passes, with the warning.
fake flaky 'if [[ ! -e "'"$work"'/flaky.once" ]]; then touch "'"$work"'/flaky.once"; while :; do sleep 1; done; fi
printf "[ DONE ] reimport\n"'
out="$(COHORS_IMPORT_TIMEOUT=3 GODOT="$work/flaky" "$script" "$work" 2>&1)"
status=$?
check "an import that hangs once passes on the retry" '[[ $status -eq 0 ]] && grep -q "Headless import OK" <<<"$out"'
check "the passing retry still warns about the hang" 'grep -q "^::warning::Godot headless import hung for 3s" <<<"$out"'

fake ok 'printf "[ DONE ] reimport\n"; exit 0'
out="$(GODOT="$work/ok" "$script" "$work" 2>&1)"
status=$?
check "a clean import passes" '[[ $status -eq 0 ]] && grep -q "Headless import OK" <<<"$out"'

fake code 'exit 3'
GODOT="$work/code" "$script" "$work" >/dev/null 2>&1
status=$?
check "the Godot exit code is kept" '[[ $status -eq 3 ]]'

fake errors 'echo "ERROR: Failed loading resource: res://missing.png."; exit 0'
out="$(GODOT="$work/errors" "$script" "$work" 2>&1)"
status=$?
check "an error line fails the import" '[[ $status -eq 1 ]] && grep -q "::error::Godot headless import reported errors" <<<"$out"'

COHORS_IMPORT_TIMEOUT=soon GODOT="$work/ok" "$script" "$work" >/dev/null 2>&1
status=$?
check "a malformed limit is rejected" '[[ $status -eq 2 ]]'

if ((failures)); then
	echo "$failures test(s) failed"
	exit 1
fi
echo "All godot-import.sh tests passed"
