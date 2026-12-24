#!/usr/bin/env bash
# Clean-install check (M7-04): a fresh project installs the package and boots the demo.
# Creates an empty project in a temp directory, unzips the package into it, copies the demo
# (which is not part of the addon), builds the C# assembly, imports headless, and runs the demo
# launcher for a few frames. Fails on any engine or script error.
# Usage: GODOT=/path/to/godot clean-install-check.sh <package.zip> [godot_project_dir: default godot]
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
zip="$(realpath "${1:?package zip}")"
src="$(realpath "${2:-$root/godot}")"
godot="${GODOT:?set GODOT to the pinned Godot .NET editor}"

proj="$(mktemp -d)"
trap 'rm -rf "$proj"' EXIT
version="$(unzip -p "$zip" addons/cohors/plugin.cfg | sed -n 's/^version="\([^"]*\)"$/\1/p')"

unzip -q "$zip" -d "$proj" || exit 1
[[ -f "$proj/addons/cohors/plugin.cfg" ]] || { echo "::error::package has no addons/cohors/plugin.cfg"; exit 1; }
# Only the addon and what a user writes themselves: the demo, a project file, and the C# project.
cp -R "$src/demo" "$proj/demo"
cp "$src/Cohors.csproj" "$src/Cohors.sln" "$src/icon.svg" "$src/icon.svg.import" "$proj/"
cp "$src/project.godot" "$proj/project.godot"
# The shared csproj compiles tests only in Debug; build Release like a user's export would.
(cd "$proj" && dotnet build Cohors.csproj --configuration Release) || exit 1

check_log() { # <label> <log>
	if grep -E '^(ERROR|SCRIPT ERROR|USER ERROR):' "$2" >/dev/null; then
		echo "::error::$1 reported errors"
		grep -E -A2 '^(ERROR|SCRIPT ERROR|USER ERROR):' "$2"
		exit 1
	fi
}
log="$(mktemp)"
"$godot" --headless --path "$proj" --import 2>&1 | tee "$log"
[[ ${PIPESTATUS[0]} -eq 0 ]] || { echo "::error::headless import failed"; exit 1; }
check_log "headless import" "$log"

# Boot: the project's main scene is the demo launcher. --quit-after leaves a few frames to run.
"$godot" --headless --path "$proj" --quit-after 60 2>&1 | tee "$log"
[[ ${PIPESTATUS[0]} -eq 0 ]] || { echo "::error::demo did not boot"; exit 1; }
check_log "demo boot" "$log"
echo "Clean install of cohors $version OK"
