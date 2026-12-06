#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${APP_PATH:-$PWD/build/image-candidate/Scribbit Image Candidate.app}"
APP_PATH="$OUT" Scripts/build-milkdown-candidate.sh
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.stephenhe.Scribbit.candidate.images' "$OUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName Scribbit Image Candidate' "$OUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName Scribbit Image Candidate' "$OUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :ScribbitImageCandidate bool true' "$OUT/Contents/Info.plist"
codesign --force --sign - "$OUT"
codesign --verify --strict "$OUT"
printf '\nImage candidate built, not launched: %s\n' "$OUT"
