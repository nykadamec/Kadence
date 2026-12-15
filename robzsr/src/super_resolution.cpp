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

// Sample one plane bilinearly in normalised [0,1] coordinates. `step` is the distance
// between two samples of the same kind (1 for luma, 2 for interleaved NV12/P010 chroma),
// `offset` picks Cb (0) or Cr (1) inside a chroma pair.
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
	Timing *timing, std::string *error)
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

	const float range = in.sample_bytes == 1 ? 255.f : 1023.f;
	const float half = range * 0.5f;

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
				sx / 2.f, sy / 2.f, in.sample_bytes, 2, 0) - half;
			const float cr = samplePlane(in.uv, in.uv_stride, in.width / 2, in.height / 2,
				sx / 2.f, sy / 2.f, in.sample_bytes, 2, 1) - half;
			net_input.channel(0)[y * nw + x] = clampf(yy + 1.402f * cr, 0.f, range) / range;
			net_input.channel(1)[y * nw + x] = clampf(yy - 0.344136f * cb - 0.714136f * cr, 0.f, range) / range;
			net_input.channel(2)[y * nw + x] = clampf(yy + 1.772f * cb, 0.f, range) / range;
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
			const float r = rgb.channel(0)[src];
			const float g = rgb.channel(1)[src];
			const float b = rgb.channel(2)[src];
			const float luma = (0.299f * r + 0.587f * g + 0.114f * b) * range;
			const float cb = (-0.168736f * r - 0.331264f * g + 0.5f * b) * range + half;
			const float cr = (0.5f * r - 0.418688f * g - 0.081312f * b) * range + half;
			storeSample(out.y + y * out.y_stride + x * in.sample_bytes, luma, in.sample_bytes);
		}
	}
	// Chroma is a 2x2 box average of the upscaled RGB picture.
	for (int y = 0; y < out.height / 2; y++)
	{
		for (int x = 0; x < out.width / 2; x++)
		{
			float cb = 0.f, cr = 0.f;
			for (int dy = 0; dy < 2; dy++)
			{
				for (int dx = 0; dx < 2; dx++)
				{
					const int src = (y * 2 + dy) * rgb.w + x * 2 + dx;
					const float r = rgb.channel(0)[src], g = rgb.channel(1)[src], b = rgb.channel(2)[src];
					cb += (-0.168736f * r - 0.331264f * g + 0.5f * b) * half + half;
					cr += (0.5f * r - 0.418688f * g - 0.081312f * b) * half + half;
				}
			}
			const int idx = y * out.uv_stride / in.sample_bytes + x * 2;
			storeSample(out.uv + idx * in.sample_bytes, cb * 0.25f, in.sample_bytes);
			storeSample(out.uv + (idx + 1) * in.sample_bytes, cr * 0.25f, in.sample_bytes);
		}
	}

	if (timing)
		timing->total_ms = std::chrono::duration<double, std::milli>(
			std::chrono::steady_clock::now() - begin).count();
	return true;
}

} // namespace robzsr
