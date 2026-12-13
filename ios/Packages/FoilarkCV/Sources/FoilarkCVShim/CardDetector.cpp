// SPDX-License-Identifier: GPL-3.0-or-later
#include "CardDetector.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <numeric>
#include <utility>
#include <vector>
#include <opencv2/geometry.hpp>
#include <opencv2/imgproc.hpp>

namespace foilark {
namespace {

using Point = cv::Point2d;
using Line = std::pair<Point, Point>; // Origin and direction
// Match CardDetector.kt and ml/detect.py.
constexpr double cardAspect = 63.0 / 88.0;
constexpr double workSize = 640.0;

std::pair<double, double> widthHeight(const Quad& q) {
    return {
        (cv::norm(q[1] - q[0]) + cv::norm(q[2] - q[3])) / 2,
        (cv::norm(q[3] - q[0]) + cv::norm(q[2] - q[1])) / 2,
    };
}

Quad ordered(Quad q) {
    const Point center = std::accumulate(q.begin(), q.end(), Point{}) / 4.0;
    std::stable_sort(q.begin(), q.end(), [center](Point a, Point b) {
        return std::atan2(a.y - center.y, a.x - center.x) < std::atan2(b.y - center.y, b.x - center.x);
    });
    const auto first = std::min_element(q.begin(), q.end(), [](Point a, Point b) {
        return a.x + a.y < b.x + b.y;
    });
    std::rotate(q.begin(), first, q.end());
    const auto [width, height] = widthHeight(q);
    if (width > height) {
        std::rotate(q.begin(), q.begin() + 1, q.end());
    }
    return q;
}

std::vector<cv::Point2f> floatPoints(const Quad& q) {
    return {q.begin(), q.end()};
}

double maxCoordinateDifference(const Quad& a, const Quad& b) {
    double difference = 0;
    for (size_t i = 0; i < a.size(); ++i) {
        const Point delta = a[i] - b[i];
        difference = std::max({difference, std::abs(delta.x), std::abs(delta.y)});
    }
    return difference;
}

std::optional<Quad> intersect(const std::array<Line, 4>& lines) {
    Quad corners;
    for (size_t i = 0; i < corners.size(); ++i) {
        const auto& [p1, d1] = lines[(i + 3) % 4];
        const auto& [p2, d2] = lines[i];
        const double determinant = d1.cross(-d2);
        if (std::abs(determinant) < 1e-6) {
            return std::nullopt;
        }
        corners[i] = p1 + d1 * ((p2 - p1).cross(-d2) / determinant);
    }
    return corners;
}

// Extrapolate the rounded corners by fitting each side of the hull.
Quad refine(const std::vector<cv::Point>& hull, const Quad& q) {
    std::array<Line, 4> lines;
    for (size_t i = 0; i < q.size(); ++i) {
        const Point a = q[i];
        const Point d = q[(i + 1) % 4] - a;
        const double length = cv::norm(d) + 1e-6;
        const Point normal = Point(-d.y, d.x) / length;
        std::vector<cv::Point2f> selected;
        for (const Point p : hull) {
            const double t = (p - a).dot(d) / (length * length);
            const double distance = std::abs((p - a).dot(normal));
            if (t > 0.15 && t < 0.85 && distance < std::max(4.0, 0.03 * length)) {
                selected.emplace_back(p);
            }
        }
        if (selected.size() < 8) {
            return q;
        }
        cv::Vec4f line;
        cv::fitLine(selected, line, cv::DIST_HUBER, 0, 0.01, 0.01);
        lines[i] = {Point(line[2], line[3]), Point(line[0], line[1])};
    }
    const auto refined = intersect(lines);
    if (!refined || maxCoordinateDifference(*refined, q) > 0.08 * cv::norm(q[2] - q[0])) {
        return q;
    }
    return *refined;
}

double median8u(const cv::Mat& channel) {
    std::array<int, 256> histogram{};
    for (int row = 0; row < channel.rows; ++row) {
        const auto* pixels = channel.ptr<std::uint8_t>(row);
        for (int col = 0; col < channel.cols; ++col) {
            ++histogram[pixels[col]];
        }
    }
    const auto valueAt = [&histogram](size_t index) {
        size_t count = 0;
        for (size_t value = 0; value < histogram.size(); ++value) {
            count += histogram[value];
            if (count > index) {
                return value;
            }
        }
        return histogram.size() - 1;
    };
    const size_t count = channel.total();
    return (valueAt((count - 1) / 2) + valueAt(count / 2)) / 2.0;
}

std::optional<Detection> candidate(const std::vector<cv::Point>& contour, double frameArea) {
    std::vector<cv::Point> hull;
    cv::convexHull(contour, hull);
    const double area = cv::contourArea(hull);
    if (area < 0.05 * frameArea || area > 0.98 * frameArea) {
        return std::nullopt;
    }
    const std::vector<cv::Point2f> hullFloat(hull.begin(), hull.end());
    const double perimeter = cv::arcLength(hullFloat, true);
    std::vector<cv::Point2f> approx;
    for (const double epsilon : {0.01, 0.02, 0.035, 0.05}) {
        cv::approxPolyDP(hullFloat, approx, epsilon * perimeter, true);
        if (approx.size() == 4) {
            break;
        }
    }
    double rectangleBonus = 1.0;
    if (approx.size() != 4) {
        std::array<cv::Point2f, 4> box;
        cv::minAreaRect(hullFloat).points(box.data());
        approx.assign(box.begin(), box.end());
        rectangleBonus = 0.8;
    }
    Quad q;
    std::copy(approx.begin(), approx.end(), q.begin());
    q = ordered(q);
    const double quadArea = cv::contourArea(floatPoints(q));
    if (quadArea <= 0) {
        return std::nullopt;
    }
    const double areaRatio = area / quadArea;
    const double fill = std::min(areaRatio, 1 / areaRatio);
    const auto [width, height] = widthHeight(q);
    const double aspectError = (width / std::max(height, 1e-6) - cardAspect) / 0.08;
    const double aspectOK = std::exp(-aspectError * aspectError);
    if (aspectOK < 0.2 || fill < 0.8) {
        return std::nullopt;
    }
    const double score = std::sqrt(area / frameArea) * aspectOK * std::pow(fill, 6) * rectangleBonus;
    return Detection{score, ordered(refine(hull, q))};
}

std::vector<Detection> candidates(const cv::Mat& small) {
    const double frameArea = static_cast<double>(small.total());
    std::array<cv::Mat, 4> channels;
    cv::Mat hsv, lab;
    cv::cvtColor(small, channels[0], cv::COLOR_BGR2GRAY);
    cv::cvtColor(small, hsv, cv::COLOR_BGR2HSV);
    cv::cvtColor(small, lab, cv::COLOR_BGR2Lab);
    cv::extractChannel(hsv, channels[1], 1);
    cv::extractChannel(lab, channels[2], 1);
    cv::extractChannel(lab, channels[3], 2);

    std::vector<Detection> results;
    const cv::Mat kernel = cv::getStructuringElement(cv::MORPH_RECT, {5, 5});
    for (const cv::Mat& raw : channels) {
        cv::Mat channel;
        cv::bilateralFilter(raw, channel, 7, 40, 7);
        const double median = median8u(channel);
        const std::array<std::pair<double, double>, 2> thresholds{{{0.66 * median, 1.33 * median}, {20, 60}}};
        for (const auto& [low, high] : thresholds) {
            cv::Mat edges;
            cv::Canny(channel, edges, std::max(5.0, low), std::max(20.0, high));
            cv::dilate(edges, edges, kernel);
            cv::morphologyEx(edges, edges, cv::MORPH_CLOSE, kernel, {-1, -1}, 2);
            std::vector<std::vector<cv::Point>> contours;
            cv::findContours(edges, contours, cv::RETR_LIST, cv::CHAIN_APPROX_NONE);
            for (const auto& contour : contours) {
                if (auto result = candidate(contour, frameArea)) {
                    results.push_back(*result);
                }
            }
        }
    }
    return results;
}

using Gradients = std::array<std::pair<cv::Mat, cv::Mat>, 3>;
constexpr int sampleCount = 24;

double sideOffset(const Gradients& gradients, cv::Size size, Point a, Point direction, Point normal,
                  double start, double end, int radius, double height) {
    const int count = 2 * radius + 1;
    cv::Mat mapX(count, sampleCount, CV_32F), mapY(count, sampleCount, CV_32F);
    for (int row = 0; row < count; ++row) {
        const Point shift = normal * (row - radius);
        for (int col = 0; col < sampleCount; ++col) {
            const double t = start + (end - start) * col / (sampleCount - 1);
            const Point p = a + direction * t + shift;
            mapX.at<float>(row, col) = static_cast<float>(std::clamp(p.x, 0.0, size.width - 1.0));
            mapY.at<float>(row, col) = static_cast<float>(std::clamp(p.y, 0.0, size.height - 1.0));
        }
    }
    std::vector<std::array<double, sampleCount>> strengths(count);
    for (const auto& [gx, gy] : gradients) {
        cv::Mat x, y;
        cv::remap(gx, x, mapX, mapY, cv::INTER_LINEAR);
        cv::remap(gy, y, mapX, mapY, cv::INTER_LINEAR);
        for (int row = 0; row < count; ++row) {
            for (int col = 0; col < sampleCount; ++col) {
                strengths[row][col] += std::abs(x.at<float>(row, col) * normal.x + y.at<float>(row, col) * normal.y);
            }
        }
    }
    // Linear 40th percentile over each row, then smooth with zero padding.
    std::vector<double> raw(count);
    constexpr double position = 0.40 * (sampleCount - 1);
    constexpr int lower = static_cast<int>(position);
    for (int i = 0; i < count; ++i) {
        auto& row = strengths[i];
        std::sort(row.begin(), row.end());
        raw[i] = row[lower] + (position - lower) * (row[lower + 1] - row[lower]);
    }
    std::vector<double> profile(count);
    for (int i = 0; i < count; ++i) {
        profile[i] = 0.5 * raw[i] + 0.25 * (i > 0 ? raw[i - 1] : 0) + 0.25 * (i + 1 < count ? raw[i + 1] : 0);
    }
    const auto peak = std::max_element(profile.begin(), profile.end());
    if (*peak < 8) {
        return 0;
    }
    const int strongest = static_cast<int>(peak - profile.begin());
    int outermost = strongest;
    for (int i = strongest + 1; i < count && i - strongest <= 0.05 * height; ++i) {
        if (profile[i] >= 0.6 * *peak && profile[i] >= profile[i - 1]
                && (i + 1 == count || profile[i] >= profile[i + 1])) {
            outermost = i;
        }
    }
    return outermost - radius;
}

double aspectError(const Quad& q) {
    const auto [width, height] = widthHeight(q);
    return std::abs(width / std::max(height, 1e-6) - cardAspect);
}

Quad snapSides(const cv::Mat& small, const Quad& q) {
    cv::Mat blurred, lab;
    cv::GaussianBlur(small, blurred, {3, 3}, 0);
    cv::cvtColor(blurred, lab, cv::COLOR_BGR2Lab);
    lab.convertTo(lab, CV_32F);
    Gradients gradients;
    for (size_t i = 0; i < gradients.size(); ++i) {
        auto& [gx, gy] = gradients[i];
        cv::Mat channel;
        cv::extractChannel(lab, channel, static_cast<int>(i));
        cv::Sobel(channel, gx, CV_32F, 1, 0, 3);
        cv::Sobel(channel, gy, CV_32F, 0, 1, 3);
    }

    const Point center = std::accumulate(q.begin(), q.end(), Point{}) / 4.0;
    const double height = widthHeight(q).second;
    const int radius = std::max(3, static_cast<int>(0.07 * height));
    std::array<Line, 4> lines;
    for (size_t i = 0; i < q.size(); ++i) {
        const Point a = q[i];
        const Point d = q[(i + 1) % 4] - a;
        Point normal = Point(-d.y, d.x) / (cv::norm(d) + 1e-6);
        if ((a + d / 2.0 - center).dot(normal) < 0) {
            normal = -normal;
        }
        double first = sideOffset(gradients, small.size(), a, d, normal, 0.12, 0.45, radius, height);
        double second = sideOffset(gradients, small.size(), a, d, normal, 0.55, 0.88, radius, height);
        if (std::abs(first - second) > std::max(3.0, 0.02 * height)) {
            first = second = 0;
        }
        const Point start = a + d * ((0.12 + 0.45) / 2) + normal * first;
        const Point end = a + d * ((0.55 + 0.88) / 2) + normal * second;
        lines[i] = {start, end - start};
    }
    const auto snapped = intersect(lines);
    if (!snapped || maxCoordinateDifference(*snapped, q) > 0.15 * height
            || aspectError(ordered(*snapped)) > aspectError(ordered(q)) + 0.015) {
        return q;
    }
    return *snapped;
}

} // namespace

std::optional<Detection> detect(const cv::Mat& bgr) {
    const double scale = std::min(workSize / std::max(bgr.cols, bgr.rows), 1.0);
    cv::Mat small = bgr;
    if (scale < 1) {
        const cv::Size size{std::max(1, cvRound(bgr.cols * scale)), std::max(1, cvRound(bgr.rows * scale))};
        cv::resize(bgr, small, size, 0, 0, cv::INTER_AREA);
    }
    auto options = candidates(small);
    if (options.empty()) {
        return std::nullopt;
    }
    std::stable_sort(options.begin(), options.end(), [](const Detection& a, const Detection& b) {
        return a.score > b.score;
    });
    Detection best = options.front();
    auto bestPoints = floatPoints(best.quad);
    double bestArea = cv::contourArea(bestPoints);
    // Prefer a nearby enclosing outline over the inner art frame.
    for (auto it = options.begin() + 1; it != options.end(); ++it) {
        auto points = floatPoints(it->quad);
        const double area = cv::contourArea(points);
        const double ratio = area / bestArea;
        if (ratio > 1.04 && ratio < 1.35 && it->score > 0.5 * best.score
                && std::all_of(bestPoints.begin(), bestPoints.end(), [&points](const cv::Point2f& p) {
                    return cv::pointPolygonTest(points, p, false) >= 0;
                })) {
            best = *it;
            bestPoints = std::move(points);
            bestArea = area;
        }
    }
    best.quad = ordered(snapSides(small, best.quad));
    for (Point& p : best.quad) {
        p *= 1 / scale;
    }
    return best;
}

} // namespace foilark
