// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
//
// Robz Play: the Metal half of the native macOS renderer.
//
// libplacebo has no Metal backend, so a native Metal stream cannot reuse the filter chain
// the Vulkan path builds. This is the part both paths need: turning one decoded frame into
// RGB in a render pass that someone else owns (Qt's, in the app). It only knows colour:
// luma/chroma conversion, range, matrix and sRGB encoding. Scaling is the caller's quad.

#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <string>

namespace robzmetal
{

// How one decoded frame is laid out.
struct FrameView
{
	// A VideoToolbox frame (CVPixelBufferRef). When set the planes below are ignored and the
	// picture is read through a CVMetalTextureCache, so the pixels never leave the GPU.
	void *pixel_buffer = nullptr;
	int width = 0;
	int height = 0;

	// Planar fallback: the two planes as the decoder left them (used by tests and by any
	// decoder that hands out system memory).
	const uint8_t *luma = nullptr;
	size_t luma_stride = 0;
	const uint8_t *chroma = nullptr;
	size_t chroma_stride = 0;

	// Both CVPixelBuffers the stream produces are 4:2:0. P010 keeps 10 bits in a 16-bit
	// container, left justified, so a unorm16 read is already the code divided by 1024.
	bool ten_bit = false;
	bool full_range = false;

	// 0 = BT.709 (the console's HD default), 1 = BT.601.
	int matrix = 0;
};

class VideoRenderer
{
public:
	// device is an id<MTLDevice>. The renderer must be built on the same device the target
	// texture comes from; Qt's is the one to hand over in the app.
	explicit VideoRenderer(void *device);
	~VideoRenderer();
	VideoRenderer(const VideoRenderer &) = delete;
	VideoRenderer &operator=(const VideoRenderer &) = delete;

	bool isValid() const;
	std::string error() const;

	bool canDraw(const FrameView &frame) const;

	// Encodes one quad into command_buffer (id<MTLCommandBuffer>), covering all of target
	// (id<MTLTexture>). The caller commits the buffer. The frame's planes are released when
	// that buffer completes. Returns false and leaves the target untouched on failure.
	bool encode(void *command_buffer, void *target, const FrameView &frame);

private:
	struct Impl;
	std::unique_ptr<Impl> impl;
};

// The same conversion on the CPU, 8-bit codes in and out, for checks and for the tests. It
// follows the shader's matrix, so a test can compare what the GPU drew with what the
// picture should be.
void YuvToRgb8(int matrix, bool full_range, int luma, int cb, int cr, uint8_t rgb[3]);

} // namespace robzmetal
