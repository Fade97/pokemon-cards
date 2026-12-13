// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <array>
#include <optional>
#include <opencv2/core.hpp>

namespace foilark {

using Quad = std::array<cv::Point2d, 4>;

struct Detection {
    double score;
    Quad quad;
};

std::optional<Detection> detect(const cv::Mat& bgr);

} // namespace foilark
