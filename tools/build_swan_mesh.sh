#!/usr/bin/env bash
set -euo pipefail
root_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
toolchain="${SWAN_TOOLCHAIN_DIR:-$root_dir/.toolchain}"
source_dir="$root_dir/native/swan_mesh"
work_dir="$root_dir/builds/swan-mesh"
addon="$root_dir/addons/swan_mesh"
godot_cpp="${SWAN_GODOT_CPP_DIR:-$toolchain/vendor/godot-cpp-10.0}"
export SWAN_OPENXR_INCLUDE="${SWAN_OPENXR_INCLUDE:-$toolchain/vendor/openxr-sdk-1.1.63/include}"
export ANDROID_HOME="${ANDROID_HOME:-$toolchain/android-sdk}"
scons_bin="${SWAN_SCONS_BIN:-$toolchain/venv/bin/scons}"
ndk_version="${SWAN_NDK_VERSION:-29.0.14206865}"
jobs="${SWAN_MESH_JOBS:-8}"

if [[ ! -f "$godot_cpp/SConstruct" || ! -d "$SWAN_OPENXR_INCLUDE/openxr" || ! -x "$scons_bin" ]]; then
    echo "Native dependencies missing. Run python3 tools/setup_native.py first." >&2
    exit 2
fi
mkdir -p "$work_dir/godot-cpp" "$addon/bin"
touch "$root_dir/builds/.gdignore"
# Build into an isolated copy so 4.6 bindings and objects cannot overwrite another app's.
cp -au "$godot_cpp"/{SConstruct,gdextension,tools,include,src,*.py,LICENSE.md} "$work_dir/godot-cpp/"
cp "$source_dir"/{SConstruct,swan_mesh.cpp,sdk_mesh_trace.h,build_profile.json} "$work_dir/"
for platform in linux android; do
    arch=x86_64
    extra=()
    if [[ "$platform" == android ]]; then
        arch=arm64
        extra=(ANDROID_HOME="$ANDROID_HOME" ndk_version="$ndk_version" android_api_level=29)
    fi
    "$scons_bin" -C "$work_dir" -j "$jobs" platform="$platform" arch="$arch" target=template_release \
        api_version=4.6 build_profile=build_profile.json "${extra[@]}" > "$work_dir/$platform.log" 2>&1 || {
        cat "$work_dir/$platform.log"
        exit 1
    }
    source_library="$work_dir/out/$platform/libswan_mesh.so"
    target_library="$addon/bin/libswan_mesh.$platform.$arch.so"
    if ! cmp -s "$source_library" "$target_library"; then
        # An open Godot process may still have the previous library mapped.
        next_library="$(mktemp "$addon/bin/.swan-mesh.XXXXXX")"
        install -m 755 "$source_library" "$next_library"
        mv -f "$next_library" "$target_library"
    fi
done
cp "$source_dir/THIRD_PARTY_NOTICES.txt" "$addon/"
cp "$source_dir/swan_mesh.gdextension.in" "$addon/swan_mesh.gdextension"
