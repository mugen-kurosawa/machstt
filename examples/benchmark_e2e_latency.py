#!/usr/bin/env python3
"""Reproducible End-to-End Client Wall-Clock Latency Benchmark for MachSTT.

Measures complete HTTP round-trip time from your client location (TLS handshake/reuse +
multipart upload + server audio decode + GPU model inference + JSON download) alongside
server-reported `X-Audio-Decode-Ms` and `X-Gpu-Inference-Ms` response headers.

Zero third-party dependencies required (uses Python 3 standard library only).
On macOS, automatically synthesizes spoken `.m4a` AAC test clips (`10s`, `60s`, `600s`, `3600s`)
using `/usr/bin/say` and `/usr/bin/afconvert`; on Linux/Windows, pass your own audio file(s)
or let the script generate standard 16 kHz PCM `.wav` clips.

Usage:
  MACHSTT_API_KEY=sk_live_... python3 examples/benchmark_e2e_latency.py
  MACHSTT_API_KEY=sk_live_... python3 examples/benchmark_e2e_latency.py --durations 10,60,600
  MACHSTT_API_KEY=sk_live_... python3 examples/benchmark_e2e_latency.py --file ./your_meeting.m4a
"""

from __future__ import annotations

import argparse
import json
import math
import os
import pathlib
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import urllib.request
import uuid
import wave


API_URL = "https://api.machstt.com/v1/audio/transcriptions"
MODELS = ("mach-1-fast", "mach-1-standard", "mach-1-diarize")


def post_transcription(api_key: str, model: str, file_path: pathlib.Path) -> dict:
    boundary = "----MachSTTBench" + uuid.uuid4().hex
    audio_bytes = file_path.read_bytes()
    mime = "audio/wav" if file_path.suffix.lower() == ".wav" else "audio/mp4"
    body = (
        f'--{boundary}\r\nContent-Disposition: form-data; name="model"\r\n\r\n{model}\r\n'
        f'--{boundary}\r\nContent-Disposition: form-data; name="language"\r\n\r\nen\r\n'
        f'--{boundary}\r\nContent-Disposition: form-data; name="response_format"\r\n\r\njson\r\n'
        f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="{file_path.name}"\r\n'
        f"Content-Type: {mime}\r\n\r\n"
    ).encode("utf-8") + audio_bytes + f"\r\n--{boundary}--\r\n".encode("utf-8")

    req = urllib.request.Request(
        API_URL,
        data=body,
        method="POST",
        headers={
            "Authorization": f"Bearer {api_key}",
            "Content-Type": f"multipart/form-data; boundary={boundary}",
            "User-Agent": "MachSTT-Public-Latency-Benchmark/1.0",
        },
    )
    t0 = time.perf_counter()
    with urllib.request.urlopen(req, timeout=120) as resp:
        raw_resp = resp.read().decode("utf-8")
        wall_ms = round((time.perf_counter() - t0) * 1000, 1)
        hdrs = {k.lower(): v for k, v in resp.headers.items()}
        parsed = json.loads(raw_resp)
        return {
            "model": hdrs.get("x-model-id", model),
            "model_version": hdrs.get("x-model-version", ""),
            "file_name": file_path.name,
            "file_bytes": len(audio_bytes),
            "audio_duration_s": float(hdrs.get("x-audio-duration-seconds", "0")),
            "client_wall_ms": wall_ms,
            "server_decode_ms": float(hdrs.get("x-audio-decode-ms", "0")),
            "server_gpu_inference_ms": float(hdrs.get("x-gpu-inference-ms", "0")),
            "server_gpu_process_ms": float(hdrs.get("x-gpu-process-ms", "0")),
            "cost_micro_usd": int(hdrs.get("x-cost-micro-usd", "0")),
            "transcript_chars": len(parsed.get("text", "")),
        }


def build_synthetic_clips(tmp_dir: pathlib.Path, durations_s: list[int]) -> list[pathlib.Path]:
    say_bin = shutil.which("say")
    afconvert_bin = shutil.which("afconvert")
    out_paths: list[pathlib.Path] = []

    if say_bin and afconvert_bin:
        base_wav = tmp_dir / "base10.wav"
        phrase = (
            "This is an end to end speech recognition latency benchmark measuring TLS upload, "
            "container audio decoding, and GPU model inference wall clock time."
        )
        subprocess.run(
            [say_bin, "-v", "Samantha", "--data-format=LEI16@16000", "-o", str(base_wav), phrase],
            check=True,
        )
        with wave.open(str(base_wav), "rb") as wf:
            frames = wf.readframes(wf.getnframes())
        exact_10s = (frames * 4)[: 16000 * 2 * 10]
        for dur in durations_s:
            wav_p = tmp_dir / f"clip_{dur}s.wav"
            m4a_p = tmp_dir / f"clip_{dur}s.m4a"
            full_tens, rem_s = divmod(dur, 10)
            with wave.open(str(wav_p), "wb") as out_wf:
                out_wf.setnchannels(1)
                out_wf.setsampwidth(2)
                out_wf.setframerate(16000)
                for _ in range(full_tens):
                    out_wf.writeframes(exact_10s)
                if rem_s > 0:
                    out_wf.writeframes(exact_10s[: 16000 * 2 * rem_s])
            subprocess.run(
                [afconvert_bin, "-f", "m4af", "-d", "aac", "-b", "32000", str(wav_p), str(m4a_p)],
                check=True,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            wav_p.unlink(missing_ok=True)
            out_paths.append(m4a_p)
        return out_paths

    # Cross-platform fallback: 16 kHz mono PCM WAV modulated tone
    one_sec = bytearray()
    for i in range(16000):
        sample = int(8000 * math.sin(2.0 * math.pi * 320.0 * (i / 16000.0)))
        one_sec.extend(struct.pack("<h", sample))
    for dur in durations_s:
        wav_p = tmp_dir / f"clip_{dur}s.wav"
        with wave.open(str(wav_p), "wb") as out_wf:
            out_wf.setnchannels(1)
            out_wf.setsampwidth(2)
            out_wf.setframerate(16000)
            for _ in range(dur):
                out_wf.writeframes(one_sec)
        out_paths.append(wav_p)
    return out_paths


def main() -> None:
    parser = argparse.ArgumentParser(description="MachSTT End-to-End API Latency Benchmark")
    parser.add_argument("--file", type=str, help="Optional custom audio file to benchmark")
    parser.add_argument(
        "--durations",
        type=str,
        default="10,60,600",
        help="Comma-separated synthetic audio durations in seconds (default: 10,60,600)",
    )
    parser.add_argument("--out", type=str, help="Optional output JSON report path")
    args = parser.parse_args()

    api_key = os.environ.get("MACHSTT_API_KEY", "").strip()
    if not api_key:
        print("Error: Set MACHSTT_API_KEY=sk_live_... before running.", file=sys.stderr)
        sys.exit(1)

    tmp_dir = pathlib.Path(tempfile.mkdtemp(prefix="machstt_e2e_bench_"))
    try:
        if args.file:
            files = [pathlib.Path(args.file).resolve()]
        else:
            durs = [max(1, int(x.strip())) for x in args.durations.split(",") if x.strip()]
            files = build_synthetic_clips(tmp_dir, durs)

        runs = []
        print(f"{'Model':<26} {'Clip':<14} {'Wall (ms)':>10} {'Decode (ms)':>12} {'GPU (ms)':>10} {'Cost ($)':>10}")
        print("-" * 86)
        for model in MODELS:
            for fp in files:
                res = post_transcription(api_key, model, fp)
                runs.append(res)
                usd = res["cost_micro_usd"] / 1_000_000.0
                print(
                    f"{model:<26} {fp.name:<14} {res['client_wall_ms']:>10.1f} "
                    f"{res['server_decode_ms']:>12.1f} {res['server_gpu_inference_ms']:>10.1f} "
                    f"{usd:>10.6f}"
                )

        if args.out:
            out_path = pathlib.Path(args.out)
            out_path.write_text(json.dumps({"measured_at_utc": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "runs": runs}, indent=2) + "\n")
            print(f"\nSaved JSON report to {out_path}")
    finally:
        for p in tmp_dir.glob("*"):
            p.unlink(missing_ok=True)
        tmp_dir.rmdir()


if __name__ == "__main__":
    main()
