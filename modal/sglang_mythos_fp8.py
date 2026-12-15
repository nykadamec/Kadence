"""Abliterated / agentic Qwen3.8-27B (FP8, text + vision) on Modal, 1x H100.

Deploy:  modal deploy modal/sglang_mythos_fp8.py
Smoke:   modal run modal/sglang_mythos_fp8.py
Vision:  modal run modal/sglang_mythos_fp8.py --image-url https://.../photo.jpg

Endpoint: <deployed-url>/v1 (OpenAI-compatible).
The Modal proxy is unauthenticated; SGLang enforces SGLANG_API_KEY itself.

The server reads the key from the Modal Secret named "SGLANG_API_KEY"
(key inside the Secret: SGLANG_API_KEY). The local smoke-test client reads the
same value from the local environment:

    export SGLANG_API_KEY="masakr"
    modal deploy modal/sglang_mythos_fp8.py
    modal run modal/sglang_mythos_fp8.py

Model: medismera/Qwen3.8-27B-OBLITERATED-Mythos-Class-Agentic, revision fp8.
- ~29.9 GB FP8 safetensors, Apache-2.0, abliterated/uncensored.
- Qwen3_5ForConditionalGeneration => vision tower is included; we do NOT pass
  --language-model-only.
- Native context 262144; this file uses 200000.
- Requires --reasoning-parser qwen3 and --tool-call-parser qwen3_coder.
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
# Model
# ---------------------------------------------------------------------------
MODEL_NAME = "medismera/Qwen3.8-27B-OBLITERATED-Mythos-Class-Agentic"
# Pin the fp8 branch to a commit so a branch update cannot change behaviour.
MODEL_REVISION = "40e3561b484fc4c90bfe59d40cb25dc3abf3c047"
SERVED_NAME = "qwen3.8-27b-abliterated-mythos"

GPU = "H100!:1"  # "!" prevents Modal's automatic H100 -> H200 upgrade
PORT = 8000
TARGET_INPUTS = 4
CONTEXT_LENGTH = 200_000

# Server key comes from the Modal Secret; client key comes from local env.
LOCAL_API_KEY = os.environ.get("SGLANG_API_KEY", "masakr")

# SGLang >= 0.5.19 is required for Qwen3.8. Pinned image = reproducible.
sglang_image = modal.Image.from_registry(
    "lmsysorg/sglang:v0.5.19-cu130-runtime"
).entrypoint([])

# Modal cannot mount a Volume over a non-empty path; use clean mount points.
HF_CACHE_VOL = modal.Volume.from_name("huggingface-cache", create_if_missing=True)
HF_CACHE_PATH = "/mnt/hf-cache"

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

app = modal.App("sglang-mythos-qwen38-fp8")


def _start_server(api_key: str) -> subprocess.Popen:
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
        "1",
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
        api_key,
        "--enable-metrics",
    ]
    # Optional in-checkpoint MTP speculation (may need tuning of memory ratio):
    # cmd += [
    #     "--speculative-algorithm", "EAGLE",
    #     "--speculative-num-steps", "3",
    #     "--speculative-eagle-topk", "1",
    #     "--speculative-num-draft-tokens", "4",
    # ]

    print("Starting SGLang server with command:")
    print(*cmd)
    return subprocess.Popen(cmd, start_new_session=True)


def wait_ready(process: subprocess.Popen, timeout: int = 15 * MINUTES) -> None:
    import requests

    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            rc = process.poll()
            if rc is not None:
                raise subprocess.CalledProcessError(rc, cmd=process.args)
            requests.get(
                f"http://127.0.0.1:{PORT}/health", timeout=5
            ).raise_for_status()
            return
        except (
            subprocess.CalledProcessError,
            requests.exceptions.ConnectionError,
            requests.exceptions.HTTPError,
        ):
            time.sleep(5)
    raise TimeoutError(f"SGLang server not ready within {timeout} seconds")


SAMPLE_IMAGE_URL = "https://modal-cdn.com/golden-gate-bridge.jpg"


def _chat_payload(content, max_tokens: int = 16) -> dict:
    return {
        "model": SERVED_NAME,
        "messages": [{"role": "user", "content": content}],
        "max_tokens": max_tokens,
        # Keep the warmup cheap; Mythos protocol reasons by default.
        "chat_template_kwargs": {"reasoning_effort": "low"},
    }


def warmup(api_key: str) -> None:
    """Warm both the text path and the vision encoder before going live."""
    import requests

    headers = {"Authorization": f"Bearer {api_key}"}
    vision_payload = _chat_payload(
        [
            {"type": "image_url", "image_url": {"url": SAMPLE_IMAGE_URL}},
            {"type": "text", "text": "What is in this image? Answer briefly."},
        ]
    )
    try:
        for _ in range(2):
            requests.post(
                f"http://127.0.0.1:{PORT}/v1/chat/completions",
                json=vision_payload,
                headers=headers,
                timeout=180,
            ).raise_for_status()
        print("Vision warmup OK")
    except Exception as exc:
        # Do not block startup if the sample image URL is unreachable.
        print(f"Vision warmup failed ({exc}); falling back to text warmup")
        for _ in range(2):
            requests.post(
                f"http://127.0.0.1:{PORT}/v1/chat/completions",
                json=_chat_payload("Say hi."),
                headers=headers,
                timeout=180,
            ).raise_for_status()


@app.server(
    image=sglang_image,
    gpu=GPU,
    volumes={
        HF_CACHE_PATH: HF_CACHE_VOL,
        SGLANG_CACHE_PATH: SGLANG_CACHE_VOL,
    },
    startup_timeout=30 * MINUTES,  # first start includes weight download + JIT
    scaledown_window=20 * MINUTES,
    port=PORT,
    max_containers=1,  # single H100 replica only
    # min_containers=1,  # uncomment only if you want a permanently warm replica
    secrets=[modal.Secret.from_name("SGLANG_API_KEY")],
    unauthenticated=True,  # SGLang API key is the real gate
)
class Server:
    @modal.enter()
    def startup(self) -> None:
        api_key = os.environ["SGLANG_API_KEY"]
        self.process = _start_server(api_key)
        wait_ready(self.process)
        warmup(api_key)

    @modal.exit()
    def stop(self) -> None:
        self.process.terminate()
        self.process.wait(timeout=60)


# ---------------------------------------------------------------------------
# Local test client
# ---------------------------------------------------------------------------
@app.local_entrypoint()
async def main(
    prompt: str = "Explain what abliteration does in one paragraph.",
    image_url: str = "",
) -> None:
    url = await Server.get_url.aio()
    print(f"Endpoint: {url}/v1")
    print(f"API key: {LOCAL_API_KEY}")

    if image_url:
        content = [
            {"type": "image_url", "image_url": {"url": image_url}},
            {"type": "text", "text": prompt},
        ]
        print(f"Sending image {image_url} to the server")
    else:
        content = prompt
        print("Running text-only smoke test (pass --image-url to test vision)")

    await probe(
        url,
        [{"role": "user", "content": content}],
        api_key=LOCAL_API_KEY,
        timeout=20 * MINUTES,
    )


async def probe(url: str, messages: list, api_key: str, timeout: int) -> None:
    headers = {"Modal-Routing-Affinity-Key": "test-session"}
    deadline = time.time() + timeout
    async with aiohttp.ClientSession(base_url=url, headers=headers) as session:
        while time.time() < deadline:
            try:
                await _send_streaming(session, messages, api_key)
                return
            except asyncio.TimeoutError:
                await asyncio.sleep(1)
            except aiohttp.client_exceptions.ClientResponseError as exc:
                # 503 = zero-to-one cold start, 404 = proxy route not up yet
                if exc.status in (503, 404):
                    await asyncio.sleep(2)
                    continue
                raise
    raise TimeoutError("No response from server within timeout")


async def _send_streaming(
    session: aiohttp.ClientSession, messages: list, api_key: str
) -> str:
    payload = {
        "model": SERVED_NAME,
        "messages": messages,
        "stream": True,
        "top_k": 20,
        "chat_template_kwargs": {"reasoning_effort": "low"},
    }
    headers = {
        "Accept": "text/event-stream",
        "Authorization": f"Bearer {api_key}",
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
