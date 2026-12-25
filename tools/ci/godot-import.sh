#!/usr/bin/env bash
# Import the project headless with the pinned editor and fail on any engine or script error (M0-03).
# The import runs under a time limit (#420): an import that does not end in time fails with the last
# file Godot reported, the stacks of all Godot threads (when gdb can attach), and no Godot process
# left behind. Linux only (setsid, ps, /proc).
# Usage: GODOT=/path/to/godot godot-import.sh [project_dir: default godot]
# COHORS_IMPORT_TIMEOUT: seconds before the import counts as hung (default 180).
set -uo pipefail

project_dir="${1:-godot}"
godot="${GODOT:?set GODOT to the pinned Godot .NET editor}"
limit="${COHORS_IMPORT_TIMEOUT:-180}"
if [[ ! "$limit" =~ ^[1-9][0-9]*$ ]]; then
	echo "::error::COHORS_IMPORT_TIMEOUT must be a positive number of seconds, not '$limit'"
	exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
log="$work/import.log"
mkfifo "$work/out"
tee "$log" <"$work/out" &
tee_pid=$!
# setsid gives Godot its own session and process group (the background child is not a group
# leader, so setsid does not fork and $! is Godot's pid and group id). Killing the group also
# kills anything Godot started.
setsid "$godot" --headless --path "$project_dir" --import >"$work/out" 2>&1 &
pid=$!

running() {
	local state
	state="$(ps -o stat= -p "$pid" 2>/dev/null)" || return 1
	[[ "$state" != Z* ]]
}

deadline=$((SECONDS + limit))
hung=0
while running; do
	if ((SECONDS >= deadline)); then
		hung=1
		break
	fi
	sleep 0.5
done

if ((hung)); then
	# The last progress line of the reimport task that names a file, not a step message.
	last_file="$(sed 's/\x1b\[[0-9;]*m//g' "$log" |
		sed -n 's/^\[ *[0-9]*% *\] reimport | \(.*\)$/\1/p' |
		grep -vE '^Started |\.\.\.$' | tail -n 1)"
	echo "::group::Stacks of all Godot threads (pid $pid)"
	if command -v gdb >/dev/null 2>&1; then
		# Without root, ptrace_scope=1 (Ubuntu) only lets a parent attach; CI runners have sudo.
		sudo_cmd=()
		[[ "$(cat /proc/sys/kernel/yama/ptrace_scope 2>/dev/null || echo 0)" != 0 ]] &&
			sudo -n true 2>/dev/null && sudo_cmd=(sudo -n)
		timeout 120 "${sudo_cmd[@]}" gdb -p "$pid" -batch -ex "thread apply all bt" 2>&1 ||
			echo "gdb could not read the stacks"
	else
		echo "gdb is not installed; thread states only:"
		for task in /proc/"$pid"/task/*; do
			echo "$(basename "$task") $(cat "$task/comm" 2>/dev/null) state=$(awk '{print $3}' "$task/stat" 2>/dev/null) wchan=$(cat "$task/wchan" 2>/dev/null)"
		done
	fi
	echo "::endgroup::"
	kill -TERM -- "-$pid" 2>/dev/null
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		pgrep -g "$pid" >/dev/null || break
		sleep 0.5
	done
fi
# Nothing of the group outlives the import, hung or not; then the pipe closes and tee ends.
kill -KILL -- "-$pid" 2>/dev/null
wait "$pid"
status=$?
wait "$tee_pid"

if ((hung)); then
	echo "::error::Godot headless import did not finish within ${limit}s; last file being imported: ${last_file:-unknown (no reimport line in the log)}"
	exit 124
fi
if [[ $status -ne 0 ]]; then
	echo "::error::Godot headless import exited with code $status"
	exit "$status"
fi
if grep -E '^(ERROR|SCRIPT ERROR|USER ERROR):' "$log" >/dev/null; then
	echo "::error::Godot headless import reported errors"
	grep -E -A2 '^(ERROR|SCRIPT ERROR|USER ERROR):' "$log"
	exit 1
fi
echo "Headless import OK"
