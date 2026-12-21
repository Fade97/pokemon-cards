// SPDX-License-Identifier: GPL-3.0-or-later
#import "FoilarkCVShim.h"

#include "CardDetector.hpp"

#include <cmath>
#include <limits>
#include <new>
#include <opencv2/geometry.hpp>
#include <opencv2/imgproc.hpp>

namespace {

bool validDimensions(NSInteger width, NSInteger height) {
    constexpr auto maxDimension = std::numeric_limits<int>::max();
    return width > 0 && width <= maxDimension && height > 0 && height <= maxDimension
        && static_cast<size_t>(width) <= std::numeric_limits<size_t>::max() / 4 / height;
}

cv::Mat readBGR(NSData *buffer, NSInteger width, NSInteger height, NSInteger stride) {
    if (!validDimensions(width, height) || stride < width * 4
            || static_cast<size_t>(stride) > buffer.length / height) {
        return {};
    }
    // OpenCV's external-storage constructor takes a mutable pointer. The view is only read.
    const cv::Mat bgra(static_cast<int>(height), static_cast<int>(width), CV_8UC4,
                       const_cast<void *>(buffer.bytes), static_cast<size_t>(stride));
    cv::Mat bgr;
    cv::cvtColor(bgra, bgr, cv::COLOR_BGRA2BGR);
    return bgr;
}

NSData *writeBGRA(const cv::Mat& bgr) {
    cv::Mat bgra;
    cv::cvtColor(bgr, bgra, cv::COLOR_BGR2BGRA);
    return [NSData dataWithBytes:bgra.data length:bgra.total() * bgra.elemSize()];
}

bool validGuide(CGRect rect, NSInteger width, NSInteger height) {
    const auto [x, y] = rect.origin;
    const auto [w, h] = rect.size;
    return x >= 0 && y >= 0 && w > 0 && h > 0 && x + w <= width && y + h <= height
        && std::trunc(x) == x && std::trunc(y) == y && std::trunc(w) == w && std::trunc(h) == h;
}

} // namespace

BOOL FoilarkCVDetect(NSData *buffer, NSInteger width, NSInteger height, NSInteger stride,
                     CGRect guide, FoilarkCVDetection *result) {
    const bool useGuide = !CGRectIsNull(guide);
    if (useGuide && !validGuide(guide, width, height)) {
        return NO;
    }
    try {
        const cv::Mat bgr = readBGR(buffer, width, height, stride);
        if (bgr.empty()) {
            return NO;
        }
        cv::Mat search = bgr;
        if (useGuide) {
            search = bgr(cv::Rect(static_cast<int>(guide.origin.x), static_cast<int>(guide.origin.y),
                                  static_cast<int>(guide.size.width), static_cast<int>(guide.size.height)));
        }
        const auto detection = foilark::detect(search);
        if (!detection) {
            return NO;
        }
        const auto& q = detection->quad;
        const auto point = [useGuide, guide](cv::Point2d p) {
            return useGuide ? CGPointMake(p.x + guide.origin.x, p.y + guide.origin.y) : CGPointMake(p.x, p.y);
        };
        *result = {{point(q[0]), point(q[1]), point(q[2]), point(q[3])}, detection->score};
        return YES;
    } catch (const cv::Exception&) {
        return NO;
    } catch (const std::bad_alloc&) {
        return NO;
    }
}

NSData *FoilarkCVRectify(NSData *buffer, NSInteger width, NSInteger height, NSInteger stride,
                         FoilarkCVQuad quad, NSInteger outWidth, NSInteger outHeight) {
    if (!validDimensions(outWidth, outHeight)) {
        return nil;
    }
    const std::array<CGPoint, 4> corners{quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft};
    std::array<cv::Point2f, 4> source;
    constexpr auto maxFloat = std::numeric_limits<float>::max();
    for (size_t i = 0; i < corners.size(); ++i) {
        const auto [x, y] = corners[i];
        if (!(std::abs(x) <= maxFloat && std::abs(y) <= maxFloat)) {
            return nil;
        }
        source[i] = {static_cast<float>(x), static_cast<float>(y)};
    }
    const float w = static_cast<float>(outWidth), h = static_cast<float>(outHeight);
    const std::array<cv::Point2f, 4> destination{{{0, 0}, {w, 0}, {w, h}, {0, h}}};
    try {
        const cv::Mat bgr = readBGR(buffer, width, height, stride);
        if (bgr.empty()) {
            return nil;
        }
        const cv::Mat transform = cv::getPerspectiveTransform(source.data(), destination.data());
        cv::Mat crop;
        cv::warpPerspective(bgr, crop, transform, {static_cast<int>(outWidth), static_cast<int>(outHeight)},
                            cv::INTER_AREA, cv::BORDER_REPLICATE);
        return writeBGRA(crop);
    } catch (const cv::Exception&) {
        return nil;
    } catch (const std::bad_alloc&) {
        return nil;
    }
}

NSData *FoilarkCVResizeCubic(NSData *buffer, NSInteger width, NSInteger height, NSInteger stride,
                             NSInteger outWidth, NSInteger outHeight) {
    if (!validDimensions(outWidth, outHeight)) {
        return nil;
    }
    try {
        const cv::Mat bgr = readBGR(buffer, width, height, stride);
        if (bgr.empty()) {
            return nil;
        }
        cv::Mat resized;
        cv::resize(bgr, resized, {static_cast<int>(outWidth), static_cast<int>(outHeight)}, 0, 0, cv::INTER_CUBIC);
        return writeBGRA(resized);
    } catch (const cv::Exception&) {
        return nil;
    } catch (const std::bad_alloc&) {
        return nil;
    }
}

NSData *FoilarkCVResizeArea(NSData *buffer, NSInteger width, NSInteger height, NSInteger stride,
                            CGRect region, NSInteger outWidth, NSInteger outHeight) {
    const bool useRegion = !CGRectIsNull(region);
    if (!validDimensions(outWidth, outHeight) || (useRegion && !validGuide(region, width, height))) {
        return nil;
    }
    try {
        const cv::Mat bgr = readBGR(buffer, width, height, stride);
        if (bgr.empty()) {
            return nil;
        }
        cv::Mat source = bgr;
        if (useRegion) {
            source = bgr(cv::Rect(static_cast<int>(region.origin.x), static_cast<int>(region.origin.y),
                                  static_cast<int>(region.size.width), static_cast<int>(region.size.height)));
        }
        cv::Mat resized;
        cv::resize(source, resized, {static_cast<int>(outWidth), static_cast<int>(outHeight)}, 0, 0, cv::INTER_AREA);
        return writeBGRA(resized);
    } catch (const cv::Exception&) {
        return nil;
    } catch (const std::bad_alloc&) {
        return nil;
    }
}
