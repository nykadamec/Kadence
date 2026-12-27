# Apple VideoToolbox frame interpolation (macOS 26+) — implementation and M1 measurements

Date: 2026-12-17. Machine: **Apple M1 (8-core CPU/GPU, 8 GB), macOS 27.0 (26A5388g)**,
built-in 60 Hz Retina display, Xcode 27.2 SDK. Offscreen numbers come from `robzfg-lab`
on synthetic 1080p clips; in-app numbers from the built `RobzPlay.app`.

## What changed

1. **New native engine: `robzfg::AppleInterpolator`**
   (`robzfg/include/robzfg/apple_interpolator.h`, `robzfg/src/apple_interpolator.mm`).
   Wraps VideoToolbox `VTLowLatencyFrameInterpolation` (`VTFrameProcessor`) with the same
   push/interpolate shape as RIFE.
   - Works with arbitrary configured phases on Apple's dyadic grid. The live app configures
     `{0.25, 0.50, 0.75}`: `0.5` covers 30/60 → 60, and the quarters cover 30 → 120 and
     the phases needed for a future rational 30 → 40 cadence. Generated pictures of a pair
     are cached per phase.
   - Pictures larger than one session limit are split into overlapping horizontal bands
     (feathered seam). Default limit is **921,600 pixels** (1920x480 → 3 bands for 1080p).
     Why: on this M1/macOS 27 a single 1920x1080 Apple session takes **~95 ms**, while three
     1920x480 sessions in parallel take **~19 ms** (whole picture `~80-100 ms` is a trap;
     macOS 27 reports `maxDimension=1920, maxPixels=2073600`, macOS 26.2 reports 921600).
     Runtime limits are queried via `maximumDimensionForSpatialScaleFactor:` /
     `maximumPixelCountForSpatialScaleFactor:` when available.
   - **Detail restoration (sharpen)**: Apple's output is clean (higher PSNR) but softer
     than real frames. A small luma unsharp mask with a 12-level high-frequency limit adds
     the lost Laplacian detail back while keeping edges from haloing. Default `sharpen = 1.0`
     (0 disables; max 2.0). Chroma is untouched.
   - Only accepts what Apple accepts: 8-bit limited-range SDR NV12. 10-bit/P010, HDR/PQ and
     full-range frames are rejected so the caller can fall back.

2. **Pipeline integration (`gui/src/framegen.cpp`, `FrameGenStage::Engine`)**
   - On macOS 26+ the stage picks Apple's engine first. If a frame is not supported by Apple
     (10-bit/HDR/full-range), or push fails, the stage transparently switches to RIFE Metal,
     replaying the last two new pictures into RIFE so generation does not stop across the
     switch. Width > 1920 or height > 1080 (e.g. super-resolution 1440p/4K output) also falls
     back to RIFE.
   - RIFE-only controls (flow divisor, auto-scale, protect-static, damp-flicker) are still
     stored in the RIFE config and applied if the fallback happens.
   - `ROBZPLAY_FRAMEGEN_BACKEND=rife` forces the old RIFE path for A/B comparison;
     the default is auto (Apple on macOS 26+). `ROBZPLAY_FRAMEGEN_BACKEND=apple` forces
     Apple where possible.
   - Fixed `process()` passing the pre-upscale `view` instead of `gen_view` to
     `interpolate()`.

3. **Super-resolution colour pipeline fixed (`robzsr/src/super_resolution.cpp`)**
   - RGB conversion now uses the stream's real matrix (BT.601/709/2020), range
     (limited/full) and 8-bit or P010 10-bit code scaling, instead of always BT.601
     full-range without offsets.
   - Output is converted back to YCbCr in the same matrix/range, and chroma uses the full
     range scale (`range`, not `range/2`) — previously colour saturation was halved and
     limited-range levels were written as full-range values.
   - `SuperResampler::process()` takes `const ColorInfo &` for this.

4. **Lab tool** (`robzfg/tools/lab_main.cpp`): `--engine apple|rife|auto`,
   `--phases 0.25,0.5,0.75`, `--sharpen 0..2`, `--bandpixels N`, per-phase quality
   breakdown for `--step 3/4`. Build standalone with:
   `cmake -S robzfg -B build-lab -G Ninja -DCMAKE_BUILD_TYPE=Release -DROBZFG_BUILD_LAB=ON -DROBZFG_NCNN_ROOT="$PWD/_deps/ncnn-install"`
   (the top-level project forces `ROBZFG_BUILD_LAB OFF`).

## Speed — 1080p, 30 → 60 doubling (t = 0.5)

`robzfg-lab bench`, 120 frames per run, 3 runs, ms per generated frame including push,
upload, interpolation and copy-out. Synthetic H.264 testsrc2 1080p60 clip.

| Engine | median (3 runs) | p95 (3 runs) |
|---|---:|---:|
| RIFE v4.25-lite, flow divisor 2 (old macOS settings default) | 49.2–57.3 ms | 63.5–64.7 ms |
| RIFE v4.25-lite, flow divisor 3 (Auto start on macOS) | 23.7–29.9 ms (median of runs 27.5) | 32.1–36.7 ms (median 35.7) |
| **Apple VideoToolbox, 3 bands, sharpen 1.0, phases 0.25/0.5/0.75** | **20.0–21.1 ms (median 20.4)** | **22.7–24.2 ms (median 23.0)** |

- vs RIFE div3: **~25% lower median latency**, **~35% lower p95** on this M1.
- vs RIFE div2: **~60% lower median latency**.
- Apple with sharpen 0: 18.8–19.0 ms median; sharpen 1.0 costs ~1.3 ms.
- Apple configured with just `{0.5}`: ~18.8 ms median, ~19.9 ms p95.
- Single 1920x1080 Apple session on this M1: **~95 ms** median (do not use whole-picture).
- 4 bands (`--bandpixels 691200`): ~18.3 ms median; 3 bands default is comparable and
  cheaper on GPU memory. 7 bands: ~22.5 ms.

In-app 7.6 s synthetic self-test (30 fps synthetic stream at 1080p): Apple delivered **398**
frames vs RIFE **354** in the same window, both status `generating`. First push opens Apple
sessions and took ~0.72 s once (RIFE's first push compiled shaders/took ~3.4 s). After
warm-up: ~20 ms per generated frame.

## Quality — 1080p60 clips (drop every second frame, regenerate midpoint)

`robzfg-lab quality`, 60 pairs. PSNR is luma vs the real dropped frame (higher better).
"Detail kept" is Laplacian energy of generated frame / real frame (1.0 = as crisp; lower =
softer; >1 = sharper/overshoot).

### testsrc2 (high-contrast synthetic motion, 1080p60)

| Engine | PSNR mean / worst | detail kept | speed median |
|---|---:|---:|---:|
| RIFE v4.25-lite div2 | 31.59 / 31.08 dB | 1.061 | ~53 ms |
| RIFE v4.25-lite div3 | 31.75 / 30.98 dB | 0.984 | ~27 ms |
| Apple, sharpen 0 | 33.70 / 33.16 dB | 0.891 | ~18.8 ms |
| **Apple, sharpen 1.0** | **33.29 / 32.81 dB** | **1.649** | **~20.4 ms** |

### mandelbrot zoom (dense fine texture, 1080p60)

| Engine | PSNR mean / worst | detail kept | speed median |
|---|---:|---:|---:|
| RIFE v4.25-lite div2 | 31.38 / 29.54 dB | 0.855 | ~53 ms |
| RIFE v4.25-lite div3 | 30.67 / 28.67 dB | 0.810 | ~27 ms |
| Apple, sharpen 0 | 32.92 / 30.87 dB | 0.459 | ~18.8 ms |
| **Apple, sharpen 1.0** | **32.54 / 30.53 dB** | **0.852** | **~20.4 ms** |

Summary vs RIFE div3: **+1.5 to +1.9 dB PSNR**, **1.05× to 1.68× the fine detail** (from
~0.81→0.85 on fractal texture and ~0.98→1.65 on high-contrast test motion), ~25% faster.
Static pixels preserved slightly better as well (testsrc2 static PSNR 39.08 vs 38.97 dB).

### Quarter phases (t = 0.25 / 0.50 / 0.75, as needed for 30 → 120 and 30 → 40)

`testsrc2_1080p120`, `quality --step 4` (90 pairs):

| Engine | PSNR mean | detail kept |
|---|---:|---:|
| RIFE div3, one field estimate per pair (`--reuse`, live 120 path) | 32.98 dB | 0.943 |
| Apple quarters, sharpen 0 | 33.47 dB | 0.902 |
| **Apple quarters, sharpen 1.0** | **33.06 dB** | **1.670** |

Per-phase Apple (sharpen 0): t=0.25 33.19 dB, 0.50 33.79 dB, 0.75 33.42 dB — quarters are
accurate, not just the midpoint.

## Known limits / next steps

- Apple's engine needs **macOS 26+**. On this M1/macOS 27 the session limit is 1920 wide
  × 1080 high (2,073,600 px) but whole-picture 1080p is slow; bands of 921,600 px are used.
- **HDR/10-bit (P010/PQ), full-range, and width > 1920** fall back to RIFE Metal. The switch
  happens lazily and replays the last two pictures; a small copy of two NV12 frames is kept
  while Apple is active (~0.2 ms).
- **30 → 40 fps still needs a scheduler change in `OutputTimeline`**: it is slot-based for
  60/120 and rounds `target_fps * period` to an integer per slot (`40 * 1/60 → 1`, so 40 is
  treated as 60). 30 → 40 is a rational 3:4 cadence (one generated frame per 3 input frames,
  phases cycling 0.75 / 0.50 / 0.25, with real frames retimed to the 40 Hz grid). The new
  engine already exposes those phases; the timeline rewrite is separate work.
- On a 60 Hz panel 40 fps does not divide evenly (judder); 40 fps only makes sense on a
  120 Hz/VRR display. This Mac's built-in display is 60 Hz.
- First Apple push opens VT sessions (~0.7 s on this M1); a pre-warm/prepare step before the
  first frame could hide it later.
