// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
//
// Checks the Metal colour path without starting a stream: draws quadrilaterals of known
// YCbCr values through robzmetal::VideoRenderer, reads the target back and compares the
// colours (and their positions) with what the console's picture should look like.
//
//   cmake --build build --target robzplay-metal-sim
//   build/gui/robzplay-metal-sim /tmp/metal-video.png

#include "metal/metal_video_renderer.h"

#import <Metal/Metal.h>
#import <CoreVideo/CoreVideo.h>

#include <QCoreApplication>
#include <QImage>

#include <cmath>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace
{

constexpr int kTargetWidth = 1280;
constexpr int kTargetHeight = 720;
constexpr int kFrameWidth = 320;
constexpr int kFrameHeight = 180;

struct Quadrant
{
	// Sample point inside the quadrant, in frame coordinates.
	int x;
	int y;
	// 8-bit BT.709 limited codes (what a 420v buffer carries).
	uint8_t luma8;
	uint8_t cb8;
	uint8_t cr8;
	// 10-bit BT.709 limited codes (what an x420 buffer carries).
	int luma10;
	int cb10;
	int cr10;
	uint8_t expect[3];
	const char *name;
};

// White, red, black and green placed so that a flipped picture, swapped chroma or a wrong
// range show up as a wrong colour in a known corner.
const Quadrant kQuadrants[] = {
	{80, 45, 235, 128, 128, 940, 512, 512, {255, 255, 255}, "white (top left)"},
	{240, 45, 63, 102, 240, 252, 408, 960, {255, 0, 0}, "red (top right)"},
	{80, 135, 16, 128, 128, 64, 512, 512, {0, 0, 0}, "black (bottom left)"},
	{240, 135, 173, 42, 26, 692, 168, 104, {0, 255, 0}, "green (bottom right)"},
};

// One rectangle of one plane. `channels` and `channel` pick Cb or Cr out of an interleaved
// chroma plane. The quadrant split is at the middle of the plane, which lines up with the
// middle of the frame at every subsampling step.
template <typename T>
void fillQuadrant(T *plane, size_t stride_in_pixels, int plane_w, int plane_h, bool right,
                  bool bottom, int channels, int channel, T value)
{
	const int x0 = right ? plane_w / 2 : 0;
	const int x1 = right ? plane_w : plane_w / 2;
	const int y0 = bottom ? plane_h / 2 : 0;
	const int y1 = bottom ? plane_h : plane_h / 2;
	for (int y = y0; y < y1; y++)
		for (int x = x0; x < x1; x++)
			plane[y * stride_in_pixels + x * channels + channel] = value;
}

template <typename T>
void fillFrame(T *luma, size_t luma_stride, int luma_w, int luma_h, T *chroma,
               size_t chroma_stride, int chroma_w, int chroma_h, bool ten_bit)
{
	for (const Quadrant &q : kQuadrants)
	{
		const bool right = q.x >= kFrameWidth / 2;
		const bool bottom = q.y >= kFrameHeight / 2;
		const T y_value = ten_bit ? static_cast<T>(static_cast<uint16_t>(q.luma10) << 6)
		                          : static_cast<T>(q.luma8);
		const T cb_value = ten_bit ? static_cast<T>(static_cast<uint16_t>(q.cb10) << 6)
		                           : static_cast<T>(q.cb8);
		const T cr_value = ten_bit ? static_cast<T>(static_cast<uint16_t>(q.cr10) << 6)
		                           : static_cast<T>(q.cr8);
		fillQuadrant(luma, luma_stride, luma_w, luma_h, right, bottom, 1, 0, y_value);
		fillQuadrant(chroma, chroma_stride, chroma_w, chroma_h, right, bottom, 2, 0, cb_value);
		fillQuadrant(chroma, chroma_stride, chroma_w, chroma_h, right, bottom, 2, 1, cr_value);
	}
}

// A CPU-side NV12 frame with the four colours above, padded so that a renderer that trusts
// the row stride instead of the width is caught.
struct CpuFrame
{
	std::vector<uint8_t> luma;
	std::vector<uint8_t> chroma;
	size_t luma_stride = 0;
	size_t chroma_stride = 0;
};

CpuFrame makeCpuFrame()
{
	CpuFrame frame;
	frame.luma_stride = kFrameWidth + 32;
	frame.chroma_stride = kFrameWidth + 16;
	frame.luma.assign(frame.luma_stride * kFrameHeight, 0x00);
	frame.chroma.assign(frame.chroma_stride * (kFrameHeight / 2), 0x80);
	fillFrame(frame.luma.data(), frame.luma_stride, kFrameWidth, kFrameHeight, frame.chroma.data(),
	          frame.chroma_stride, kFrameWidth / 2, kFrameHeight / 2, false);
	return frame;
}

id<MTLTexture> makeTarget(id<MTLDevice> device)
{
	MTLTextureDescriptor *descriptor =
		[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
	                                                    width:kTargetWidth
	                                                   height:kTargetHeight
	                                                mipmapped:NO];
	descriptor.storageMode = MTLStorageModeShared;
	descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
	return [device newTextureWithDescriptor:descriptor];
}

bool checkColours(id<MTLTexture> target, const char *label, const char *png_path, std::string &failure)
{
	const size_t bytes_per_row = kTargetWidth * 4;
	std::vector<uint8_t> pixels(bytes_per_row * kTargetHeight);
	[target getBytes:pixels.data()
	     bytesPerRow:bytes_per_row
	      fromRegion:MTLRegionMake2D(0, 0, kTargetWidth, kTargetHeight)
	     mipmapLevel:0];

	if (png_path)
	{
		QImage image(pixels.data(), kTargetWidth, kTargetHeight, static_cast<int>(bytes_per_row),
		             QImage::Format_RGBA8888);
		if (!image.save(QString::fromUtf8(png_path)))
			std::fprintf(stderr, "  warning: could not write %s\n", png_path);
	}

	bool ok = true;
	for (const Quadrant &q : kQuadrants)
	{
		const int px = q.x * kTargetWidth / kFrameWidth;
		const int py = q.y * kTargetHeight / kFrameHeight;
		const uint8_t *p = pixels.data() + py * bytes_per_row + px * 4;
		for (int channel = 0; channel < 3; channel++)
		{
			const int diff = std::abs(static_cast<int>(p[channel]) - static_cast<int>(q.expect[channel]));
			if (diff > 8)
			{
				failure += label;
				failure += ": ";
				failure += q.name;
				failure += " is (";
				failure += std::to_string(p[0]) + "," + std::to_string(p[1]) + "," + std::to_string(p[2]);
				failure += "), expected (";
				failure += std::to_string(q.expect[0]) + "," + std::to_string(q.expect[1]) + "," +
				           std::to_string(q.expect[2]);
				failure += ")\n";
				ok = false;
				break;
			}
		}
	}
	if (ok)
		std::printf("  ok  %s\n", label);
	return ok;
}

bool renderAndCheck(id<MTLDevice> device, robzmetal::VideoRenderer &renderer,
                    robzmetal::FrameView frame, const char *label, const char *png_path,
                    std::string &failure)
{
	id<MTLTexture> target = makeTarget(device);
	if (!target)
	{
		failure += "could not create the target texture\n";
		return false;
	}
	id<MTLCommandBuffer> buffer = [[device newCommandQueue] commandBuffer];
	if (!renderer.encode((__bridge void *)buffer, (__bridge void *)target, frame))
	{
		failure += label;
		failure += ": ";
		failure += renderer.error();
		failure += "\n";
		return false;
	}
	[buffer commit];
	[buffer waitUntilCompleted];
	if (buffer.status == MTLCommandBufferStatusError)
	{
		failure += label;
		failure += ": GPU error: ";
		failure += buffer.error ? buffer.error.localizedDescription.UTF8String : "unknown";
		failure += "\n";
		return false;
	}
	return checkColours(target, label, png_path, failure);
}

CVPixelBufferRef makePixelBuffer(OSType format, int width, int height)
{
	NSDictionary *attributes = @{
		(NSString *)kCVPixelBufferIOSurfacePropertiesKey : @{},
		(NSString *)kCVPixelBufferMetalCompatibilityKey : @YES,
	};
	CVPixelBufferRef buffer = nullptr;
	CVReturn result = CVPixelBufferCreate(kCFAllocatorDefault, width, height, format,
	                                      (__bridge CFDictionaryRef)attributes, &buffer);
	if (result != kCVReturnSuccess)
		return nullptr;
	return buffer;
}

bool checkPixelBuffer(id<MTLDevice> device, robzmetal::VideoRenderer &renderer, bool ten_bit,
                      const char *label, std::string &failure)
{
	const OSType format = ten_bit ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
	                              : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
	CVPixelBufferRef pixbuf = makePixelBuffer(format, kFrameWidth, kFrameHeight);
	if (!pixbuf)
	{
		failure += "could not create a CVPixelBuffer\n";
		return false;
	}
	if (CVPixelBufferLockBaseAddress(pixbuf, 0) != kCVReturnSuccess)
	{
		CVPixelBufferRelease(pixbuf);
		failure += "could not lock the CVPixelBuffer\n";
		return false;
	}

	uint8_t *luma = static_cast<uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(pixbuf, 0));
	uint8_t *chroma = static_cast<uint8_t *>(CVPixelBufferGetBaseAddressOfPlane(pixbuf, 1));
	const size_t luma_stride = CVPixelBufferGetBytesPerRowOfPlane(pixbuf, 0);
	const size_t chroma_stride = CVPixelBufferGetBytesPerRowOfPlane(pixbuf, 1);
	const int luma_w = static_cast<int>(CVPixelBufferGetWidthOfPlane(pixbuf, 0));
	const int luma_h = static_cast<int>(CVPixelBufferGetHeightOfPlane(pixbuf, 0));
	const int chroma_w = static_cast<int>(CVPixelBufferGetWidthOfPlane(pixbuf, 1));
	const int chroma_h = static_cast<int>(CVPixelBufferGetHeightOfPlane(pixbuf, 1));

	if (ten_bit)
	{
		std::memset(luma, 0, luma_stride * luma_h);
		std::memset(chroma, 0, chroma_stride * chroma_h);
		fillFrame(reinterpret_cast<uint16_t *>(luma), luma_stride / 2, luma_w, luma_h,
		          reinterpret_cast<uint16_t *>(chroma), chroma_stride / 2, chroma_w, chroma_h, true);
	}
	else
	{
		std::memset(luma, 0, luma_stride * luma_h);
		std::memset(chroma, 0x80, chroma_stride * chroma_h);
		fillFrame(luma, luma_stride, luma_w, luma_h, chroma, chroma_stride, chroma_w, chroma_h, false);
	}
	CVPixelBufferUnlockBaseAddress(pixbuf, 0);

	robzmetal::FrameView frame;
	frame.pixel_buffer = (void *)pixbuf;
	frame.width = kFrameWidth;
	frame.height = kFrameHeight;
	frame.ten_bit = ten_bit;

	const bool ok = renderAndCheck(device, renderer, frame, label, nullptr, failure);
	CVPixelBufferRelease(pixbuf);
	return ok;
}

} // namespace

int main(int argc, char **argv)
{
	QCoreApplication app(argc, argv);

	std::string failure;
	id<MTLDevice> device = MTLCreateSystemDefaultDevice();
	if (!device)
	{
		std::fprintf(stderr, "no Metal device\n");
		return 1;
	}
	std::printf("device: %s\n", device.name.UTF8String);

	robzmetal::VideoRenderer renderer((__bridge void *)device);
	if (!renderer.isValid())
	{
		std::fprintf(stderr, "renderer is not valid: %s\n", renderer.error().c_str());
		return 1;
	}

	CpuFrame cpu = makeCpuFrame();
	robzmetal::FrameView cpu_frame;
	cpu_frame.width = kFrameWidth;
	cpu_frame.height = kFrameHeight;
	cpu_frame.luma = cpu.luma.data();
	cpu_frame.luma_stride = cpu.luma_stride;
	cpu_frame.chroma = cpu.chroma.data();
	cpu_frame.chroma_stride = cpu.chroma_stride;

	std::printf("checks:\n");
	const char *png = argc > 1 ? argv[1] : nullptr;
	bool ok = true;
	ok &= renderAndCheck(device, renderer, cpu_frame, "cpu planes, 320x180 -> 1280x720", png, failure);
	ok &= checkPixelBuffer(device, renderer, false, "CVPixelBuffer 420v (NV12), scaled", failure);
	ok &= checkPixelBuffer(device, renderer, true, "CVPixelBuffer x420 (P010), scaled", failure);

	if (!ok)
	{
		std::fprintf(stderr, "\nFAILED\n%s", failure.c_str());
		return 1;
	}
	std::printf("\nOK\n");
	return 0;
}
