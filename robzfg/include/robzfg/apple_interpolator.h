// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play frame generation - Apple's own frame interpolation on macOS 26+
// (VideoToolbox VTLowLatencyFrameInterpolation). Same calling pattern as
// RifeInterpolator, so the frame generation stage can use either one.
//
// Based on the Apple interpolator design from Robz Play
// (kutsalkiremitci/robz-play, PR by recepkizil) and chiaki-ng-framegen
// (paulofpaiva/chiaki-ng-framegen, AGPL-3.0). Changes here:
//  - arbitrary phase grids (0.5, quarters, eighths) with per-pair caching, so
//    30 -> 40 fps (phases 0.75 / 0.50 / 0.25) works with a single generated
//    picture per pair instead of always making every phase;
//  - queries the runtime session limits on macOS 27+ instead of assuming the
//    macOS 26 limit of 921600 pixels;
//  - rejects formats Apple's engine cannot take (10-bit / HDR / full range)
//    cleanly so the caller can fall back to RIFE.

#ifndef ROBZFG_APPLE_INTERPOLATOR_H
#define ROBZFG_APPLE_INTERPOLATOR_H

#include <memory>
#include <string>
#include <vector>

#include "frame.h"
#include "rife_interpolator.h" // InterpolateTiming

namespace robzfg
{

class AppleInterpolator
{
public:
	struct Config
	{
		// Interpolation points that may be requested from one pair. Supported on Apple's
		// engine: 0.5 (x = 1), quarters 0.25 / 0.5 / 0.75 (x = 2) and eighths (x = 3).
		// Empty means { 0.5 } (plain 30 -> 60 fps doubling).
		std::vector<float> phases;
		// Largest picture, in pixels, handed to one Apple session. Larger pictures are split
		// into overlapping horizontal bands of at most this size, interpolated side by side
		// and stitched back with a feathered seam. Default 921600 (1920x480, 3 bands for
		// 1080p): measured on an M1, a single 1920x1080 session is ~95 ms, while three
		// 1920x480 bands in parallel take ~20 ms. 0 also means 921600. Values above the
		// system limit are clamped to it.
		int band_pixel_limit = 921600;
		// Luma detail restoration on generated pictures: unsharp mask strength in units of
		// (pixel - 4-neighbour average), with strong edges limited so they do not halo.
		// Apple's low-latency engine is clean and high PSNR but visibly softer than the real
		// frames (Laplacian energy ~0.46-0.89 of the real frame on 1080p synthetic 60 fps
		// clips); 1.0 brings the crispness back to about RIFE's level (see lab results).
		// 0 = off, max 2.0.
		float sharpen = 1.0f;
	};

	AppleInterpolator();
	~AppleInterpolator();
	AppleInterpolator(const AppleInterpolator &) = delete;
	AppleInterpolator &operator=(const AppleInterpolator &) = delete;

	// True when this Mac and macOS version offer the engine.
	static bool supported();
	// Largest width and height (product and single dimension) a session accepts on this
	// system. Returns 0 when unknown.
	static void sessionLimits(int &max_width, int &max_height, int &max_pixels);

	bool init(const Config &config, std::string *error = nullptr);
	// Opens Apple's sessions for a picture size ahead of the first frame. Starting them takes
	// from a quarter of a second to several seconds, so this is optional: push() opens too.
	bool prepare(int width, int height, std::string *error = nullptr);
	std::string gpuName() const;
	// Bands the current picture size is split into; 1 = the whole picture at once, 0 = no
	// picture seen yet.
	int bands() const;

	// Makes frame the current frame (the old current becomes the previous one).
	// Only 8-bit NV12 in limited (video) range SDR is accepted.
	bool push(const Nv12View &frame, const ColorInfo &color, std::string *error = nullptr);
	bool ready() const;
	// Writes the frame at t (0 < t < 1) between previous and current. The nearest configured
	// phase is used. All phases requested from the same pair are cached until the next push.
	bool interpolate(float t, const Nv12Mut &out, InterpolateTiming *timing = nullptr, std::string *error = nullptr,
		float field_time = -1.f);
	void reset();

private:
	struct Impl;
	std::unique_ptr<Impl> d;
};

} // namespace robzfg

#endif // ROBZFG_APPLE_INTERPOLATOR_H
