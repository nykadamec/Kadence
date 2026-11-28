# Model attribution

`sr.param` and `sr.bin` are an ncnn conversion of the **Real-ESRGAN animevideov3**
super-resolution model (x4 network).

- Source ONNX: https://huggingface.co/skillsafe-ai/realesr-animevideov3 (`model.onnx`)
- Original project: https://github.com/xinntao/Real-ESRGAN (Xintao Wang et al.)
- Upstream licence: BSD-3-Clause (Real-ESRGAN)
- Conversion: `onnx2ncnn` from https://github.com/Tencent/ncnn (BSD-3-Clause)

The network upsamples by 4. Robz Play feeds it a correspondingly smaller image and
downscales to the requested 1080p/1440p/4K output with libplacebo. The model is tuned
for animated video; live-action content will look less natural than a general-purpose
Real-ESRGAN model, but the network is small enough to run on the GPU every frame.
