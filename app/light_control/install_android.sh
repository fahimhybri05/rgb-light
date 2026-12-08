#!/usr/bin/env bash
# Install Light Control on every Android phone connected over USB (or adb over Wi-Fi).
#
#   ./install_android.sh            install the last release build (builds it if missing)
#   ./install_android.sh --build    build a fresh release first
#   ./install_android.sh -s SERIAL  only this phone (see `adb devices`)
#   ./install_android.sh --no-launch
#
# Each phone gets the APK for its own CPU (arm64-v8a, armeabi-v7a or x86_64).
# The app is installed for the main user (user 0), so a Samsung Secure Folder
# does not get it by mistake. The phones need USB debugging on, and this computer
# allowed on them ("Allow USB debugging?").
#
# FLUTTER and ADB can be set to their paths; otherwise the usual places are tried.
set -euo pipefail

cd "$(dirname "$0")"

PKG=com.lightcontrol.light_control
APK_DIR=build/app/outputs/flutter-apk

FLUTTER=${FLUTTER:-$(command -v flutter || echo "$HOME/development/flutter/bin/flutter")}
ADB=${ADB:-$(command -v adb || echo "${ANDROID_HOME:-$HOME/Android/Sdk}/platform-tools/adb")}

build=0
launch=1
only=""
while [ $# -gt 0 ]; do
  case "$1" in
    --build) build=1 ;;
    --no-launch) launch=0 ;;
    -s) only="${2:?-s needs a serial}"; shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done

[ -x "$ADB" ] || { echo "adb not found. Set ADB=/path/to/adb." >&2; exit 1; }

build_apks() {
  [ -x "$FLUTTER" ] || { echo "flutter not found. Set FLUTTER=/path/to/flutter." >&2; exit 1; }
  echo "Building release APKs..."
  "$FLUTTER" build apk --release --split-per-abi \
    --target-platform android-arm64,android-arm,android-x64
}

[ "$build" = 1 ] && build_apks

# phones that are connected and allowed
mapfile -t devices < <("$ADB" devices | awk 'NR > 1 && $2 == "device" { print $1 }')
mapfile -t refused < <("$ADB" devices | awk 'NR > 1 && $2 == "unauthorized" { print $1 }')
for d in "${refused[@]}"; do
  echo "$d: not allowed yet. Unlock the phone and accept \"Allow USB debugging?\"." >&2
done
if [ -n "$only" ]; then
  if printf '%s\n' "${devices[@]}" | grep -qx "$only"; then devices=("$only"); else
    echo "$only is not connected or not allowed." >&2; exit 1
  fi
fi
if [ ${#devices[@]} -eq 0 ]; then
  echo "No phone found. Plug it in with a data cable, turn on USB debugging, and set USB to File transfer." >&2
  exit 1
fi

ok=0
fail=0
for d in "${devices[@]}"; do
  model=$("$ADB" -s "$d" shell getprop ro.product.model | tr -d '\r')
  abis=$("$ADB" -s "$d" shell getprop ro.product.cpu.abilist | tr -d '\r')
  apk=""
  for abi in ${abis//,/ }; do
    case "$abi" in
      arm64-v8a|armeabi-v7a|x86_64) apk="$APK_DIR/app-$abi-release.apk" ;;
      *) continue ;;
    esac
    break
  done
  if [ -z "$apk" ]; then
    echo "$d ($model): CPU not supported ($abis)." >&2
    fail=$((fail + 1)); continue
  fi
  if [ ! -f "$apk" ]; then
    build_apks
  fi

  echo "$d ($model): installing $(basename "$apk")..."
  # the main user only; older Android without users falls back to a plain install
  if timeout 300 "$ADB" -s "$d" install -r --user 0 "$apk" || timeout 300 "$ADB" -s "$d" install -r "$apk"; then
    ok=$((ok + 1))
    if [ "$launch" = 1 ]; then
      "$ADB" -s "$d" shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
    fi
  else
    echo "$d ($model): install failed. If it says INSTALL_FAILED_UPDATE_INCOMPATIBLE, uninstall the old app first:" >&2
    echo "  $ADB -s $d uninstall $PKG    (this deletes the app's lights, groups and scenes on that phone)" >&2
    fail=$((fail + 1))
  fi
done

if [ "$fail" -gt 0 ]; then echo "Installed on $ok phone(s), failed on $fail."; else echo "Installed on $ok phone(s)."; fi
[ "$fail" = 0 ]
