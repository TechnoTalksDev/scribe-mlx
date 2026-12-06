#!/bin/bash
# Builds a macOS-only whisper.xcframework (Metal, embedded shaders) into Frameworks/.
# Reuses the helper functions from whisper.cpp's build-xcframework.sh but skips its
# iOS/visionOS/tvOS builds, which we don't need. Takes about 20 s.
set -euo pipefail

WHISPER_TAG="v1.9.6"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/.build/whisper.cpp"
OUT="$ROOT/Frameworks/whisper.xcframework"

# Static framework: links into the app binary, so nothing needs embedding or signing.
export BUILD_STATIC_XCFRAMEWORK=ON
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

if [ ! -d "$WORK/.git" ]; then
    git clone --depth 1 --branch "$WHISPER_TAG" https://github.com/ggml-org/whisper.cpp "$WORK"
fi
cd "$WORK"
git fetch -q --depth 1 origin tag "$WHISPER_TAG" && git checkout -q "$WHISPER_TAG"

# Load upstream options and the setup/combine functions, without running its builds.
# shortcut: depends on upstream script layout (functions defined before the first "Building for"); re-check when bumping WHISPER_TAG.
sed -n '1,/^echo "Building for/p' build-xcframework.sh | sed '/^echo "Building for/d;/^rm -rf build-/d;/libwhisper.coreml.a/d' > .upstream-functions.sh  # CoreML off: no encoder models shipped
source .upstream-functions.sh  # bash 3.2 can't source <(...)

rm -rf build-macos
cmake -B build-macos -G Xcode \
    "${COMMON_CMAKE_ARGS[@]}" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=${MACOS_MIN_OS_VERSION} \
    -DCMAKE_OSX_ARCHITECTURES="arm64;x86_64" \
    -DCMAKE_C_FLAGS="${COMMON_C_FLAGS}" \
    -DCMAKE_CXX_FLAGS="${COMMON_CXX_FLAGS}" \
    -DWHISPER_COREML="OFF" \
    -S .
cmake --build build-macos --config Release -- -quiet
setup_framework_structure "build-macos" ${MACOS_MIN_OS_VERSION} "macos"
combine_static_libraries "build-macos" "Release" "macos" "false"

mkdir -p "$ROOT/Frameworks"
rm -rf "$OUT"
xcodebuild -create-xcframework \
    -framework "$WORK/build-macos/framework/whisper.framework" \
    -output "$OUT"
echo "Built $OUT from whisper.cpp $WHISPER_TAG"
