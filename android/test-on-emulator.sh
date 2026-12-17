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
look() { adb shell cmd uimode night "$1" >/dev/null; sleep 2; }
look yes
shot warmup
shot 0-who-are-you
shot 1-board --ei me 0
shot 1-board-done --ei me 0 --ez done true
shot 2-schedule --ei me 0 --es page schedule
shot 3-points --ei me 0 --es page points
shot 4-settings --ei me 0 --es page settings
shot 5-household --ei me 0 --es page household
shot 6-shopping --ei me 0 --es page shared
shot 7-costs --ei me 0 --es page costs
shot 8-away --ei me 1 --es page away
look no
shot light-1-board --ei me 0
shot light-6-shopping --ei me 0 --es page shared
shot light-7-costs --ei me 0 --es page costs
rm shots/warmup.png
