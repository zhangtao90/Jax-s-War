#!/usr/bin/env bash
set -euo pipefail
root_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
godot_bin="${GODOT_BIN:-$HOME/.local/bin/godot}"
toolchain_dir="${SWAN_TOOLCHAIN_DIR:-$root_dir/../swan_vibe_app/.swan}"
export JAVA_HOME="${JAVA_HOME:-$toolchain_dir/toolchains/jdk}"
export ANDROID_HOME="${ANDROID_HOME:-$toolchain_dir/android-sdk}"
export GRADLE_USER_HOME="${GRADLE_USER_HOME:-$toolchain_dir/cache/gradle}"
export SWAN_BUILD=1
output_dir="$root_dir/builds/swan"
build_mode="${SWAN_BUILD_MODE:-release}"
case "$build_mode" in
    release)
        export_flag="--export-release"
        signing_values=0
        for variable in GODOT_ANDROID_KEYSTORE_RELEASE_PATH GODOT_ANDROID_KEYSTORE_RELEASE_USER GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD; do
            if [[ -n "${!variable:-}" ]]; then
                signing_values=$((signing_values + 1))
            fi
        done
        if [[ "$signing_values" -eq 0 ]]; then
            export_preset="Swan VibeLab"
            output_apk="${SWAN_APK_OUTPUT:-$output_dir/jaxs-war-vibelab-unsigned.apk}"
            echo "Building unsigned release APK; Vibe Lab applies the distribution signature."
        elif [[ "$signing_values" -eq 3 && -f "$GODOT_ANDROID_KEYSTORE_RELEASE_PATH" ]]; then
            export_preset="Swan"
            output_apk="${SWAN_APK_OUTPUT:-$output_dir/jaxs-war-swan.apk}"
        else
            echo "Set all release keystore variables with an existing file, or unset all three for Vibe Lab." >&2
            exit 2
        fi
        ;;
    debug)
        export_flag="--export-debug"
        export_preset="Swan"
        output_apk="${SWAN_APK_OUTPUT:-$output_dir/jaxs-war-swan-debug.apk}"
        ;;
    *)
        echo "SWAN_BUILD_MODE must be release or debug, got: $build_mode" >&2
        exit 2
        ;;
esac
mkdir -p "$output_dir"
touch "$root_dir/builds/.gdignore"
sdk_view="$root_dir/builds/android-sdk"
mkdir -p "$sdk_view/platform-tools"
for directory in build-tools platforms cmdline-tools licenses ndk cmake; do
    if [[ -d "$ANDROID_HOME/$directory" ]]; then
        ln -sfn "$ANDROID_HOME/$directory" "$sdk_view/$directory"
    fi
done
ln -sfn /usr/bin/adb "$sdk_view/platform-tools/adb"
export ANDROID_HOME="$sdk_view"
export PATH="$JAVA_HOME/bin:/usr/bin:$PATH"
bash "$root_dir/tools/build_swan_mesh.sh"
python3 "$root_dir/tools/prepare_swan_android.py"
"$godot_bin" --headless --path "$root_dir" --editor --import > "$output_dir/import.log" 2>&1
if rg -q 'SCRIPT ERROR|Parse Error|Compile Error' "$output_dir/import.log"; then
    cat "$output_dir/import.log"
    exit 1
fi
"$godot_bin" --headless --path "$root_dir" --script res://tools/check_actor_skins.gd > "$output_dir/actor-skins.log" 2>&1 || {
    cat "$output_dir/actor-skins.log"
    exit 1
}
"$godot_bin" --headless --path "$root_dir" "$export_flag" "$export_preset" "$output_apk" > "$output_dir/build-$build_mode.log" 2>&1
if rg -q 'SCRIPT ERROR|Export failed' "$output_dir/build-$build_mode.log"; then
    cat "$output_dir/build-$build_mode.log"
    exit 1
fi
export JAVA_HOME
manifest="$("$sdk_view/cmdline-tools/latest/bin/apkanalyzer" manifest print "$output_apk")"
if [[ "$manifest" != *'android:appCategory="0"'* || "$manifest" != *'android:isGame="true"'* ||
        "$manifest" == *'android.permission.BIND_ACCESSIBILITY_SERVICE'* ]]; then
    printf '%s\n' "$manifest" > "$output_dir/manifest-$build_mode.log"
    echo "APK manifest must declare a game and must not declare AccessibilityService." >&2
    exit 1
fi
printf '%s\n' "$manifest" > "$output_dir/manifest-$build_mode.log"
sha256sum "$output_apk"
