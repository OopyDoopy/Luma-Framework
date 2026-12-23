#!/bin/sh
# SYNOPSIS
#     Package a Luma game mod locally, as package.ps1 does on Windows.
#
# DESCRIPTION
#     Produces the same layout the CI ships: a zip containing the mod's dxgi.dll
#     at the root plus a "Luma/" folder (the shaders mount, filtered to this project),
#     with the project-level (Core/Textures) folders only included when the
#     project opts in via UseLumaFastNoise, plus the runtime DLLs the project
#     needs (d3dcompiler_47.dll, NGX DLSS and the FidelityFX DX12 dlls for FSR 4
#     when opted in).
#     package.ps1 is its counterpart for Windows: keep the two in sync.
#
# EXAMPLE
#     Scripts/package.sh -Project "Final Fantasy XV" -Config "Development-Release" -Platform "x64"
#     Scripts/package.sh -Project "Metro Redux" -Config "Publishing-Release" -Platform "x64"
set -eu

fail() {
	echo "package.sh: $*" >&2
	exit 1
}

project=""
config="Development-Release"
platform="x64"
out_dir=""
addon_path=""

while [ "$#" -gt 0 ]; do
	[ "$#" -ge 2 ] || fail "$1 needs a value"
	case "$1" in
	-Project) project="$2" ;;
	-Config) config="$2" ;;
	-Platform) platform="$2" ;;
	-OutDir) out_dir="$2" ;;
	-AddonPath) addon_path="$2" ;;
	*) fail "unknown option $1 (use -Project, -Config, -Platform, -OutDir, -AddonPath)" ;;
	esac
	shift 2
done

[ -n "$project" ] || fail "-Project is required"

case "$config" in
Development-Debug | Development-Release | Test-Release | Publishing-Release) ;;
*) fail "-Config must be Development-Debug, Development-Release, Test-Release or Publishing-Release" ;;
esac

case "$platform" in
x64 | Win32) ;;
*) fail "-Platform must be x64 or Win32" ;;
esac

repo="$(cd "$(dirname "$0")/.." && pwd)"

project_dir=""
for name in "Source/Games/$project" "Source/Games/_$project" "Source/$project"; do
	if [ -d "$repo/$name" ]; then
		project_dir="$repo/$name"
		break
	fi
done
[ -n "$project_dir" ] || fail "Project folder not found (or no vcxproj): Source/Games/$project"

# The vcxproj filename doesn't always match the display name (e.g. _Template, _Generic Mod)
vcxproj=""
for file in "$project_dir"/*.vcxproj; do
	if [ -f "$file" ]; then
		vcxproj="$file"
		break
	fi
done
[ -n "$vcxproj" ] || fail "Project folder not found (or no vcxproj): $project_dir"

# Feature opt-ins, mirroring the CI scan
enabled() {
	if grep -q -i -E "<$1>[[:space:]]*true[[:space:]]*</$1>" "$vcxproj"; then
		echo true
	else
		echo false
	fi
}

use_fast_noise="$(enabled UseLumaFastNoise)"
use_dxp="$(enabled UseLumaDXP)"
use_ngx="$(enabled UseLumaNGX)"
use_fsr="$(enabled UseLumaFSR)"
use_xess="$(enabled UseLumaXeSS)"

use_fsr4=false
if "$use_fsr"; then
	use_fsr4="$(enabled UseLumaFSR4)"
fi

use_sr_bridge=false
if [ "$platform" = Win32 ]; then
	use_sr_bridge="$(enabled UseLumaSRBridge)"
fi

echo "Opt-ins: UseLumaFastNoise=$use_fast_noise UseLumaDXP=$use_dxp UseLumaNGX=$use_ngx UseLumaFSR4=$use_fsr4 UseLumaXeSS=$use_xess UseLumaSRBridge=$use_sr_bridge"

# Locate the mod's dxgi.dll. When packaging runs from CMake's package target the
# exact build output is passed in (-AddonPath); standalone runs look in the
# solution output, "Binaries/<platform>-<config>/<ProjectName>/".
addon=""
if [ -n "$addon_path" ] && [ -f "$addon_path" ]; then
	addon="$addon_path"
else
	for name in "${project_dir##*/}" "$project" "_$project"; do
		candidate="$repo/Binaries/$platform-$config/$name/dxgi.dll"
		if [ -f "$candidate" ]; then
			addon="$candidate"
			break
		fi
	done
fi
[ -n "$addon" ] || fail "dxgi.dll not found for '$project' (build the project first)"
echo "Using mod: $addon"

# Zip name, mirroring the CI
zip_name="Luma-$project"
case "$config" in
Test-Release) zip_name="$zip_name-Test" ;;
Development-Release) zip_name="$zip_name-Dev" ;;
Development-Debug) zip_name="$zip_name-Dev-Dbg" ;;
esac
if [ "$platform" = Win32 ]; then
	zip_name="$zip_name-x32"
fi
zip_name="$(printf '%s' "$zip_name" | tr ' ' '_').zip"

# Temp staging dir (unique per run, in the system temp so interrupted builds
# don't pollute the repo tree)
staging="$(mktemp -d "${TMPDIR:-/tmp}/Luma-Package-XXXXXX")"
trap 'rm -rf "$staging"' EXIT
trap 'exit 1' HUP INT TERM

licenses="$staging/Licenses"
mkdir "$licenses" "$staging/Luma"

cp "$repo/LICENSE.md" "$licenses/Luma-LICENSE.md"
cp "$repo/Luma2/External/imgui/LICENSE.txt" "$licenses/Dear-ImGui.txt"
cp "$repo/Luma2/External/glaze/LICENSE" "$licenses/Glaze.txt"
cp "$repo/Luma2/External/Fonts/FontAwesome/LICENSE.txt" "$licenses/Font-Awesome.txt"
cp "$repo/Luma2/External/Fonts/FontAwesome/IconFontCppHeaders.LICENSE.txt" "$licenses/IconFontCppHeaders.txt"
cp "$repo/Source/External/safetyhook/LICENSE" "$licenses/SafetyHook.txt"
cp "$repo/Source/External/zydis/LICENSE" "$licenses/Zydis.txt"
cp "$repo/Source/External/zydis/dependencies/zycore/LICENSE" "$licenses/Zycore.txt"
cp "$repo/Source/External/stb/LICENSE" "$licenses/stb.txt"

if ! grep -q -i -E '<UseLumaNVAPI>[[:space:]]*false[[:space:]]*</UseLumaNVAPI>' "$vcxproj"; then
	cp "$repo/Source/External/NVAPI/License.txt" "$licenses/NVAPI.txt"
fi

if "$use_fsr"; then
	cp "$repo/Source/External/FidelityFX/FidelityFX/host/backends/dx12/license.txt" "$licenses/FidelityFX-SDK.txt"
fi

if "$use_dxp"; then
	triplet="x64-windows"
	if [ "$platform" = Win32 ]; then
		triplet="x86-windows"
	fi

	dxp="$project_dir/vcpkg_installed/$triplet/$triplet/share/dxp"
	if [ ! -d "$dxp" ]; then
		dxp="$project_dir/vcpkg_installed/$triplet/share/dxp"
	fi

	mkdir "$licenses/DXP"
	cp "$dxp/copyright" "$dxp/ThirdPartyNotices.txt" "$licenses/DXP/"
fi

if [ -f "$project_dir/THIRD_PARTY_NOTICES.txt" ]; then
	cp "$project_dir/THIRD_PARTY_NOTICES.txt" "$licenses/"
fi

# Lists a mount's files to package. Excluded directories are never entered, and names match in any case, as on Windows.
list_shaders() {
	set -- "$1" -type d \( -iname unused -o -iname dev -o -iname sample -o -iname compiled \) -prune

	if [ "$1" = "$project" ]; then
		set -- "$@" -o -type d -iname 'dump*' -prune
	fi
	if [ "$1" = Global ] && ! "$use_fast_noise"; then
		set -- "$@" -o -type d -ipath ./textures -prune
	fi

	# Exclude compiled dumps (.cso) even when they sit inside a texture directory.
	# ".h" too, as some shaders include headers (e.g. Deus Ex Mankind Divided's "shared.h")
	# The EULAs are licenses that must ship with the shaders they cover (e.g. Unreal Engine's)
	cd "$repo/Shaders/$1"
	shift
	find . "$@" -o -type f ! -iname '*.cso' \( \
		-iname '*.hlsl' -o -iname '*.hlsli' -o -iname '*.h' -o -iname '*.recipe.yml' -o -ipath '*/textures/*' \
		-o -iname '* EULA.txt' -o -iname '* EULA.md' \
		\) -print
}

copy_shaders() {
	mount="$1"
	if [ ! -d "$repo/Shaders/$mount" ]; then
		return
	fi
	echo "Staging shaders: $mount"

	(list_shaders "$mount") | while IFS= read -r file; do
		target="$staging/Luma/$mount/$file"
		mkdir -p "$(dirname "$target")"
		cp "$repo/Shaders/$mount/$file" "$target"
	done
}

# Copy only the three package mounts, filtering before copying any files.
# Never enumerate other games or descend into this game's Dump directories.
copy_shaders Global
copy_shaders Includes
if [ "$project" != Global ] && [ "$project" != Includes ]; then
	copy_shaders "$project"
fi

# The Decompile button is development-only. The standalone helper is x64 even for Win32 games.
decompiler="$repo/Shaders/Decompiler"
case "$config" in
Development-*)
	if [ -f "$decompiler/Decompiler-NOTICE.txt" ]; then
		mkdir "$staging/Luma/Decompiler"
		cp "$decompiler/cmd_Decompiler.exe" "$decompiler/d3dcompiler_47.dll" "$staging/Luma/Decompiler/"
		cp "$decompiler/Decompiler-NOTICE.txt" "$decompiler/AUTHORS.txt" "$decompiler/LICENSE.GPL.txt" "$staging/Luma/Decompiler/"
	fi
	;;
esac

# Runtime DLLs (dxcompiler.dll is intentionally not shipped: Luma only uses the
#    SM5 recipe path, which is native — DXC/DXIL is only needed once SM6 is used)
d3dcompiler="$repo/Shaders/Decompiler/d3dcompiler_47.dll"
if [ "$platform" = Win32 ]; then
	d3dcompiler="$repo/Shaders/Decompiler/d3dcompiler_47_x32.dll"
fi
if [ -f "$d3dcompiler" ]; then
	cp "$d3dcompiler" "$staging/Luma/"
	cp "$repo/Scripts/WindowsShaderCompilerNotice.txt" "$licenses/"
fi

# The SR bridge's x64 helper (a Luma.sln project, built next to the Win32 addons), which loads the dlls below
if "$use_sr_bridge"; then
	helper="$repo/Binaries/Win32-$config/Luma-Upscaler.exe"
	[ -f "$helper" ] || fail "Luma-Upscaler.exe not found: $helper (build the \"SR Bridge Helper\" project)"
	cp "$helper" "$staging/"
fi

if "$use_ngx" || "$use_sr_bridge"; then
	# ZIPs are distributable, including ZIPs of Development builds.
	cp "$repo/Source/External/NGX/bin/rel/nvngx_dlss.dll" "$staging/"
	cp "$repo/Luma2/External/Streamline/NVIDIA-RTX-SDK-LICENSE.txt" "$licenses/"
fi

# FSR 4 loads them from next to the addon (x64 only), and so does the SR bridge's helper
if { "$use_fsr4" && [ "$platform" != Win32 ]; } || "$use_sr_bridge"; then
	ffx_dir="$repo/Source/External/FidelityFX/bin"
	cp "$ffx_dir"/*.dll "$staging/"
	cp "$ffx_dir/FidelityFX_LICENSE.md" "$licenses/"
fi

# XeSS loads them from next to the addon (x64 only), and so does the SR bridge's helper
if { "$use_xess" && [ "$platform" != Win32 ]; } || "$use_sr_bridge"; then
	xess_dir="$repo/Source/External/XeSS"
	cp "$xess_dir/bin/libxess.dll" "$xess_dir/bin/libxess_dx11.dll" "$staging/"
	cp "$xess_dir/LICENSE.txt" "$licenses/XeSS_LICENSE.txt"
	cp "$xess_dir/third-party-programs.txt" "$licenses/XeSS_third-party-programs.txt"
fi

# The mod at the zip root, as the game loads it
cp "$addon" "$staging/dxgi.dll"

# Zip — next to the mod by default
if [ -z "$out_dir" ]; then
	out_dir="$(dirname "$addon")"
fi
mkdir -p "$out_dir"
out_dir="$(cd "$out_dir" && pwd)"
zip_path="$out_dir/$zip_name"

cd "$staging"
"${CMAKE:-cmake}" -E tar cf "$zip_path" --format=zip -- *
echo "Packaged: $zip_path"
