#!/bin/bash
# Run by the Android build once an Android emulator is up.
set -euo pipefail
cd "$(dirname "$0")"
(cd ../emulator && npx --yes firebase-tools@14 emulators:exec --project demo-chore-board --only auth,firestore \
  "gradle --project-dir ../android connectedDebugAndroidTest --console=plain")

adb install -r app/build/outputs/apk/debug/app-debug.apk
mkdir -p shots
shot() { # name, then extras
  name=$1; shift
  adb shell am force-stop com.afsallais.choreboard
  adb shell am start -W -n com.afsallais.choreboard/.MainActivity --ez demo true "$@" >/dev/null
  sleep 5
  adb exec-out screencap -p > "shots/$name.png"
}
shot warmup
shot 0-who-are-you
shot 1-board --ei me 0 --ei tab 0
shot 2-schedule --ei me 0 --ei tab 1
shot 3-points --ei me 0 --ei tab 2
shot 4-settings --ei me 0 --ei tab 3
shot 5-household --ei me 0 --ei tab 4
rm shots/warmup.png
