#!/usr/bin/env bash
# Stamps a development build version (#284) into this checkout, in every place check-version.sh
# reads: plugin.cfg, project.godot, the C# project, the macOS export preset, the native CMake project
# (numeric core) and a CHANGELOG.md section. Writes addons/cohors/build-info.txt with the version,
# commit and build date. With --commit, records the result as a local commit, because
# package-addon.sh packages `git archive HEAD`; the commit is never pushed.
# CI only: never run it in a checkout you push from.
# Usage: stamp-version.sh <version> <commit_sha> <build_date> [--commit]
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
version="${1:?version}"
commit="${2:?commit sha}"
date="${3:?build date}"
semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)-dev\.[1-9][0-9]*$'
[[ "$version" =~ $semver ]] || { echo "::error::'$version' is not a development version <x.y.z>-dev.<N>" >&2; exit 1; }
core="${version%%-*}"
short="${commit:0:7}"

# check-version.sh at the end proves every file now carries the version plugin.cfg carries.
# Portable to the BSD sed of the macOS runner: no `sed -i`, no GNU-only regex such as `\|`.
stamp() { sed "$2" "$root/$1" > "$root/$1.stamp" && mv "$root/$1.stamp" "$root/$1"; } # <file> <sed expression>
stamp godot/addons/cohors/plugin.cfg "s/^version=\"[^\"]*\"\$/version=\"$version\"/"
stamp godot/project.godot "s/^config\/version=\"[^\"]*\"\$/config\/version=\"$version\"/"
stamp godot/Cohors.csproj "s/<Version>[^<]*<\/Version>/<Version>$version<\/Version>/"
stamp godot/export_presets.cfg "s/^application\/short_version=\"[^\"]*\"\$/application\/short_version=\"$version\"/"
stamp godot/export_presets.cfg "s/^application\/version=\"[^\"]*\"\$/application\/version=\"$version\"/"
stamp native/CMakeLists.txt "s/^project(cohors_native VERSION [0-9][^ ]* /project(cohors_native VERSION $core /"

# check-version.sh wants a '## [<version>]' section: add one above the first version section.
awk -v v="$version" -v c="$short" '
	!done && /^## \[/ {
		print "## [" v "] - Development build"
		print ""
		print "Development build of commit " c ", not a release. Its changes are in the sections below."
		print ""
		done = 1
	}
	{ print }
	END { if (!done) exit 1 }
' "$root/CHANGELOG.md" > "$root/CHANGELOG.md.stamp" || {
	rm -f "$root/CHANGELOG.md.stamp"; echo "::error::CHANGELOG.md has no version section" >&2; exit 1; }
mv "$root/CHANGELOG.md.stamp" "$root/CHANGELOG.md"

cat > "$root/godot/addons/cohors/build-info.txt" <<INFO
Cohors development build: not a release, untested by hand, no support or upgrade guarantees.
version=$version
commit=$short
date=$date
INFO

stamped="$("$root/tools/release/check-version.sh")"
[[ "$stamped" == "$version" ]] || { echo "::error::plugin.cfg carries '$stamped' after stamping '$version'" >&2; exit 1; }

if [[ "${4:-}" == "--commit" ]]; then
	git -C "$root" add -- godot/addons/cohors/plugin.cfg godot/addons/cohors/build-info.txt \
		godot/project.godot godot/Cohors.csproj godot/export_presets.cfg native/CMakeLists.txt CHANGELOG.md
	git -C "$root" -c user.name="Cohors CI" -c user.email="ci@invalid" -c commit.gpgsign=false \
		commit -q --no-verify -m "Development build $version ($short)"
fi
echo "$version"
