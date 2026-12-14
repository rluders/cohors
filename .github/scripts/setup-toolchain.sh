#!/usr/bin/env bash
# Download, verify, and install the pinned Cohors toolchain on Linux x86_64 (ADR-015, M0-03):
# the Godot 4.8-stable .NET editor, its .NET export templates, and the .NET 10 SDK.
#
# Usage: setup-toolchain.sh
#   TOOLCHAIN_CACHE  directory for the downloaded archives (cached in CI). Default: ~/.cache/cohors-toolchain
#   TOOLCHAIN_DIR    directory the editor and SDK are extracted into.  Default: ~/.local/cohors-toolchain
#   GODOT_TEMPLATES  export-template root. Default: ~/.local/share/godot/export_templates
# Every archive is checked against its pinned checksum on every run, cached or not.
# On GitHub Actions the script exports GODOT, DOTNET_ROOT, and PATH for later steps.
set -euo pipefail

GODOT_VERSION="4.8-stable"
GODOT_TEMPLATE_DIR_NAME="4.8.stable.mono"
GODOT_RELEASE_URL="https://github.com/godotengine/godot-builds/releases/download/${GODOT_VERSION}"
GODOT_EDITOR_ZIP="Godot_v${GODOT_VERSION}_mono_linux_x86_64.zip"
GODOT_EDITOR_SHA256="f470bda737ca82c46049b8a94886f56242652b3d65e3dae40606a34a53d60324"
GODOT_TEMPLATES_TPZ="Godot_v${GODOT_VERSION}_mono_export_templates.tpz"
GODOT_TEMPLATES_SHA256="f2c760514f465d963bd50a213e3f13c8eac1dd225cd2ed1985f854e80ff79cfd"

DOTNET_SDK_VERSION="10.0.405"
DOTNET_SDK_TGZ="dotnet-sdk-${DOTNET_SDK_VERSION}-linux-x64.tar.gz"
DOTNET_SDK_URL="https://builds.dotnet.microsoft.com/dotnet/Sdk/${DOTNET_SDK_VERSION}/${DOTNET_SDK_TGZ}"
DOTNET_SDK_SHA512="04194d97c08e371b9a91fa0617ad23dc6b228d3f7c776201c01af1433d569f95f3f30c88c6617c3bbc70f54eb8b4c4333a8b02bdb3ec80fb684dce54e2a37da5"

cache_dir="${TOOLCHAIN_CACHE:-$HOME/.cache/cohors-toolchain}"
install_dir="${TOOLCHAIN_DIR:-$HOME/.local/cohors-toolchain}"
templates_root="${GODOT_TEMPLATES:-$HOME/.local/share/godot/export_templates}"
mkdir -p "$cache_dir" "$install_dir"

# fetch <url> <file> <algorithm: 256|512> <checksum>
fetch() {
	local url="$1" file="$cache_dir/$2" algo="$3" sum="$4"
	if [[ ! -f "$file" ]]; then
		echo "Downloading $2"
		curl --fail --location --retry 3 --silent --show-error --output "$file.part" "$url"
		mv "$file.part" "$file"
	fi
	echo "$sum  $file" | "sha${algo}sum" --check --strict -
}

fetch "$GODOT_RELEASE_URL/$GODOT_EDITOR_ZIP" "$GODOT_EDITOR_ZIP" 256 "$GODOT_EDITOR_SHA256"
fetch "$GODOT_RELEASE_URL/$GODOT_TEMPLATES_TPZ" "$GODOT_TEMPLATES_TPZ" 256 "$GODOT_TEMPLATES_SHA256"
fetch "$DOTNET_SDK_URL" "$DOTNET_SDK_TGZ" 512 "$DOTNET_SDK_SHA512"

echo "Installing .NET SDK $DOTNET_SDK_VERSION"
dotnet_root="$install_dir/dotnet"
rm -rf "$dotnet_root" && mkdir -p "$dotnet_root"
tar -xzf "$cache_dir/$DOTNET_SDK_TGZ" -C "$dotnet_root"

echo "Installing Godot $GODOT_VERSION .NET editor"
rm -rf "$install_dir/godot" && mkdir -p "$install_dir/godot"
unzip -q "$cache_dir/$GODOT_EDITOR_ZIP" -d "$install_dir/godot"
godot_bin="$(find "$install_dir/godot" -maxdepth 2 -type f -name 'Godot_v*_mono_linux.x86_64' | head -n 1)"
[[ -x "$godot_bin" ]] || { echo "Godot editor binary not found in $GODOT_EDITOR_ZIP" >&2; exit 1; }

echo "Installing export templates into $templates_root/$GODOT_TEMPLATE_DIR_NAME"
rm -rf "$templates_root/$GODOT_TEMPLATE_DIR_NAME" "$install_dir/templates"
mkdir -p "$templates_root"
unzip -q "$cache_dir/$GODOT_TEMPLATES_TPZ" -d "$install_dir"
mv "$install_dir/templates" "$templates_root/$GODOT_TEMPLATE_DIR_NAME"

if [[ -n "${GITHUB_ENV:-}" ]]; then
	{
		echo "GODOT=$godot_bin"
		echo "DOTNET_ROOT=$dotnet_root"
		echo "DOTNET_CLI_TELEMETRY_OPTOUT=1"
		echo "DOTNET_NOLOGO=1"
	} >> "$GITHUB_ENV"
	echo "$dotnet_root" >> "$GITHUB_PATH"
fi

"$dotnet_root/dotnet" --version
"$godot_bin" --headless --version
echo "GODOT=$godot_bin"
echo "DOTNET_ROOT=$dotnet_root"
