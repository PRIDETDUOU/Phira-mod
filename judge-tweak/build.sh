#!/bin/bash
# Build PhiraJudge.dylib + FishJudge.app on macOS runner (no iOS SDK signing needed)
set -euo pipefail
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
echo "SDK: $SDK"

mkdir -p out/DynamicLibraries
clang -arch arm64 -miphoneos-version-min=14.0 -isysroot "$SDK" -O2 \
      -dynamiclib -framework Foundation -framework CoreFoundation \
      -o out/DynamicLibraries/PhiraJudge.dylib judge-tweak/judge.m
echo "dylib built"

mkdir -p out/FishJudge.app
clang -arch arm64 -miphoneos-version-min=14.0 -isysroot "$SDK" -O2 -fobjc-arc \
      -framework UIKit -framework Foundation \
      -o out/FishJudge.app/FishJudge judge-tweak/switchapp/main.m
cp judge-tweak/switchapp/Info.plist out/FishJudge.app/Info.plist
printf 'APPL????' > out/FishJudge.app/PkgInfo
cp -a out/DynamicLibraries/PhiraJudge.dylib out/FishJudge.app/ 2>/dev/null || true
cp judge-tweak/PhiraJudge.plist out/DynamicLibraries/PhiraJudge.plist
echo "app built"

cd out && zip -r ../judge-bundle.zip . >/dev/null
cd .. && ls -la judge-bundle.zip && unzip -l judge-bundle.zip | tail -8
