"""Abliterated Qwen3.8-27B (text + vision) on Modal (1x H100) with SGLang.

Deploy:  modal deploy modal/sglang_abliterated.py
Smoke:   modal run modal/sglang_abliterated.py
Vision:  modal run modal/sglang_abliterated.py --image-url https://.../photo.jpg

OpenAI-compatible endpoint is returned by `modal deploy` and by
`modal run`. Point any OpenAI client at <url>/v1 with API key "EMPTY".

Vision is ON by default: the repo is a Qwen3_5ForConditionalGeneration with a
vision tower, and we deliberately do NOT pass --language-model-only.
"""

import asyncio
import json
import os
import subprocess
import time

import aiohttp
import modal

MINUTES = 60

# ---------------------------------------------------------------------------
# Model: FP8 quant of huihui-ai/Huihui-Qwen3.8-27B-abliterated.
# 29 GiB weights, same layout as official Qwen/Qwen3.8-27B-FP8,
# MTP head and vision tower preserved. Abliteration band: layers 17-51.
# ---------------------------------------------------------------------------
MODEL_NAME = "munekazu/Huihui-Qwen3.8-27B-abliterated-FP8"
MODEL_REVISION = "badcb1961b646b3bdf1fc9ebdd9727826a55a48f"
SERVED_NAME = "huihui-qwen3.8-27b-abliterated"

GPU = "H100!:1"
N_GPUS = 1
PORT = 8000
TARGET_INPUTS = 10
CONTEXT_LENGTH = 131_072  # raise to 262_144 if you need the full native window

# Modal proxy must be unauthenticated so plain OpenAI clients can reach us;
# SGLang itself enforces this key. Override before deploy:
#   export SGLANG_API_KEY="vyber-si-neco-nahodneho" && modal deploy ...
SGLANG_API_KEY = os.environ.get("SGLANG_API_KEY", "robz-local-dev-key")

# SGLang >= 0.5.19 is required for Qwen3.8.
sglang_image = modal.Image.from_registry(
    "lmsysorg/sglang:v0.5.19-cu130-runtime"
).entrypoint([])

HF_CACHE_VOL = modal.Volume.from_name("huggingface-cache", create_if_missing=True)
# NOTE: the SGLang image ships with non-empty /root/.cache/* dirs, and Modal
# cannot mount a Volume over a non-empty path. Use clean mount points instead.
HF_CACHE_PATH = "/mnt/hf-cache"

# SGLang >= 0.5.19 keeps all compiled-kernel caches under SGLANG_CACHE_DIR.
# Mounting a Volume there makes DeepGEMM JIT survive cold starts.
SGLANG_CACHE_VOL = modal.Volume.from_name("sglang-cache", create_if_missing=True)
SGLANG_CACHE_PATH = "/mnt/sglang-cache"

sglang_image = sglang_image.env(
    {
        "HF_HUB_CACHE": HF_CACHE_PATH,
        "HF_XET_HIGH_PERFORMANCE": "1",
        "SGLANG_CACHE_DIR": SGLANG_CACHE_PATH,
        "SGLANG_ENABLE_JIT_DEEPGEMM": "1",
        "SGLANG_USE_CUDA_IPC_TRANSPORT": "1",
        "SGLANG_USE_IPC_POOL_HANDLE_CACHE": "1",
    }
)

# NOTE: we intentionally do NOT call sglang.compile_deep_gemm during image build.
# That Modal build function was OOM-ing while staging the 29 GiB checkpoint.
# JIT now runs inside the server container (full H100 + RAM) on first cold start
# and is cached in SGLANG_CACHE_VOL for all subsequent starts.

app = modal.App("sglang-abliterated-qwen38")


def _start_server() -> subprocess.Popen:
    cmd = [
        "python",
        "-m",
        "sglang.launch_server",
        "--model-path",
        MODEL_NAME,
        "--revision",
        MODEL_REVISION,
        "--served-model-name",
        SERVED_NAME,
        "--host",
        "0.0.0.0",
        "--port",
        str(PORT),
        "--tp",
        str(N_GPUS),
        "--context-length",
        str(CONTEXT_LENGTH),
        "--mem-fraction-static",
        "0.82",
        "--cuda-graph-max-bs",
        str(TARGET_INPUTS * 2),
        "--max-running-requests",
        str(TARGET_INPUTS),
        "--mamba-scheduler-strategy",
        "extra_buffer",
        "--reasoning-parser",
        "qwen3",
        "--tool-call-parser",
        "qwen3_coder",
        "--api-key",
        SGLANG_API_KEY,
        "--enable-metrics",
    ]
    # Optional MTP speculative decoding (the FP8 quant keeps the MTP head):
    # cmd += [
    #     "--speculative-algo", "EAGLE",
    #     "--speculative-num-steps", "3",
    #     "--speculative-eagle-topk", "1",
    #     "--speculative-num-draft-tokens", "4",
    # ]

    print("Starting SGLang server with command:")
    print(*cmd)
    return subprocess.Popen(" ".join(cmd), shell=True, start_new_session=True)


def wait_ready(process: subprocess.Popen, timeout: int = 15 * MINUTES):
    import requests

    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            if (rc := process.poll()) is not None:
                raise subprocess.CalledProcessError(rc, cmd=process.args)
            requests.get(f"http://127.0.0.1:{PORT}/health", timeout=5).raise_for_status()
            return
        except (
            subprocess.CalledProcessError,
            requests.exceptions.ConnectionError,
            requests.exceptions.HTTPError,
        ):
            time.sleep(5)
    raise TimeoutError(f"SGLang server not ready within {timeout} seconds")


SAMPLE_IMAGE_URL = "https://modal-cdn.com/golden-gate-bridge.jpg"


def _chat_payload(content, max_tokens=16):
    return {
        "model": SERVED_NAME,
        "messages": [{"role": "user", "content": content}],
        "max_tokens": max_tokens,
    }


def warmup():
    """Warm both the text path and the vision encoder before going live."""
    import requests

    vision_payload = _chat_payload(
        [
            {"type": "image_url", "image_url": {"url": SAMPLE_IMAGE_URL}},
            {"type": "text", "text": "What is in this image? Answer briefly."},
        ]
    )
    headers = {"Authorization": f"Bearer {SGLANG_API_KEY}"}
    try:
        for _ in range(2):
            requests.post(
                f"http://127.0.0.1:{PORT}/v1/chat/completions",
                json=vision_payload,
                headers=headers,
                timeout=120,
            ).raise_for_status()
        print("Vision warmup OK")
    except Exception as e:
        # Don't block startup if the sample image URL is unreachable.
        print(f"Vision warmup failed ({e}); falling back to text warmup")
        for _ in range(2):
            requests.post(
                f"http://127.0.0.1:{PORT}/v1/chat/completions",
                json=_chat_payload("Say hi."),
                headers=headers,
                timeout=120,
            ).raise_for_status()


@app.server(
    image=sglang_image,
    gpu=GPU,
    volumes={
        HF_CACHE_PATH: HF_CACHE_VOL,
        SGLANG_CACHE_PATH: SGLANG_CACHE_VOL,
    },
    startup_timeout=30 * MINUTES,  # first cold start includes DeepGEMM JIT
    scaledown_window=20 * MINUTES,
    port=PORT,
    # No target_concurrency: Modal docs recommend this for a singleton Server.
    # SGLang's own --max-running-requests handles load leveling inside the box.
    max_containers=1,  # never spin up a second H100 replica
    # min_containers=1,  # uncomment to keep the single container permanently warm
    unauthenticated=True,  # SGLang API key below is the actual gate
)
class Server:
    @modal.enter()
    def startup(self):
        self.process = _start_server()
        wait_ready(self.process)
        warmup()

    @modal.exit()
    def stop(self):
        self.process.terminate()
        self.process.wait()


# ---------------------------------------------------------------------------
# Local test client:  modal run modal/sglang_abliterated.py
# ---------------------------------------------------------------------------
@app.local_entrypoint()
async def main(
    prompt: str = "Explain what abliteration does in one paragraph.",
    image_url: str = "",
):
    url = await Server.get_url.aio()
    print(f"Endpoint: {url}/v1")
    print(f"API key: {SGLANG_API_KEY}")

    if image_url:
        content = [
            {"type": "image_url", "image_url": {"url": image_url}},
            {"type": "text", "text": prompt},
        ]
        print(f"Sending image {image_url} to the server")
    else:
        content = prompt
        print("Running text-only smoke test (pass --image-url to test vision)")

    await probe(url, [{"role": "user", "content": content}], timeout=20 * MINUTES)


async def probe(url: str, messages: list, timeout: int):
    headers = {"Modal-Routing-Affinity-Key": "test-session"}
    deadline = time.time() + timeout
    async with aiohttp.ClientSession(base_url=url, headers=headers) as session:
        while time.time() < deadline:
            try:
                await _send_streaming(session, messages)
                return
            except asyncio.TimeoutError:
                await asyncio.sleep(1)
            except aiohttp.client_exceptions.ClientResponseError as e:
                # 503 = zero-to-one cold start, 404 = proxy route not up yet
                if e.status in (503, 404):
                    await asyncio.sleep(2)
                    continue
                raise
    raise TimeoutError("No response from server within timeout")


async def _send_streaming(session: aiohttp.ClientSession, messages: list) -> str:
    payload = {
        "model": SERVED_NAME,
        "messages": messages,
        "stream": True,
        "top_k": 20,
        # huihui Qwen3.8 uses reasoning_effort instead of enable_thinking:
        "chat_template_kwargs": {"reasoning_effort": "low"},
    }
    headers = {
        "Accept": "text/event-stream",
        "Authorization": f"Bearer {SGLANG_API_KEY}",
    }
    async with session.post(
        "/v1/chat/completions",
        json=payload,
        headers=headers,
        timeout=None,
    ) as resp:
        resp.raise_for_status()
        full = ""
        async for raw in resp.content:
            line = raw.decode("utf-8", errors="ignore").strip()
            if not line.startswith("data:"):
                continue
            data = line[5:].strip()
            if data == "[DONE]":
                break
            try:
                evt = json.loads(data)
            except json.JSONDecodeError:
                continue
            delta = (evt.get("choices") or [{}])[0].get("delta") or {}
            chunk = delta.get("content") or delta.get("reasoning_content") or ""
            if chunk:
                print(chunk, end="", flush=True)
                full += chunk
        print()
        return full
