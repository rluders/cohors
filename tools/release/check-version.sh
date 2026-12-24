#!/usr/bin/env bash
# Fails unless every place that carries the version agrees with the release tag (M7-04).
# plugin.cfg is the source of truth; project.godot, the C# project, the native CMake project, and
# CHANGELOG.md must match it, and the tag must be v<version> (docs/release.md, ADR-023).
# Usage: check-version.sh [tag]    (no tag: only checks that the files agree)
# Prints the version on success.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"

version="$(sed -n 's/^version="\([^"]*\)"$/\1/p' "$root/godot/addons/cohors/plugin.cfg")"
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-[0-9A-Za-z.-]+)?$'
[[ "$version" =~ $semver ]] || { echo "::error::plugin.cfg version '$version' is not SemVer" >&2; exit 1; }

fail=0
expect() { # <label> <actual>
	if [[ "$2" != "$version" ]]; then
		echo "::error::$1 is '$2', plugin.cfg says '$version'" >&2
		fail=1
	fi
}
expect "godot/project.godot config/version" \
	"$(sed -n 's/^config\/version="\([^"]*\)"$/\1/p' "$root/godot/project.godot")"
expect "godot/Cohors.csproj <Version>" \
	"$(sed -n 's/.*<Version>\([^<]*\)<\/Version>.*/\1/p' "$root/godot/Cohors.csproj")"
# CMake's project(VERSION) accepts only numeric components, so it carries the version core
# (0.1.0 for 0.1.0-rc.1); the other files carry the full version.
core="${version%%-*}"
cmake_version="$(sed -n 's/^project(cohors_native VERSION \([0-9][^ ]*\) .*/\1/p' "$root/native/CMakeLists.txt")"
if [[ "$cmake_version" != "$core" ]]; then
	echo "::error::native/CMakeLists.txt project VERSION is '$cmake_version', expected '$core' (the numeric core of '$version')" >&2
	fail=1
fi
for key in application/short_version application/version; do
	expect "godot/export_presets.cfg macOS $key" \
		"$(sed -n "s|^$key=\"\([^\"]*\)\"\$|\1|p" "$root/godot/export_presets.cfg" | tail -1)"
done
grep -Eq "^## \[$version\]" "$root/CHANGELOG.md" || {
	echo "::error::CHANGELOG.md has no '## [$version]' section" >&2
	fail=1
}

if [[ -n "${1:-}" && "$1" != "v$version" ]]; then
	echo "::error::tag '$1' does not match plugin.cfg version 'v$version'" >&2
	fail=1
fi
[[ $fail -eq 0 ]] || exit 1
echo "$version"
