#!/bin/bash
# Records the push permission in the unsigned archive. Without this, signing for TestFlight
# would silently leave push notifications out.
set -euo pipefail
app=build/ChoreBoard.xcarchive/Products/Applications/ChoreBoard.app
codesign --force --sign - "$app"/PlugIns/*.appex
codesign --force --sign - --entitlements App/ChoreBoard.entitlements --generate-entitlement-der "$app"
codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q aps-environment
echo "Push permission is in the archive"
