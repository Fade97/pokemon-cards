#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

xcframework="${1:?Pass the opencv2.xcframework directory}"
shim="$(cd "$(dirname "$0")/../Sources/FoilarkCVShim" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cat > "$work/host.mm" <<'EOF'
#import <Foundation/Foundation.h>
#if WITH_OPENCV
#import "FoilarkCVShim.h"
#endif

int main(void) {
    @autoreleasepool {
        NSData *pixel = [NSData dataWithBytes:"\x00\x40\x80\xff" length:4];
#if WITH_OPENCV
        FoilarkCVDetection result = {};
        FoilarkCVQuad quad = {{0, 0}, {1, 0}, {1, 1}, {0, 1}};
        return FoilarkCVDetect(pixel, 1, 1, 4, CGRectNull, &result)
            + FoilarkCVRectify(pixel, 1, 1, 4, quad, 1, 1).length
            + FoilarkCVResizeCubic(pixel, 1, 1, 4, 2, 2).length;
#else
        return pixel.length;
#endif
    }
}
EOF

measure() {
  local sdk="$1" target="$2" slice="$3"
  local -a compiler=(xcrun --sdk "$sdk" clang++ -isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)"
    -target "$target" -std=c++17 -O2 -fobjc-arc -Wl,-S,-x,-dead_strip
    -framework Foundation -framework CoreGraphics -framework Accelerate -lz -I "$shim/include")
  "${compiler[@]}" "$work/host.mm" -o "$work/base"
  "${compiler[@]}" -DWITH_OPENCV=1 "$work/host.mm" "$shim/FoilarkCVShim.mm" "$shim/CardDetector.cpp" \
    -F "$xcframework/$slice" -framework opencv2 -o "$work/linked"
  local base linked
  base="$(stat -f %z "$work/base")"
  linked="$(stat -f %z "$work/linked")"
  printf '| %s | %d | %d | %d |\n' "$target" "$base" "$linked" "$((linked - base))"
}

echo '| Target | Base host (B) | Host with OpenCV (B) | Delta (B) |'
echo '| --- | ---: | ---: | ---: |'
measure iphoneos arm64-apple-ios17.0 ios-arm64
measure iphonesimulator arm64-apple-ios17.0-simulator ios-arm64_x86_64-simulator
measure iphonesimulator x86_64-apple-ios17.0-simulator ios-arm64_x86_64-simulator
