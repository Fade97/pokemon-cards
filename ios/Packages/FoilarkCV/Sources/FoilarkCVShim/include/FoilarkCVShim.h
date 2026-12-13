// SPDX-License-Identifier: GPL-3.0-or-later
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    CGPoint topLeft;
    CGPoint topRight;
    CGPoint bottomRight;
    CGPoint bottomLeft;
} FoilarkCVQuad;

typedef struct {
    FoilarkCVQuad quad;
    double score;
} FoilarkCVDetection;

// CGRectNull searches the entire image. Other rectangles are integer pixel bounds.
FOUNDATION_EXPORT BOOL FoilarkCVDetect(
    NSData *bgraBuffer, NSInteger width, NSInteger height, NSInteger bytesPerRow,
    CGRect guideRect, FoilarkCVDetection *result);

FOUNDATION_EXPORT NSData * _Nullable FoilarkCVRectify(
    NSData *bgraBuffer, NSInteger width, NSInteger height, NSInteger bytesPerRow,
    FoilarkCVQuad quad, NSInteger outWidth, NSInteger outHeight);

FOUNDATION_EXPORT NSData * _Nullable FoilarkCVResizeCubic(
    NSData *bgraBuffer, NSInteger width, NSInteger height, NSInteger bytesPerRow,
    NSInteger outWidth, NSInteger outHeight);

NS_ASSUME_NONNULL_END
