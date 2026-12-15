// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#include "metal_video_renderer.h"

#import <Metal/Metal.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreVideo/CVMetalTextureCache.h>

#include <cstring>

namespace robzmetal
{

namespace
{

// One oversized triangle covers the target, so no vertex buffer is needed. The picture is
// sampled with a linear filter, which is the bilinear scaling the first Metal path offers;
// the placebí EWA/FSR scalers are a later step (see doc/native-metal-renderer-plan.md).
const char *kShaderSource = R"MSL(
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float4x4 matrix;
    float4   offset;
    float4   uv_scale;
    float    decode_srgb;
};

struct Varyings {
    float4 position [[position]];
    float2 uv;
};

vertex Varyings robz_video_vertex(uint vid [[vertex_id]])
{
    float2 p = float2((vid << 1) & 2, vid & 2);
    Varyings out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(p.x, 1.0 - p.y);
    return out;
}

fragment float4 robz_video_fragment(Varyings in [[stage_in]],
                                    texture2d<float> tex_luma  [[texture(0)]],
                                    texture2d<float> tex_chroma [[texture(1)]],
                                    constant Uniforms &u [[buffer(0)]])
{
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv = in.uv * u.uv_scale.xy;
    float y = tex_luma.sample(s, uv).r;
    float2 c = tex_chroma.sample(s, uv).rg;
    float3 v = float3(y, c.x, c.y) - u.offset.xyz;
    float3 rgb = float3(dot(u.matrix[0].xyz, v),
                        dot(u.matrix[1].xyz, v),
                        dot(u.matrix[2].xyz, v));
    // Y'CbCr is defined on the gamma-encoded picture, so these values go to a plain UNORM
    // target untouched. Only a target the hardware will encode again has to be taken back to
    // linear here, or the picture comes out bright and washed.
    rgb = saturate(rgb);
    if (u.decode_srgb > 0.5) {
        rgb = select(pow((rgb + 0.055) / 1.055, 2.4), rgb / 12.92, rgb <= 0.04045);
    }
    return float4(rgb, 1.0);
}
)MSL";

struct Uniforms
{
	alignas(16) float matrix[16];
	alignas(16) float offset[4];
	alignas(16) float uv_scale[4];
	float decode_srgb;
	float pad[3];
};

static_assert(sizeof(Uniforms) == 112, "Uniforms must match the shader's layout");

// Code to normalised signal, then BT.709/601 to RGB. Kept in one place so the CPU check and
// the shader cannot drift apart.
void BuildMatrix(bool full_range, bool ten_bit, int matrix_index, float m[16], float offset[3])
{
	// Both formats we see are 4:2:0. P010 keeps its 10 bits in the top of a 16-bit word, so
	// a unorm16 read is already code/1024 and the denominators are the same shapes as 8 bit.
	const float den = ten_bit ? 1024.0f : 255.0f;
	const float black = full_range ? 0.0f : (ten_bit ? 64.0f : 16.0f);
	const float luma_span = full_range ? den : (ten_bit ? 876.0f : 219.0f);
	const float chroma_span = full_range ? den : (ten_bit ? 896.0f : 224.0f);
	const float ky = den / luma_span;
	const float kc = den / chroma_span;

	offset[0] = black / den;
	offset[1] = 0.5f;
	offset[2] = 0.5f;

	float kr, kb;
	if (matrix_index == 1)
	{
		kr = 0.299f;
		kb = 0.114f;
	}
	else
	{
		kr = 0.2126f;
		kb = 0.0722f;
	}
	const float kg = 1.0f - kr - kb;
	// R = E + 2(1-kr)Pr, B = E + 2(1-kb)Pb, G = E - (kr*R + kb*B - (kr+kb)E) / kg
	const float r_pr = 2.0f * (1.0f - kr);
	const float b_pb = 2.0f * (1.0f - kb);
	const float g_pr = -(kr / kg) * r_pr;
	const float g_pb = -(kb / kg) * b_pb;

	m[0] = ky; m[1] = 0.0f;        m[2] = r_pr * kc; m[3] = 0.0f;
	m[4] = ky; m[5] = g_pb * kc;   m[6] = g_pr * kc; m[7] = 0.0f;
	m[8] = ky; m[9] = b_pb * kc;   m[10] = 0.0f;     m[11] = 0.0f;
	m[12] = 0.0f; m[13] = 0.0f;    m[14] = 0.0f;     m[15] = 1.0f;
}

bool IsSrgbFormat(MTLPixelFormat format)
{
	return format == MTLPixelFormatBGRA8Unorm_sRGB || format == MTLPixelFormatRGBA8Unorm_sRGB;
}

} // namespace

struct VideoRenderer::Impl
{
	id<MTLDevice> device = nil;
	id<MTLLibrary> library = nil;
	CVMetalTextureCacheRef texture_cache = nullptr;
	NSMutableDictionary<NSNumber *, id<MTLRenderPipelineState>> *pipelines = nil;
	std::string error;

	~Impl()
	{
		if (texture_cache)
			CFRelease(texture_cache);
	}

	bool fail(const std::string &message)
	{
		error = message;
		return false;
	}

	id<MTLRenderPipelineState> pipelineFor(MTLPixelFormat format)
	{
		NSNumber *key = @(static_cast<int>(format));
		id<MTLRenderPipelineState> cached = pipelines[key];
		if (cached)
			return cached;

		NSError *ns_error = nil;
		id<MTLFunction> vertex = [library newFunctionWithName:@"robz_video_vertex"];
		id<MTLFunction> fragment = [library newFunctionWithName:@"robz_video_fragment"];
		if (!vertex || !fragment)
		{
			fail("shader functions robz_video_vertex / robz_video_fragment are missing");
			return nil;
		}
		MTLRenderPipelineDescriptor *descriptor = [[MTLRenderPipelineDescriptor alloc] init];
		descriptor.label = @"robz video";
		descriptor.vertexFunction = vertex;
		descriptor.fragmentFunction = fragment;
		descriptor.rasterSampleCount = 1;
		MTLRenderPipelineColorAttachmentDescriptor *attachment = descriptor.colorAttachments[0];
		attachment.pixelFormat = format;
		attachment.blendingEnabled = NO;
		attachment.writeMask = MTLColorWriteMaskAll;

		id<MTLRenderPipelineState> state = [device newRenderPipelineStateWithDescriptor:descriptor
		                                                                          error:&ns_error];
		if (!state)
		{
			fail(std::string("render pipeline for format ") + std::to_string(static_cast<int>(format)) +
			     " failed: " + (ns_error ? ns_error.localizedDescription.UTF8String : "unknown error"));
			return nil;
		}
		if (!pipelines)
			pipelines = [[NSMutableDictionary alloc] init];
		pipelines[key] = state;
		return state;
	}

	bool ensureTextureCache()
	{
		if (texture_cache)
			return true;
		NSDictionary *options = @{
			(NSString *)kCVMetalTextureCacheMaximumTextureAgeKey : @(0)
		};
		CVReturn result = CVMetalTextureCacheCreate(
			kCFAllocatorDefault, (__bridge CFDictionaryRef)options, device, nullptr, &texture_cache);
		if (result != kCVReturnSuccess)
			return fail("CVMetalTextureCacheCreate failed with " + std::to_string(result));
		return true;
	}
};

VideoRenderer::VideoRenderer(void *device)
	: impl(new Impl)
{
	impl->device = (__bridge id<MTLDevice>)device;
	if (!impl->device)
	{
		impl->error = "no Metal device";
		return;
	}

	NSError *ns_error = nil;
	id<MTLLibrary> library = [impl->device newLibraryWithSource:[NSString stringWithUTF8String:kShaderSource]
	                                                   options:nil
	                                                     error:&ns_error];
	if (!library)
	{
		impl->error = std::string("shader compilation failed: ") +
		             (ns_error ? ns_error.localizedDescription.UTF8String : "unknown error");
		return;
	}
	impl->library = library;
}

VideoRenderer::~VideoRenderer() = default;

bool VideoRenderer::isValid() const
{
	return impl && impl->library && impl->error.empty();
}

std::string VideoRenderer::error() const
{
	return impl ? impl->error : std::string("no renderer");
}

bool VideoRenderer::canDraw(const FrameView &frame) const
{
	if (frame.width <= 0 || frame.height <= 0)
		return false;
	if (frame.pixel_buffer)
		return true;
	return frame.luma && frame.chroma;
}

bool VideoRenderer::encode(void *command_buffer, void *target, const FrameView &frame)
{
	if (!isValid())
		return false;
	if (!command_buffer || !target)
		return impl->fail("encode needs a command buffer and a target texture");
	if (!canDraw(frame))
		return impl->fail("frame has no usable planes");

	id<MTLCommandBuffer> cb = (__bridge id<MTLCommandBuffer>)command_buffer;
	id<MTLTexture> target_texture = (__bridge id<MTLTexture>)target;
	if (target_texture.device != impl->device)
		return impl->fail("target texture belongs to another Metal device");

	CVMetalTextureRef cv_luma = nullptr;
	CVMetalTextureRef cv_chroma = nullptr;
	id<MTLTexture> luma = nil;
	id<MTLTexture> chroma = nil;
	bool ten_bit = frame.ten_bit;
	bool full_range = frame.full_range;
	int matrix_index = frame.matrix;
	float uv_scale[2] = {1.0f, 1.0f};

	if (frame.pixel_buffer)
	{
		if (!impl->ensureTextureCache())
			return false;
		CVPixelBufferRef pixbuf = (CVPixelBufferRef)frame.pixel_buffer;
		const OSType format = CVPixelBufferGetPixelFormatType(pixbuf);
		switch (format)
		{
			case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
				ten_bit = false;
				full_range = false;
				break;
			case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
				ten_bit = false;
				full_range = true;
				break;
			case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
				ten_bit = true;
				full_range = false;
				break;
			case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
				ten_bit = true;
				full_range = true;
				break;
			default:
				return impl->fail("unsupported CVPixelBuffer format " + std::to_string(static_cast<unsigned>(format)));
		}

		// The stream says which matrix it used; without a tag 709 is the console's default.
		CFStringRef matrix_tag =
			(CFStringRef)CVBufferCopyAttachment(pixbuf, kCVImageBufferYCbCrMatrixKey, nullptr);
		if (matrix_tag)
		{
			if (CFGetTypeID(matrix_tag) == CFStringGetTypeID())
				matrix_index =
					CFStringCompare(matrix_tag, kCVImageBufferYCbCrMatrix_ITU_R_601_4, 0) == kCFCompareEqualTo ? 1 : 0;
			CFRelease(matrix_tag);
		}

		if (CVPixelBufferIsPlanar(pixbuf) == false || CVPixelBufferGetPlaneCount(pixbuf) < 2)
			return impl->fail("CVPixelBuffer is not a two-plane 4:2:0 picture");

		const size_t luma_w = CVPixelBufferGetWidthOfPlane(pixbuf, 0);
		const size_t luma_h = CVPixelBufferGetHeightOfPlane(pixbuf, 0);
		const size_t chroma_w = CVPixelBufferGetWidthOfPlane(pixbuf, 1);
		const size_t chroma_h = CVPixelBufferGetHeightOfPlane(pixbuf, 1);
		if (luma_w < static_cast<size_t>(frame.width) || chroma_h < static_cast<size_t>((frame.height + 1) / 2))
			return impl->fail("CVPixelBuffer planes are smaller than the frame");

		const MTLPixelFormat luma_format = ten_bit ? MTLPixelFormatR16Unorm : MTLPixelFormatR8Unorm;
		const MTLPixelFormat chroma_format = ten_bit ? MTLPixelFormatRG16Unorm : MTLPixelFormatRG8Unorm;

		CVReturn result = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, impl->texture_cache,
		                                                           pixbuf, nullptr, luma_format, luma_w, luma_h, 0,
		                                                           &cv_luma);
		if (result != kCVReturnSuccess || !cv_luma)
			return impl->fail("could not map the luma plane (" + std::to_string(result) + ")");
		result = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, impl->texture_cache, pixbuf,
		                                                  nullptr, chroma_format, chroma_w, chroma_h, 1, &cv_chroma);
		if (result != kCVReturnSuccess || !cv_chroma)
		{
			CFRelease(cv_luma);
			return impl->fail("could not map the chroma plane (" + std::to_string(result) + ")");
		}
		luma = CVMetalTextureGetTexture(cv_luma);
		chroma = CVMetalTextureGetTexture(cv_chroma);
		// The planes may be padded; sampling normalised coordinates has to stop at the
		// picture, not at the padding.
		uv_scale[0] = static_cast<float>(frame.width) / static_cast<float>(luma_w);
		uv_scale[1] = static_cast<float>(frame.height) / static_cast<float>(luma_h);
	}
	else
	{
		const MTLPixelFormat luma_format = ten_bit ? MTLPixelFormatR16Unorm : MTLPixelFormatR8Unorm;
		const MTLPixelFormat chroma_format = ten_bit ? MTLPixelFormatRG16Unorm : MTLPixelFormatRG8Unorm;
		const int luma_w = frame.width;
		const int luma_h = frame.height;
		const int chroma_w = (frame.width + 1) / 2;
		const int chroma_h = (frame.height + 1) / 2;
		const size_t luma_pixel = ten_bit ? 2 : 1;
		const size_t chroma_pixel = ten_bit ? 4 : 2;
		if (frame.luma_stride < static_cast<size_t>(luma_w) * luma_pixel ||
		    frame.chroma_stride < static_cast<size_t>(chroma_w) * chroma_pixel)
			return impl->fail("plane strides are shorter than a row");

		MTLTextureDescriptor *luma_descriptor =
			[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:luma_format
			                                                    width:luma_w
			                                                   height:luma_h
			                                                mipmapped:NO];
		luma_descriptor.storageMode = MTLStorageModeShared;
		luma_descriptor.usage = MTLTextureUsageShaderRead;
		MTLTextureDescriptor *chroma_descriptor =
			[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:chroma_format
			                                                    width:chroma_w
			                                                   height:chroma_h
			                                                mipmapped:NO];
		chroma_descriptor.storageMode = MTLStorageModeShared;
		chroma_descriptor.usage = MTLTextureUsageShaderRead;

		luma = [impl->device newTextureWithDescriptor:luma_descriptor];
		chroma = [impl->device newTextureWithDescriptor:chroma_descriptor];
		if (!luma || !chroma)
			return impl->fail("could not create plane textures");
		[luma replaceRegion:MTLRegionMake2D(0, 0, luma_w, luma_h)
		        mipmapLevel:0
		          withBytes:frame.luma
		        bytesPerRow:frame.luma_stride];
		[chroma replaceRegion:MTLRegionMake2D(0, 0, chroma_w, chroma_h)
		          mipmapLevel:0
		            withBytes:frame.chroma
		          bytesPerRow:frame.chroma_stride];
	}

	id<MTLRenderPipelineState> pipeline = impl->pipelineFor(target_texture.pixelFormat);
	if (!pipeline)
	{
		if (cv_luma)
			CFRelease(cv_luma);
		if (cv_chroma)
			CFRelease(cv_chroma);
		return false;
	}

	Uniforms uniforms = {};
	BuildMatrix(full_range, ten_bit, matrix_index, uniforms.matrix, uniforms.offset);
	uniforms.uv_scale[0] = uv_scale[0];
	uniforms.uv_scale[1] = uv_scale[1];
	uniforms.decode_srgb = IsSrgbFormat(target_texture.pixelFormat) ? 1.0f : 0.0f;

	MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
	pass.colorAttachments[0].texture = target_texture;
	// The picture is the bottom layer, so clearing is safe: nothing has been drawn behind it
	// yet, and it also blacks out the letterbox bars of a mismatched aspect ratio.
	pass.colorAttachments[0].loadAction = MTLLoadActionClear;
	pass.colorAttachments[0].storeAction = MTLStoreActionStore;
	pass.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 1.0);

	id<MTLRenderCommandEncoder> encoder = [cb renderCommandEncoderWithDescriptor:pass];
	if (!encoder)
	{
		if (cv_luma)
			CFRelease(cv_luma);
		if (cv_chroma)
			CFRelease(cv_chroma);
		return impl->fail("could not start a render pass on the target texture");
	}
	[encoder setRenderPipelineState:pipeline];
	[encoder setFragmentTexture:luma atIndex:0];
	[encoder setFragmentTexture:chroma atIndex:1];
	[encoder setFragmentBytes:&uniforms length:sizeof(uniforms) atIndex:0];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
	[encoder endEncoding];

	// The CVMetalTexture wrappers have to outlive the GPU work that reads them.
	if (cv_luma || cv_chroma)
	{
		[cb addCompletedHandler:^(id<MTLCommandBuffer> buffer) {
			(void)buffer;
			if (cv_luma)
				CFRelease(cv_luma);
			if (cv_chroma)
				CFRelease(cv_chroma);
		}];
	}

	return true;
}

void YuvToRgb8(int matrix, bool full_range, int luma, int cb, int cr, uint8_t rgb[3])
{
	float m[16];
	float offset[3];
	BuildMatrix(full_range, false, matrix, m, offset);
	const float v[3] = {
		static_cast<float>(luma) / 255.0f - offset[0],
		static_cast<float>(cb) / 255.0f - offset[1],
		static_cast<float>(cr) / 255.0f - offset[2],
	};
	for (int i = 0; i < 3; i++)
	{
		float value = m[i * 4 + 0] * v[0] + m[i * 4 + 1] * v[1] + m[i * 4 + 2] * v[2];
		value = value < 0.0f ? 0.0f : (value > 1.0f ? 1.0f : value);
		// No transfer: the picture is already gamma encoded (see the shader).
		rgb[i] = static_cast<uint8_t>(value * 255.0f + 0.5f);
	}
}

} // namespace robzmetal
