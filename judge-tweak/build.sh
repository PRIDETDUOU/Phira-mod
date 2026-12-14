#!/bin/bash
# Build PhiraJudge.dylib + FishJudge.app + fishjudged daemon on macOS runner
set -euo pipefail
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
echo "SDK: $SDK"

rm -rf out
mkdir -p out/DynamicLibraries out/libexec out/LaunchDaemons

# 1) tweak dylib (kept for reference; ellekit injection is unreliable on palera1n)
clang -arch arm64 -miphoneos-version-min=14.0 -isysroot "$SDK" -O2 \
      -dynamiclib -framework Foundation -framework CoreFoundation \
      -o out/DynamicLibraries/PhiraJudge.dylib judge-tweak/judge.m
echo "dylib built"

# 1b) persistent Phigros tweak dylib (injected by ellekit libinjector)
clang -arch arm64 -miphoneos-version-min=14.0 -isysroot "$SDK" -O2 \
      -dynamiclib -o out/DynamicLibraries/PhigrosJudge.dylib judge-tweak/PhigrosJudge.m
cp judge-tweak/PhigrosJudge.plist out/DynamicLibraries/PhigrosJudge.plist
echo "Phigros dylib built"

# 2) root daemon
clang -arch arm64 -miphoneos-version-min=14.0 -isysroot "$SDK" -O2 \
      -framework CoreFoundation -framework Security \
      -o out/libexec/fishjudged judge-tweak/fishjudged.c
echo "daemon built: $(ls -l out/libexec/fishjudged | awk '{print $5}') bytes"

# 3) switch app
mkdir -p out/FishJudge.app
clang -arch arm64 -miphoneos-version-min=14.0 -isysroot "$SDK" -O2 -fobjc-arc \
      -framework UIKit -framework Foundation \
      -o out/FishJudge.app/FishJudge judge-tweak/switchapp/main.m
cp judge-tweak/switchapp/Info.plist out/FishJudge.app/Info.plist
cp judge-tweak/switchapp/Icon*.png out/FishJudge.app/ 2>/dev/null || true
printf 'APPL????' > out/FishJudge.app/PkgInfo

cp judge-tweak/PhiraJudge.plist out/DynamicLibraries/PhiraJudge.plist
cp judge-tweak/com.fishjudge.daemon.plist out/LaunchDaemons/

cd out && zip -r ../judge-bundle.zip . >/dev/null
cd .. && ls -la judge-bundle.zip && unzip -l judge-bundle.zip | tail -12
