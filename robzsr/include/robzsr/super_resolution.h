// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play super resolution - AI upscaling of decoded video frames (ncnn / Vulkan).

#ifndef ROBZSR_SUPER_RESOLUTION_H
#define ROBZSR_SUPER_RESOLUTION_H

#include <memory>
#include <string>

#include "robzfg/frame.h"

namespace robzsr
{

struct Config
{
	// Directory holding sr.param / sr.bin of an x2/x3/x4 ESRGAN-class model.
	std::string model_dir;
	// ncnn GPU index, or -1 to pick the first discrete GPU.
	int gpu_index = -1;
	// fp16 storage keeps the small model comfortably in GPU memory.
	bool use_fp16 = true;
	// Pixel factor of the network (the bundled animevideov3 model is x4).
	int network_scale = 4;
};

struct Timing
{
	double total_ms = 0.0;
};

// Upscales one NV12/P010 frame. The network itself uses a fixed integer factor (the bundled
// model is x4); the requested output size is reached by feeding the network a correspondingly
// smaller image. Input and output are CPU plane views, just like robzfg's framegen engine.
//
// Not thread-safe: call every method from the same thread.
class SuperResampler
{
public:
	SuperResampler();
	~SuperResampler();
	SuperResampler(const SuperResampler &) = delete;
	SuperResampler &operator=(const SuperResampler &) = delete;

	bool init(const Config &config, std::string *error = nullptr);
	bool initialized() const;
	std::string gpuName() const;

	// Writes an upscaled frame into out. Its dimensions decide the effective scale factor;
	// they must be at most the model's factor times the input dimensions. `color` describes
	// the YCbCr matrix and range of the input; the output is written in the same format.
	bool process(const robzfg::Nv12View &in, const robzfg::Nv12Mut &out, const robzfg::ColorInfo &color,
		Timing *timing = nullptr, std::string *error = nullptr);

private:
	struct Impl;
	std::unique_ptr<Impl> d;
};

} // namespace robzsr

#endif // ROBZSR_SUPER_RESOLUTION_H
