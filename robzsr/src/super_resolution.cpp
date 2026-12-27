// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play super resolution - ncnn/Vulkan inference with CPU NV12/P010 conversion.

#include "robzsr/super_resolution.h"

#include <ncnn/gpu.h>
#include <ncnn/net.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <mutex>
#include <vector>

namespace robzsr
{

namespace
{
void ensureGpuInstance()
{
	static std::once_flag once;
	std::call_once(once, []() { ncnn::create_gpu_instance(); });
}

inline float clampf(float v, float lo, float hi)
{
	return v < lo ? lo : (v > hi ? hi : v);
}

// Sample one plane bilinearly in pixel coordinates clamped to the plane. `step` is the
// distance between two samples of the same kind (1 for luma, 2 for interleaved NV12/P010
// chroma), `offset` picks Cb (0) or Cr (1) inside a chroma pair. Returns the code value:
// 0..255 for 8-bit, 0..1023 for P010 (10 bits in the upper bits of a 16-bit word).
float samplePlane(const uint8_t *plane, int stride, int w, int h, float sx, float sy,
	int sample_bytes, int step = 1, int offset = 0)
{
	const float fx = clampf(sx, 0.f, (float)(w - 1));
	const float fy = clampf(sy, 0.f, (float)(h - 1));
	const int x0 = (int)fx, y0 = (int)fy;
	const int x1 = std::min(x0 + 1, w - 1), y1 = std::min(y0 + 1, h - 1);
	const float ax = fx - x0, ay = fy - y0;
	auto read = [&](int x, int y) -> float {
		const int sample = x * step + offset;
		if (sample_bytes == 1)
			return (float)plane[y * stride + sample];
		const uint16_t v = ((const uint16_t *)(plane + y * stride))[sample];
		return (float)(v >> 6); // P010: 10 bits in the upper bits of a 16-bit word
	};
	const float a = read(x0, y0) * (1.f - ax) + read(x1, y0) * ax;
	const float b = read(x0, y1) * (1.f - ax) + read(x1, y1) * ax;
	return a * (1.f - ay) + b * ay;
}

inline void storeSample(uint8_t *dst, float v, int sample_bytes)
{
	if (sample_bytes == 1)
		*dst = (uint8_t)(clampf(v, 0.f, 255.f) + 0.5f);
	else
		// P010 stores 10 bits in the high bits of a 16-bit word; clamping to 255 here would
		// crush the whole HDR range and shift chroma towards green.
		*(uint16_t *)dst = (uint16_t)(clampf(v, 0.f, 1023.f) + 0.5f) << 6;
}

// YCbCr matrix coefficients and code-value ranges of the stream. PS5 Remote Play is BT.709
// limited-range SDR in 8 bits, or BT.2020 limited-range P010 for HDR. The previous code
// assumed BT.601 full range for everything and also halved the chroma amplitude.
struct YuvParams
{
	float kr = 0.2126f;
	float kb = 0.0722f;
	float kg = 1.0f - kr - kb;
	float y_offset = 16.0f;
	float y_scale = 219.0f;
	float c_offset = 128.0f;
	float c_scale = 224.0f;
};

YuvParams makeYuvParams(const robzfg::ColorInfo &color, int sample_bytes)
{
	YuvParams p;
	if (color.matrix == robzfg::ColorMatrix::BT601)
	{
		p.kr = 0.299f;
		p.kb = 0.114f;
	}
	else if (color.matrix == robzfg::ColorMatrix::BT2020)
	{
		p.kr = 0.2627f;
		p.kb = 0.0593f;
	}
	p.kg = 1.0f - p.kr - p.kb;
	if (sample_bytes == 1)
	{
		if (color.full_range)
		{
			p.y_offset = 0.0f;
			p.y_scale = 255.0f;
			p.c_offset = 128.0f;
			p.c_scale = 255.0f;
		}
	}
	else
	{
		// 10-bit codes in 0..1023
		if (color.full_range)
		{
			p.y_offset = 0.0f;
			p.y_scale = 1023.0f;
			p.c_offset = 512.0f;
			p.c_scale = 1023.0f;
		}
		else
		{
			p.y_offset = 64.0f;
			p.y_scale = 876.0f;
			p.c_offset = 512.0f;
			p.c_scale = 896.0f;
		}
	}
	return p;
}

inline void yuvToRgb(float y_code, float cb_code, float cr_code, const YuvParams &p, float &r, float &g, float &b)
{
	const float y = (y_code - p.y_offset) / p.y_scale;
	const float cb = (cb_code - p.c_offset) / p.c_scale;
	const float cr = (cr_code - p.c_offset) / p.c_scale;
	const float rr = y + 2.0f * (1.0f - p.kr) * cr;
	const float bb = y + 2.0f * (1.0f - p.kb) * cb;
	const float gg = y - 2.0f * p.kb * (1.0f - p.kb) / p.kg * cb - 2.0f * p.kr * (1.0f - p.kr) / p.kg * cr;
	r = clampf(rr, 0.0f, 1.0f);
	g = clampf(gg, 0.0f, 1.0f);
	b = clampf(bb, 0.0f, 1.0f);
}

inline void rgbToYuv(float r, float g, float b, const YuvParams &p, float &y_code, float &cb_code, float &cr_code)
{
	r = clampf(r, 0.0f, 1.0f);
	g = clampf(g, 0.0f, 1.0f);
	b = clampf(b, 0.0f, 1.0f);
	const float y = p.kr * r + p.kg * g + p.kb * b;
	const float cb = (b - y) / (2.0f * (1.0f - p.kb));
	const float cr = (r - y) / (2.0f * (1.0f - p.kr));
	y_code = p.y_offset + p.y_scale * y;
	cb_code = p.c_offset + p.c_scale * cb;
	cr_code = p.c_offset + p.c_scale * cr;
}
} // namespace

struct SuperResampler::Impl
{
	ncnn::Net net;
	bool inited = false;
	int gpu_index = -1;
	int network_scale = 4;
	std::string gpu_name;
};

SuperResampler::SuperResampler() : d(new Impl) {}
SuperResampler::~SuperResampler() = default;

bool SuperResampler::init(const Config &config, std::string *error)
{
	auto fail = [&](const char *what) {
		if (error)
			*error = what;
		return false;
	};
	if (config.model_dir.empty())
		return fail("empty super resolution model directory");
	if (config.network_scale < 2 || config.network_scale > 4)
		return fail("unsupported network scale");

	ensureGpuInstance();
	ncnn::Option opt;
	opt.use_vulkan_compute = true;
	opt.num_threads = 1;
	opt.use_fp16_packed = config.use_fp16;
	opt.use_fp16_storage = config.use_fp16;
	opt.use_fp16_arithmetic = false;
	d->net.opt = opt;

	const std::string param = config.model_dir + "/sr.param";
	const std::string model = config.model_dir + "/sr.bin";
	if (d->net.load_param(param.c_str()) != 0)
		return fail("could not load super resolution model param");
	if (d->net.load_model(model.c_str()) != 0)
		return fail("could not load super resolution model weights");

	const int gpu_count = ncnn::get_gpu_count();
	if (gpu_count > 0)
	{
		int index = config.gpu_index;
		if (index < 0 || index >= gpu_count)
			index = 0;
		d->net.set_vulkan_device(ncnn::get_gpu_device(index));
		d->gpu_name = ncnn::get_gpu_info(index).device_name();
	}
	else
		d->gpu_name = "cpu";

	d->gpu_index = config.gpu_index;
	d->network_scale = config.network_scale;
	d->inited = true;
	return true;
}

bool SuperResampler::initialized() const
{
	return d->inited;
}

std::string SuperResampler::gpuName() const
{
	return d->gpu_name;
}

bool SuperResampler::process(const robzfg::Nv12View &in, const robzfg::Nv12Mut &out,
	const robzfg::ColorInfo &color, Timing *timing, std::string *error)
{
	const auto begin = std::chrono::steady_clock::now();
	auto fail = [&](const char *what) {
		if (error)
			*error = what;
		return false;
	};
	if (!d->inited)
		return fail("super resolution model is not loaded");
	if (!in.valid() || !out.valid())
		return fail("invalid frame passed to super resolution");
	if (out.width > in.width * d->network_scale || out.height > in.height * d->network_scale)
		return fail("requested output is larger than the network scale allows");
	if ((out.width % 2) != 0 || (out.height % 2) != 0)
		return fail("super resolution output size must be even");
	if (out.sample_bytes != in.sample_bytes)
		return fail("super resolution output format does not match the input");

	const YuvParams yuv = makeYuvParams(color, in.sample_bytes);

	// The network does a fixed x4 upscale. Feed it a correspondingly smaller image so its
	// output has the requested size; that also keeps the convolution cost bounded.
	const int nw = std::max(1, (out.width + d->network_scale - 1) / d->network_scale);
	const int nh = std::max(1, (out.height + d->network_scale - 1) / d->network_scale);
	ncnn::Mat net_input(nw, nh, 3);
	for (int y = 0; y < nh; y++)
	{
		const float sy = ((float)y + 0.5f) * in.height / nh - 0.5f;
		for (int x = 0; x < nw; x++)
		{
			const float sx = ((float)x + 0.5f) * in.width / nw - 0.5f;
			const float yy = samplePlane(in.y, in.y_stride, in.width, in.height, sx, sy, in.sample_bytes);
			// NV12/P010 chroma is interleaved (Cb,Cr,Cb,Cr...). Reading it as a plain plane
			// mixes neighbouring Cb and Cr samples and shows up as green/purple speckles.
			const float cb = samplePlane(in.uv, in.uv_stride, in.width / 2, in.height / 2,
				sx / 2.f, sy / 2.f, in.sample_bytes, 2, 0);
			const float cr = samplePlane(in.uv, in.uv_stride, in.width / 2, in.height / 2,
				sx / 2.f, sy / 2.f, in.sample_bytes, 2, 1);
			float r, g, b;
			yuvToRgb(yy, cb, cr, yuv, r, g, b);
			net_input.channel(0)[y * nw + x] = r;
			net_input.channel(1)[y * nw + x] = g;
			net_input.channel(2)[y * nw + x] = b;
		}
	}

	ncnn::Extractor ex = d->net.create_extractor();
	ex.input("input", net_input);
	ncnn::Mat rgb;
	if (ex.extract("output", rgb) != 0)
		return fail("super resolution inference failed");
	if (rgb.w < out.width || rgb.h < out.height || rgb.c < 3)
		return fail("super resolution model returned an unexpected output size");

	for (int y = 0; y < out.height; y++)
	{
		for (int x = 0; x < out.width; x++)
		{
			const int src = y * rgb.w + x;
			float luma, cb, cr;
			rgbToYuv(rgb.channel(0)[src], rgb.channel(1)[src], rgb.channel(2)[src], yuv, luma, cb, cr);
			storeSample(out.y + (size_t)y * out.y_stride + (size_t)x * in.sample_bytes, luma, in.sample_bytes);
		}
	}
	// Chroma is a 2x2 box average of the upscaled RGB picture, converted with the same matrix
	// and range as the input so the colours keep their saturation and black/white levels.
	for (int y = 0; y < out.height / 2; y++)
	{
		for (int x = 0; x < out.width / 2; x++)
		{
			float cb_sum = 0.f, cr_sum = 0.f;
			for (int dy = 0; dy < 2; dy++)
			{
				for (int dx = 0; dx < 2; dx++)
				{
					const int src = (y * 2 + dy) * rgb.w + x * 2 + dx;
					float luma, cb, cr;
					rgbToYuv(rgb.channel(0)[src], rgb.channel(1)[src], rgb.channel(2)[src], yuv, luma, cb, cr);
					cb_sum += cb;
					cr_sum += cr;
				}
			}
			uint8_t *dst = out.uv + (size_t)y * out.uv_stride + (size_t)x * 2 * in.sample_bytes;
			storeSample(dst, cb_sum * 0.25f, in.sample_bytes);
			storeSample(dst + in.sample_bytes, cr_sum * 0.25f, in.sample_bytes);
		}
	}

	if (timing)
		timing->total_ms = std::chrono::duration<double, std::milli>(
			std::chrono::steady_clock::now() - begin).count();
	return true;
}

} // namespace robzsr
