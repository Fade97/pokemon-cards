#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

version=5.1.0
revision=e4f78fbcf1a773fbed69e14500e8b734963eb585
mkdir -p "${1:?Pass an output directory}"
output="$(cd "$1" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

git clone --depth 1 --branch "$version" https://github.com/opencv/opencv.git "$work/opencv"
test "$(git -C "$work/opencv" rev-parse HEAD)" = "$revision"
# The upstream builder queries the current branch for its documentation path.
git -C "$work/opencv" switch -c "build-$version"

options=(--build_only_specified_archs --iphoneos_deployment_target 17.0 --legacy_build)
# imgproc requires geometry in 5.1, and geometry requires flann.
for module in calib dnn features highgui imgcodecs java js ml objdetect photo ptcloud python stereo stitching ts video videoio world; do
  options+=(--without "$module")
done
for feature in ADE EIGEN HARFBUZZ IPP ITT KLEIDICV LAPACK OPENCL; do
  options+=(--disable "$feature")
done

for platform in iphoneos iphonesimulator; do
  if [[ "$platform" == iphoneos ]]; then
    architectures=arm64
  else
    architectures=arm64,x86_64
  fi
  python3 "$work/opencv/platforms/ios/build_framework.py" "$work/$platform" \
    "--${platform}_archs" "$architectures" "${options[@]}"

  # Put the contents into the flat layout that iOS frameworks use.
  framework="$work/flat-$platform/opencv2.framework"
  mkdir -p "$framework"
  contents="$work/$platform/opencv2.framework/Versions/A"
  cp -R "$contents/Headers" "$framework/"
  cp "$contents/Resources/Info.plist" "$contents/Resources/PrivacyInfo.xcprivacy" "$framework/"
  cp "$contents/opencv2" "$framework/"
  xcrun strip -S "$framework/opencv2"
done

xcodebuild -create-xcframework \
  -framework "$work/flat-iphoneos/opencv2.framework" \
  -framework "$work/flat-iphonesimulator/opencv2.framework" \
  -output "$work/opencv2.xcframework"

cp "$work/opencv/LICENSE" "$work/opencv2.xcframework/LICENSE-OpenCV"
if [[ -f "$work/opencv/NOTICE" ]]; then
  cp "$work/opencv/NOTICE" "$work/opencv2.xcframework/NOTICE-OpenCV"
fi

device="$work/opencv2.xcframework/ios-arm64/opencv2.framework/opencv2"
simulator="$work/opencv2.xcframework/ios-arm64_x86_64-simulator/opencv2.framework/opencv2"
for arch in arm64 x86_64; do
  xcrun lipo "$simulator" -thin "$arch" -output "$work/simulator-$arch.a"
done
asset="$output/opencv2-${version}.xcframework.zip"
ditto -c -k --keepParent "$work/opencv2.xcframework" "$asset"
{
  xcodebuild -version
  sed -n '/^#define HAVE_OPENCV_/p' "${device%/*}/Headers/opencv_modules.hpp"
  stat -f '%z bytes %N' "$device" "$work"/simulator-*.a "$asset"
  printf 'Unpacked xcframework: %s bytes\n' "$(find "$work/opencv2.xcframework" -type f -exec stat -f '%z' {} + | awk '{n+=$1} END {print n}')"
  swift package compute-checksum "$asset"
} | tee "$output/size-and-checksum.txt"
