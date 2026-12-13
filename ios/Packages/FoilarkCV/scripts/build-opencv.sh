#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

version=5.1.0
revision=e4f78fbcf1a773fbed69e14500e8b734963eb585
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

build_slice() {
  local output="$1" platform="$2" arch="$3"
  local -a options=(--build_only_specified_archs --iphoneos_deployment_target 17.0 --legacy_build)
  local module feature

  git clone --depth 1 --branch "$version" https://github.com/opencv/opencv.git "$work/opencv"
  test "$(git -C "$work/opencv" rev-parse HEAD)" = "$revision"
  # The upstream builder queries the current branch for its documentation path.
  git -C "$work/opencv" switch -c "build-$version"

  # imgproc requires geometry in 5.1, and geometry requires flann.
  for module in calib dnn features highgui imgcodecs java js ml objdetect photo ptcloud python stereo stitching ts video videoio world; do
    options+=(--without "$module")
  done
  # The upstream framework builder also archives installed third-party libraries.
  for feature in ADE EIGEN FLATBUFFERS HARFBUZZ IPP ITT JPEG KLEIDICV LAPACK OPENCL PNG PROTOBUF; do
    options+=(--disable "$feature")
  done
  python3 "$work/opencv/platforms/ios/build_framework.py" "$work/build" \
    "--${platform}_archs" "$arch" "${options[@]}"

  # Put the contents into the flat layout that iOS frameworks use.
  local framework="$output/opencv2.framework"
  local contents="$work/build/opencv2.framework/Versions/A"
  mkdir -p "$framework"
  cp -R "$contents/Headers" "$framework/"
  cp "$contents/Resources/Info.plist" "$contents/Resources/PrivacyInfo.xcprivacy" "$framework/"
  cp "$contents/opencv2" "$framework/"
  xcrun strip -S "$framework/opencv2"
  cp -R "$work/build/build/build-$arch-$platform/install/share/licenses/opencv5" "$output/ThirdPartyLicenses"
  cp "$work/opencv/LICENSE" "$output/LICENSE-OpenCV"
  if [[ -f "$work/opencv/NOTICE" ]]; then
    cp "$work/opencv/NOTICE" "$output/NOTICE-OpenCV"
  fi
}

assemble() {
  local output="$1" slices="$2"
  local device="$slices/iphoneos-arm64/opencv2.framework"
  local arm_sim="$slices/iphonesimulator-arm64/opencv2.framework"
  local x86_sim="$slices/iphonesimulator-x86_64/opencv2.framework"
  local simulator="$work/opencv2.framework"
  local xcframework="$output/opencv2.xcframework"
  local asset="$output/opencv2-${version}.xcframework.zip"

  mkdir -p "$output"
  cp -R "$arm_sim" "$simulator"
  xcrun lipo -create "$arm_sim/opencv2" "$x86_sim/opencv2" -output "$simulator/opencv2"
  xcodebuild -create-xcframework -framework "$device" -framework "$simulator" -output "$xcframework"
  cp "${device%/*}/"*OpenCV "$xcframework/"
  cp -R "${device%/*}/ThirdPartyLicenses" "$xcframework/"
  ditto -c -k --keepParent "$xcframework" "$asset"
  {
    xcodebuild -version
    sed -n '/^#define HAVE_OPENCV_/p' "$device/Headers/opencv_modules.hpp"
    stat -f '%z bytes %N' "$device/opencv2" "$arm_sim/opencv2" "$x86_sim/opencv2" "$asset"
    printf 'Unpacked xcframework: %s bytes\n' "$(find "$xcframework" -type f -exec stat -f '%z' {} + | awk '{n+=$1} END {print n}')"
    swift package compute-checksum "$asset"
  } | tee "$output/size-and-checksum.txt"
}

mode="${1:?Pass slice or assemble}"
shift
case "$mode" in
  slice) build_slice "$@" ;;
  assemble) assemble "$@" ;;
  *) printf 'Unknown mode: %s\n' "$mode" >&2; exit 1 ;;
esac
