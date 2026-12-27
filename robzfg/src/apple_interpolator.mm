// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play frame generation - Apple's own frame interpolation on macOS 26+.
// Uses VideoToolbox's low-latency frame interpolation (VTLowLatencyFrameInterpolation),
// which runs on the GPU / Neural Engine of Apple silicon and is made for live content.
//
// See apple_interpolator.h for what is different from the reference implementations.

#include "robzfg/apple_interpolator.h"

#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <VideoToolbox/VTFrameProcessor.h>
#import <VideoToolbox/VTFrameProcessor_LowLatencyFrameInterpolation.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <dispatch/dispatch.h>
#include <mutex>
#include <vector>

namespace robzfg
{

namespace
{
// What one Apple session accepts before macOS 27 (measured on macOS 26.2 by chiaki-ng-framegen:
// "must not exceed 921600", 1920x480 works).
const int LEGACY_MAX_PIXELS = 921600;
const int LEGACY_MAX_WIDTH = 1920;
const int LEGACY_MAX_HEIGHT = 1920;

// Neighbouring bands share at least this many rows, so that things moving up or down
// across a seam are seen whole by both sides.
const int MIN_BAND_OVERLAP = 96;
// Rows over which one band fades into the next, in the middle of the shared rows.
const int SEAM_FEATHER = 64;

void setError(std::string *error, const std::string &text)
{
	if(error)
		*error = text;
}

// Copies rows luma rows of an NV12 picture, starting at row top, into a pixel buffer.
void copyIn(const Nv12View &src, int top, int rows, CVPixelBufferRef dst)
{
	CVPixelBufferLockBaseAddress(dst, 0);
	uint8_t *y = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(dst, 0);
	uint8_t *uv = (uint8_t *)CVPixelBufferGetBaseAddressOfPlane(dst, 1);
	const size_t ys = CVPixelBufferGetBytesPerRowOfPlane(dst, 0);
	const size_t uvs = CVPixelBufferGetBytesPerRowOfPlane(dst, 1);
	for(int row = 0; row < rows; row++)
		memcpy(y + row * ys, src.y + (size_t)(top + row) * src.y_stride, (size_t)src.width);
	for(int row = 0; row < rows / 2; row++)
		memcpy(uv + row * uvs, src.uv + (size_t)(top / 2 + row) * src.uv_stride, (size_t)src.width);
	CVPixelBufferUnlockBaseAddress(dst, 0);
}

void tagColor(CVPixelBufferRef pb, const ColorInfo &color)
{
	const bool bt601 = color.matrix == ColorMatrix::BT601;
	const bool bt2020 = color.matrix == ColorMatrix::BT2020;
	CFStringRef matrix = bt601 ? kCVImageBufferYCbCrMatrix_ITU_R_601_4
		: (bt2020 ? kCVImageBufferYCbCrMatrix_ITU_R_2020 : kCVImageBufferYCbCrMatrix_ITU_R_709_2);
	CFStringRef primaries = bt601 ? kCVImageBufferColorPrimaries_SMPTE_C
		: (bt2020 ? kCVImageBufferColorPrimaries_ITU_R_2020 : kCVImageBufferColorPrimaries_ITU_R_709_2);
	CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, matrix, kCVAttachmentMode_ShouldPropagate);
	CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, primaries, kCVAttachmentMode_ShouldPropagate);
	CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2,
		kCVAttachmentMode_ShouldPropagate);
}

struct PlaneReader
{
	const uint8_t *base = nullptr;
	size_t stride = 0;
};

// Smallest x in 1..3 whose grid of 2^x - 1 points contains every requested phase, or 0
// when a phase is not on Apple's dyadic grid at all.
int gridForPhases(const std::vector<float> &phases, std::string *error)
{
	int grid = 1;
	for(float p : phases)
	{
		if(!(p > 0.0f && p < 1.0f))
		{
			setError(error, "interpolation phase must be between 0 and 1");
			return 0;
		}
		int needed = 0;
		for(int x = 1; x <= 3; x++)
		{
			const int steps = 1 << x;
			const float q = p * (float)steps;
			if(std::abs(q - std::round(q)) < 0.005f)
			{
				needed = x;
				break;
			}
		}
		if(needed == 0)
		{
			setError(error, "Apple interpolation only supports phases on the 1/2, 1/4 or 1/8 grid");
			return 0;
		}
		grid = std::max(grid, needed);
	}
	return grid;
}
} // namespace

struct AppleInterpolator::Impl
{
	// One Apple session and the pictures it works on: the whole picture, or one band of it.
	struct Band
	{
		int top = 0;
		VTFrameProcessor *processor = nil;
		CVPixelBufferRef prev = nullptr;
		CVPixelBufferRef cur = nullptr;
		// Generated pictures of the current pair, one per configured phase (nil = not made yet).
		std::vector<CVPixelBufferRef> made;
	};

	std::vector<float> phases;
	int grid_x = 1; // numberOfInterpolatedFrames for Apple's configuration
	int band_pixel_limit = 0;
	float sharpen = 0.0f;
	int max_width = LEGACY_MAX_WIDTH;
	int max_height = LEGACY_MAX_HEIGHT;
	int max_pixels = LEGACY_MAX_PIXELS;
	bool whole_picture_failed = false;
	int w = 0;
	int h = 0;
	int band_height = 0;
	std::vector<Band> bands;
	// for every luma row of the whole picture: the band it comes from, and how much of the
	// next band is mixed in (0..256; 0 = none)
	std::vector<uint8_t> row_band;
	std::vector<uint16_t> row_next_weight;
	VTLowLatencyFrameInterpolationConfiguration *configuration = nil;
	CVPixelBufferPoolRef source_pool = nullptr;
	CVPixelBufferPoolRef destination_pool = nullptr;
	int64_t counter = 0;
	ColorInfo color;
	bool color_set = false;
	bool made_valid = false;

	void dropMade()
	{
		for(Band &band : bands)
		{
			for(CVPixelBufferRef &pb : band.made)
			{
				if(pb)
					CVPixelBufferRelease(pb);
				pb = nullptr;
			}
		}
		made_valid = false;
	}
	void releaseFrames()
	{
		for(Band &band : bands)
		{
			if(band.prev)
				CVPixelBufferRelease(band.prev);
			if(band.cur)
				CVPixelBufferRelease(band.cur);
			band.prev = band.cur = nullptr;
		}
		dropMade();
	}
	void closeSession()
	{
		releaseFrames();
		for(Band &band : bands)
		{
			if(band.processor)
				[band.processor endSession];
			band.processor = nil;
		}
		bands.clear();
		row_band.clear();
		row_next_weight.clear();
		configuration = nil;
		if(source_pool)
			CVPixelBufferPoolRelease(source_pool);
		if(destination_pool)
			CVPixelBufferPoolRelease(destination_pool);
		source_pool = destination_pool = nullptr;
		w = h = band_height = 0;
	}

	static CVPixelBufferPoolRef makePool(NSDictionary *attributes, int pw, int ph)
	{
		NSMutableDictionary *a = [attributes mutableCopy];
		a[(id)kCVPixelBufferWidthKey] = @(pw);
		a[(id)kCVPixelBufferHeightKey] = @(ph);
		// The engine takes 8-bit bi-planar video-range NV12 ('420v').
		a[(id)kCVPixelBufferPixelFormatTypeKey] = @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange);
		if(!a[(id)kCVPixelBufferIOSurfacePropertiesKey])
			a[(id)kCVPixelBufferIOSurfacePropertiesKey] = @{};
		CVPixelBufferPoolRef pool = nullptr;
		CVPixelBufferPoolCreate(nullptr, nullptr, (__bridge CFDictionaryRef)a, &pool);
		return pool;
	}

	static std::vector<int> planBands(int height, int rows)
	{
		std::vector<int> tops;
		if(rows >= height)
		{
			tops.push_back(0);
			return tops;
		}
		if(rows < 2 * MIN_BAND_OVERLAP)
			return tops;
		const int count = (height - MIN_BAND_OVERLAP + (rows - MIN_BAND_OVERLAP) - 1) / (rows - MIN_BAND_OVERLAP);
		if(count < 2)
			return tops;
		for(int i = 0; i < count; i++)
		{
			// spread evenly; even rows only, so that the chroma rows line up
			int top = (int)std::lround((double)i * (height - rows) / (count - 1));
			top &= ~1;
			tops.push_back(top);
		}
		tops.back() = (height - rows) & ~1;
		return tops;
	}

	bool startBands(int width, int rows, const std::vector<int> &tops, std::string *error)
	{
		@autoreleasepool
		{
			configuration = [[VTLowLatencyFrameInterpolationConfiguration alloc] initWithFrameWidth:width
				frameHeight:rows numberOfInterpolatedFrames:grid_x];
			if(!configuration)
			{
				setError(error, "Apple frame interpolation does not accept this picture size");
				return false;
			}
			for(int top : tops)
			{
				Band band;
				band.top = top;
				band.made.assign(phases.size(), nullptr);
				band.processor = [[VTFrameProcessor alloc] init];
				NSError *ns_error = nil;
				const BOOL started = [band.processor startSessionWithConfiguration:configuration error:&ns_error];
				if(!started || ns_error)
				{
					setError(error, std::string("Apple frame interpolation could not start: ")
						+ (ns_error ? ns_error.localizedDescription.UTF8String : "unknown error"));
					if(started)
						[band.processor endSession];
					for(Band &open : bands)
						[open.processor endSession];
					bands.clear();
					configuration = nil;
					return false;
				}
				bands.push_back(band);
			}
			source_pool = makePool(configuration.sourcePixelBufferAttributes, width, rows);
			destination_pool = makePool(configuration.destinationPixelBufferAttributes, width, rows);
		}
		if(!source_pool || !destination_pool)
		{
			setError(error, "could not allocate picture buffers");
			return false;
		}
		return true;
	}

	void planSeams()
	{
		row_band.assign((size_t)h, 0);
		row_next_weight.assign((size_t)h, 0);
		for(int row = 0; row < h; row++)
		{
			int owner = 0;
			int weight = 0;
			for(size_t k = 0; k + 1 < bands.size(); k++)
			{
				const int shared_begin = bands[k + 1].top;
				const int shared_end = bands[k].top + band_height;
				const int feather = std::max(2, std::min(SEAM_FEATHER, shared_end - shared_begin) & ~1);
				const int fade_begin = ((shared_begin + shared_end) / 2 - feather / 2) & ~1;
				if(row < fade_begin)
					break;
				if(row < fade_begin + feather)
				{
					owner = (int)k;
					// the two luma rows of one chroma row share a weight, so both planes fade alike
					weight = (((row & ~1) - fade_begin + 1) * 256) / feather;
					break;
				}
				owner = (int)k + 1;
			}
			row_band[(size_t)row] = (uint8_t)owner;
			row_next_weight[(size_t)row] = (uint16_t)weight;
		}
	}

	// Unsharp mask on luma: y' = y + k * (y - average of 4 neighbours). Small, predictable and
	// cheap; chroma is left alone. Works on copies of three rolling rows and in integer
	// arithmetic: the float version (a full-frame copy plus an lround per pixel) cost
	// 8-28 ms per generated picture, which alone kept 30 -> 60 fps generation unstable.
	void sharpenLuma(const Nv12Mut &out) const
	{
		if(sharpen <= 0.0f || w < 3 || h < 3)
			return;
		const int stride = out.y_stride;
		// Strong edges get at most 12 levels of extra contrast, fine texture (where
		// Apple's engine loses the most) gets the full gain. Without the limit a high-contrast
		// edge grows bright halos while a fractal's subtle texture still looks soft.
		const int gain = (int)std::lround(sharpen * 256.0f);
		std::vector<uint8_t> rows((size_t)3 * (size_t)w);
		uint8_t *prev = rows.data();
		uint8_t *cur = rows.data() + w;
		uint8_t *next = rows.data() + 2 * w;
		memcpy(prev, out.y, (size_t)w);
		memcpy(cur, out.y + stride, (size_t)w);
		for(int row = 1; row < h - 1; row++)
		{
			memcpy(next, out.y + (size_t)(row + 1) * stride, (size_t)w);
			uint8_t *dst = out.y + (size_t)row * stride;
			for(int x = 1; x < w - 1; x++)
			{
				const int c = cur[x];
				const int avg = (prev[x] + next[x] + cur[x - 1] + cur[x + 1]) >> 2;
				int hf = c - avg;
				hf = std::max(-12, std::min(12, hf));
				int v = c + (gain * hf) / 256;
				dst[x] = (uint8_t)std::max(0, std::min(255, v));
			}
			uint8_t *done = prev;
			prev = cur;
			cur = next;
			next = done;
		}
	}

	bool openSession(int width, int height, std::string *error)
	{
		closeSession();
		if(width <= 0 || height <= 0 || (width % 2) || (height % 2))
		{
			setError(error, "Apple frame interpolation needs an even picture size");
			return false;
		}
		if(width > max_width || height > max_height)
		{
			setError(error, "Apple frame interpolation cannot take a picture wider or taller than "
				+ std::to_string(max_width) + " pixels on this system");
			return false;
		}
		const int limit = std::min(band_pixel_limit > 0 ? band_pixel_limit : LEGACY_MAX_PIXELS, max_pixels);
		const bool fits_whole = (int64_t)width * height <= limit;
		if(fits_whole)
		{
			if(!startBands(width, height, {0}, error))
				return false;
			band_height = height;
		}
		else
		{
			// rows per band: as many as the limit allows, a multiple of 16
			int rows = std::min(height, (limit / width) & ~15);
			rows = std::min(rows, max_height & ~15);
			const std::vector<int> tops = planBands(height, rows);
			if(tops.empty())
			{
				setError(error, "Apple frame interpolation does not accept this picture size");
				return false;
			}
			std::string band_error;
			if(!startBands(width, rows, tops, &band_error))
			{
				closeSession();
				setError(error, band_error);
				return false;
			}
			band_height = rows;
		}
		w = width;
		h = height;
		planSeams();
		return true;
	}

	// Generates the in-between picture of phase index for one band. Touches only band.
	bool makeBand(Band &band, size_t phase_index, std::string *error)
	{
		@autoreleasepool
		{
			if(band.made[phase_index])
				return true;
			const float phase = phases[phase_index];
			// Apple's processor wants increasing timestamps; the real frames sit one unit apart
			const int32_t scale = 1000;
			VTFrameProcessorFrame *previous = [[VTFrameProcessorFrame alloc] initWithBuffer:band.prev
				presentationTimeStamp:CMTimeMake((counter - 1) * scale, scale)];
			VTFrameProcessorFrame *source = [[VTFrameProcessorFrame alloc] initWithBuffer:band.cur
				presentationTimeStamp:CMTimeMake(counter * scale, scale)];
			if(!previous || !source)
			{
				setError(error, "could not wrap the source pictures");
				return false;
			}
			CVPixelBufferRef out = nullptr;
			if(CVPixelBufferPoolCreatePixelBuffer(nullptr, destination_pool, &out) != kCVReturnSuccess || !out)
			{
				setError(error, "could not allocate an output picture");
				return false;
			}
			VTFrameProcessorFrame *dest = [[VTFrameProcessorFrame alloc] initWithBuffer:out
				presentationTimeStamp:CMTimeMake((int64_t)std::llround((counter - 1 + phase) * scale), scale)];
			if(!dest)
			{
				CVPixelBufferRelease(out);
				setError(error, "could not wrap an output picture");
				return false;
			}
			VTLowLatencyFrameInterpolationParameters *parameters = [[VTLowLatencyFrameInterpolationParameters alloc]
				initWithSourceFrame:source previousFrame:previous interpolationPhase:@[@(phase)] destinationFrames:@[dest]];
			if(!parameters)
			{
				CVPixelBufferRelease(out);
				setError(error, "invalid interpolation parameters");
				return false;
			}
			NSError *ns_error = nil;
			if(![band.processor processWithParameters:parameters error:&ns_error])
			{
				CVPixelBufferRelease(out);
				setError(error, std::string("Apple frame interpolation failed: ")
					+ (ns_error ? ns_error.localizedDescription.UTF8String : "unknown error"));
				return false;
			}
			band.made[phase_index] = out;
		}
		return true;
	}

	bool makePair(size_t phase_index, std::string *error)
	{
		bool ok = true;
		if(bands.size() == 1)
		{
			ok = makeBand(bands[0], phase_index, error);
		}
		else
		{
			// each band has its own session, so they can work at the same time
			std::mutex error_mutex;
			std::string first_error;
			bool *ok_ptr = &ok;
			std::string *first_error_ptr = &first_error;
			std::mutex *error_mutex_ptr = &error_mutex;
			Impl *self = this;
			dispatch_apply(bands.size(), dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(size_t i) {
				std::string band_error;
				if(!self->makeBand(self->bands[i], phase_index, &band_error))
				{
					std::lock_guard<std::mutex> lock(*error_mutex_ptr);
					if(*ok_ptr)
						*first_error_ptr = band_error;
					*ok_ptr = false;
				}
			});
			if(!ok)
				setError(error, first_error);
		}
		if(ok)
			made_valid = true;
		return ok;
	}

	// Writes generated picture of phase index into dst, stitching the bands.
	void copyOut(size_t phase_index, const Nv12Mut &dst)
	{
		std::vector<PlaneReader> luma(bands.size()), chroma(bands.size());
		for(size_t i = 0; i < bands.size(); i++)
		{
			CVPixelBufferRef pb = bands[i].made[phase_index];
			CVPixelBufferLockBaseAddress(pb, kCVPixelBufferLock_ReadOnly);
			luma[i].base = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 0);
			luma[i].stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
			chroma[i].base = (const uint8_t *)CVPixelBufferGetBaseAddressOfPlane(pb, 1);
			chroma[i].stride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
		}
		for(int plane = 0; plane < 2; plane++)
		{
			const int div = plane ? 2 : 1;
			const std::vector<PlaneReader> &src = plane ? chroma : luma;
			uint8_t *out_base = plane ? dst.uv : dst.y;
			const int out_stride = plane ? dst.uv_stride : dst.y_stride;
			for(int row = 0; row < h / div; row++)
			{
				const int luma_row = row * div;
				const size_t k = row_band[(size_t)luma_row];
				const int weight = row_next_weight[(size_t)luma_row];
				const uint8_t *a = src[k].base + (size_t)(row - bands[k].top / div) * src[k].stride;
				uint8_t *o = out_base + (size_t)row * out_stride;
				if(weight == 0)
				{
					memcpy(o, a, (size_t)w);
					continue;
				}
				const uint8_t *b = src[k + 1].base + (size_t)(row - bands[k + 1].top / div) * src[k + 1].stride;
				const int keep = 256 - weight;
				for(int x = 0; x < w; x++)
					o[x] = (uint8_t)((a[x] * keep + b[x] * weight + 128) >> 8);
			}
		}
		for(Band &band : bands)
			CVPixelBufferUnlockBaseAddress(band.made[phase_index], kCVPixelBufferLock_ReadOnly);
	}
};

AppleInterpolator::AppleInterpolator() : d(new Impl) {}

AppleInterpolator::~AppleInterpolator()
{
	d->closeSession();
}

bool AppleInterpolator::supported()
{
	if(@available(macOS 26.0, *))
		return VTLowLatencyFrameInterpolationConfiguration.isSupported;
	return false;
}

void AppleInterpolator::sessionLimits(int &max_width, int &max_height, int &max_pixels)
{
	if(@available(macOS 27.0, *))
	{
		const NSInteger dim = [VTLowLatencyFrameInterpolationConfiguration maximumDimensionForSpatialScaleFactor:1];
		const NSInteger pix = [VTLowLatencyFrameInterpolationConfiguration maximumPixelCountForSpatialScaleFactor:1];
		if(dim > 0 && pix > 0)
		{
			max_width = max_height = (int)dim;
			max_pixels = (int)pix;
			return;
		}
	}
	max_width = LEGACY_MAX_WIDTH;
	max_height = LEGACY_MAX_HEIGHT;
	max_pixels = LEGACY_MAX_PIXELS;
}

bool AppleInterpolator::init(const Config &config, std::string *error)
{
	if(!supported())
	{
		setError(error, "Apple frame interpolation needs macOS 26 or newer on Apple silicon");
		return false;
	}
	std::vector<float> phases = config.phases;
	if(phases.empty())
		phases = { 0.5f };
	const int grid = gridForPhases(phases, error);
	if(grid == 0)
		return false;
	sessionLimits(d->max_width, d->max_height, d->max_pixels);
	d->closeSession();
	d->phases = phases;
	d->grid_x = grid;
	d->band_pixel_limit = config.band_pixel_limit > 0 ? config.band_pixel_limit : LEGACY_MAX_PIXELS;
	d->sharpen = config.sharpen > 0.0f ? std::min(config.sharpen, 2.0f) : 0.0f;
	d->whole_picture_failed = false;
	d->color_set = false;
	return true;
}

bool AppleInterpolator::prepare(int width, int height, std::string *error)
{
	if(width == d->w && height == d->h && !d->bands.empty())
		return true;
	return d->openSession(width, height, error);
}

std::string AppleInterpolator::gpuName() const
{
	if(d->bands.size() > 1)
		return "Apple (VideoToolbox, " + std::to_string(d->bands.size()) + " bands)";
	return "Apple (VideoToolbox)";
}

int AppleInterpolator::bands() const
{
	return (int)d->bands.size();
}

bool AppleInterpolator::push(const Nv12View &frame, const ColorInfo &color, std::string *error)
{
	if(!frame.valid() || frame.sample_bytes != 1 || (frame.width % 2) || (frame.height % 2))
	{
		setError(error, "Apple frame interpolation takes 8-bit NV12 pictures with an even size");
		return false;
	}
	if(color.pq || color.full_range)
	{
		setError(error, "Apple frame interpolation takes limited-range SDR pictures only");
		return false;
	}
	const bool need_open = frame.width != d->w || frame.height != d->h || d->bands.empty();
	if(need_open)
	{
		if(!d->openSession(frame.width, frame.height, error))
			return false;
	}
	if(!d->color_set || color != d->color)
	{
		// another colour description: the frames before it do not belong with this one.
		// The sessions do not depend on it and stay open.
		d->releaseFrames();
		d->color = color;
		d->color_set = true;
	}
	std::vector<CVPixelBufferRef> fresh(d->bands.size(), nullptr);
	for(size_t i = 0; i < d->bands.size(); i++)
	{
		if(CVPixelBufferPoolCreatePixelBuffer(nullptr, d->source_pool, &fresh[i]) != kCVReturnSuccess || !fresh[i])
		{
			for(CVPixelBufferRef pb : fresh)
				if(pb)
					CVPixelBufferRelease(pb);
			setError(error, "could not allocate a source picture");
			return false;
		}
	}
	for(size_t i = 0; i < d->bands.size(); i++)
	{
		Impl::Band &band = d->bands[i];
		copyIn(frame, band.top, d->band_height, fresh[i]);
		tagColor(fresh[i], color);
		if(band.prev)
			CVPixelBufferRelease(band.prev);
		band.prev = band.cur;
		band.cur = fresh[i];
	}
	d->counter++;
	d->dropMade();
	return true;
}

bool AppleInterpolator::ready() const
{
	return !d->bands.empty() && d->bands[0].prev && d->bands[0].cur;
}

bool AppleInterpolator::interpolate(float t, const Nv12Mut &out, InterpolateTiming *timing, std::string *error, float)
{
	const auto start = std::chrono::steady_clock::now();
	if(!ready())
	{
		setError(error, "two frames are needed before interpolating");
		return false;
	}
	if(!out.valid() || out.width != d->w || out.height != d->h || out.sample_bytes != 1)
	{
		setError(error, "output frame does not match the stream size");
		return false;
	}
	if(!(t > 0.0f && t < 1.0f))
	{
		setError(error, "t must be between 0 and 1");
		return false;
	}
	// the configured phase closest to the wanted time
	size_t best = 0;
	for(size_t i = 1; i < d->phases.size(); i++)
		if(std::abs(d->phases[i] - t) < std::abs(d->phases[best] - t))
			best = i;
	const bool already_made = d->made_valid && !d->bands.empty() && d->bands[0].made[best] != nullptr;
	if(!already_made && !d->makePair(best, error))
	{
		d->dropMade();
		return false;
	}
	const auto made_end = std::chrono::steady_clock::now();
	d->copyOut(best, out);
	d->sharpenLuma(out);
	if(timing)
	{
		const auto end = std::chrono::steady_clock::now();
		timing->total_ms = std::chrono::duration<double, std::milli>(end - start).count();
		timing->gpu_ms = std::chrono::duration<double, std::milli>(made_end - start).count();
		timing->copy_ms = std::chrono::duration<double, std::milli>(end - made_end).count();
		timing->prepare_ms = 0.0;
	}
	return true;
}

void AppleInterpolator::reset()
{
	d->releaseFrames();
}

} // namespace robzfg
