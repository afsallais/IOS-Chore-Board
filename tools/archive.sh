#!/bin/bash
# Builds build/ChoreBoard.xcarchive with the newest Xcode on the machine. Usage: tools/archive.sh BUILD_NUMBER
# The archive is unsigned; whoever installs or uploads it signs it.
set -euo pipefail
DEVELOPER_DIR="$(ls -d /Applications/Xcode_*.app | grep -iv beta | sort -V | tail -1)/Contents/Developer"
export DEVELOPER_DIR
xcodebuild -version
xcodebuild archive -project ChoreBoard.xcodeproj -scheme ChoreBoard -configuration Release \
  -destination "generic/platform=iOS" -archivePath build/ChoreBoard.xcarchive -derivedDataPath build/derived \
  CURRENT_PROJECT_VERSION="$1" CODE_SIGNING_ALLOWED=NO -quiet
[ -z "${GITHUB_ENV:-}" ] || echo "ARCHIVE_XCODE=$DEVELOPER_DIR" >> "$GITHUB_ENV"
