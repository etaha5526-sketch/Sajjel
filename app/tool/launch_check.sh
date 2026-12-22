#!/usr/bin/env bash
# Installs a release APK on a fresh emulator, opens it and waits for its first
# real screen. Fails on a crash, a blank screen or the startup error screen.
# For GitHub's Linux runners. Usage: launch_check.sh <public|admin> <apk>
set -euo pipefail
flavor=$1 apk=$2
text() { jq -r ".$1" lib/l10n/app_ar.arb | sed 's/{.*//; s/ *$//'; }
if [ "$flavor" = admin ]; then
  package=com.centersapp.centers_app.admin
  # The emulator looks rooted, which the admin app refuses: also a real screen.
  expected=("$(text signIn)" "$(text deviceBlockedTitle)")
else
  package=com.centersapp.centers_app
  expected=("$(text welcomeTitle)" "$(text deviceWarning)")
fi

image="system-images;android-34;google_apis;x86_64"
tools="$ANDROID_HOME/cmdline-tools/latest/bin"
export ANDROID_AVD_HOME="${RUNNER_TEMP:-/tmp}/avd"
mkdir -p "$ANDROID_AVD_HOME"
sudo chmod 666 /dev/kvm
(yes || true) | "$tools/sdkmanager" --install emulator platform-tools "$image" >/dev/null
echo no | "$tools/avdmanager" create avd -n check -k "$image" -d pixel_5 --force >/dev/null
adb="$ANDROID_HOME/platform-tools/adb"
"$ANDROID_HOME/emulator/emulator" -avd check -no-window -no-audio -no-boot-anim -no-snapshot \
  -gpu swiftshader_indirect > "${RUNNER_TEMP:-/tmp}/emulator.log" 2>&1 &
trap '"$adb" emu kill >/dev/null 2>&1 || true' EXIT
timeout 300 "$adb" wait-for-device shell 'while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 2; done'

"$adb" install "$apk"
"$adb" logcat -c
"$adb" shell am start -W -n "$package/com.centersapp.centers_app.MainActivity"
found=
for _ in $(seq 1 24); do
  sleep 5
  "$adb" shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || continue
  ui=$("$adb" exec-out cat /sdcard/ui.xml)
  for t in "${expected[@]}"; do
    if grep -qF "$t" <<<"$ui"; then found=$t; fi
  done
  [ -z "$found" ] || break
done
"$adb" exec-out screencap -p > build/app/outputs/flutter-apk/launch.png
if [ -z "$found" ] || ! "$adb" shell pidof "$package" >/dev/null; then
  echo "The app did not reach its first screen."
  grep -oE '(text|content-desc)="[^"]+"' <<<"${ui:-}" || true
  "$adb" logcat -d | grep -E "AndroidRuntime|flutter|DEBUG|$package" | tail -80
  exit 1
fi
echo "Opened: $found"
