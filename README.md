# MachSTT — Official SDK Cookbook & Verifiable Security Proofs

[![Formal Proofs & Live ZDR Posture](https://github.com/mugen-kurosawa/machstt/actions/workflows/verify.yml/badge.svg)](https://github.com/mugen-kurosawa/machstt/actions/workflows/verify.yml)

**MachSTT** ([https://machstt.com](https://machstt.com)) is an ultra-fast, Zero-Data-Retention (ZDR) Speech-to-Text API platform serving Apache-2.0 **Cohere Transcribe 2.0** (`$0.03/hr`) and **Cohere Transcribe 2.0 Nano** (`$0.01/hr`) through a drop-in OpenAI-compatible REST endpoint (`https://api.machstt.com/v1`), with native **10ms word-level timestamps** across 14 languages at `$0` surcharge.

> **日本語概要**: **MachSTT**（[https://machstt.com](https://machstt.com)）は、**無限スタジオ株式会社**（東京都渋谷区 / 国税庁法人番号: `9011001176126` / 代表取締役 黒澤 晴貴 / [https://mugen-studio.com](https://mugen-studio.com)）が開発・運営する Zero Data Retention（音声・テキスト非保存）の超高速文字起こし API です。OpenAI SDK の `base_url` を1行差し替えるだけで、1時間の音声を約1.3秒・`$0.01` から処理できます。

---

## Repository Scope

This public repository contains **developer integration artifacts and independently verifiable security/billing proofs**:

- [`openapi.json`](./openapi.json) — OpenAPI 3.1 specification (`https://api.machstt.com/openapi.json`)
- [`llms.txt`](./llms.txt) — Machine-readable LLM & coding-agent reference (`https://machstt.com/llms.txt`)
- [`benchmarks/tokyo_to_useast_e2e_latency.json`](./benchmarks/tokyo_to_useast_e2e_latency.json) & [`examples/benchmark_e2e_latency.py`](./examples/benchmark_e2e_latency.py) — Raw measured end-to-end HTTP wall-clock latency from Tokyo, Japan across the Pacific to US East NVIDIA L4 GPUs (10s to 1-hour speech) + zero-dependency reproduction script
- [`verification/BillingProofs.lean`](./verification/BillingProofs.lean) & [`verification/AuditAxioms.lean`](./verification/AuditAxioms.lean) — Kernel-checked **Lean 4** formal proofs (`58` theorems, `0 sorry`, `0` custom axioms) of prepaid per-second metering, multi-lot horizon reservation (`reserveHold_exact_iff`), FIFO expiration conservation, and zero expiry free-ride (`https://api.machstt.com/BillingProofs.lean`)
- [`examples/`](./examples) — Copy-pasteable Python & TypeScript OpenAI SDK quickstarts and live Zero-Data-Retention verification scripts
- [`SECURITY.md`](./SECURITY.md) — Responsible disclosure policy (`machstt@mugen-studio.com`), verification scope boundaries, subprocessor SOC 2 Type II coverage, and live cryptographic verification guide

---

## 1-Minute Quickstart (OpenAI SDK Drop-In)

### Python (`openai`)

```python
from openai import OpenAI

client = OpenAI(
    api_key="sk_live_YOUR_API_KEY",
    base_url="https://api.machstt.com/v1",
)

with open("meeting.m4a", "rb") as audio_file:
    tx = client.audio.transcriptions.create(
        model="cohere-transcribe-2",  # $0.03/hr flagship (or "cohere-transcribe-2-nano" at $0.01/hr)
        file=audio_file,
        response_format="verbose_json",
        timestamp_granularities=["word", "segment"],
    )

print(tx.text)
for w in (tx.words or [])[:5]:
    print(f"[{w.start:.2f}s -> {w.end:.2f}s] {w.word}")
```

### TypeScript / Node.js (`openai`)

```ts
import fs from "node:fs";
import OpenAI from "openai";

const client = new OpenAI({
  apiKey: process.env.MACHSTT_API_KEY,
  baseURL: "https://api.machstt.com/v1",
});

const tx = await client.audio.transcriptions.create({
  model: "cohere-transcribe-2-nano",
  file: fs.createReadStream("clip.m4a"),
  response_format: "verbose_json",
  timestamp_granularities: ["word", "segment"],
});

console.log(tx.text);
```

---

## Models, Pricing & Honest v1 Scope

| Model ID | Base Open-Weight Model (Apache-2.0) | Price (USD) | Sustained Throughput | Best For |
| :--- | :--- | :--- | :--- | :--- |
| `cohere-transcribe-2-nano` | `CohereLabs/cohere-transcribe-2.0-nano` | **$0.01 / hour** (`42 micro_usd` 15s min) | ~2,618x real-time (~1.3s / hr) | High-volume archives, drafts, cost-critical pipelines |
| `cohere-transcribe-2` | `CohereLabs/cohere-transcribe-2.0` | **$0.03 / hour** (`125 micro_usd` 15s min) | ~832x real-time | Meetings, interviews, Japanese/multilingual domain terms |

- **Supported Languages (14 + `auto` LID)**: `en`, `ja`, `ko`, `zh`, `es`, `fr`, `de`, `it`, `pt`, `nl`, `pl`, `vi`, `el`, `ar`.
- **Formats & Features**: `json`, `verbose_json`, `text`, `srt`, `vtt`, `transcript_mode` (`verbatim` | `clean`), 10ms `word` & natural phrase `segment` timestamps (`$0` surcharge), up to `100 MB` zero-buffer sync and `1 GB / 4 hours` async queue.
- **v1 Scope & Self-Serve Model**: Purpose-built for pre-recorded file and batch transcription (live WebSocket streaming and speaker diarization are not included in v1). Delivered 100% automated self-serve for developers and businesses (18+); Mainland China (PRC, excluding Hong Kong & Taiwan) and sanctioned territories are excluded.

---

## Measured End-to-End Client Wall-Clock Latency (Tokyo Client -> US East GPU)

While `1.3s / hr (2,618x)` and `4.3s / hr (832x)` describe sustained GPU inference throughput on decoded audio, developers care most about **full end-to-end HTTP round-trip time** (TLS upload + container audio decode + GPU inference + JSON download).

Below are live production measurements from **Tokyo, Japan (`NRT` Edge -> US East NVIDIA L4)** using `32 kbps` AAC (`.m4a`) speech clips (raw log in [`benchmarks/tokyo_to_useast_e2e_latency.json`](./benchmarks/tokyo_to_useast_e2e_latency.json); reproduce from your own location with `MACHSTT_API_KEY=sk_live_... python3 examples/benchmark_e2e_latency.py`):

| Audio Duration (`.m4a` Size) | Model | Client Wall-Clock (Tokyo -> US, Warm) | Server Audio Decode (`X-Audio-Decode-Ms`) | Pure GPU Inference (`X-Gpu-Inference-Ms`) |
| :--- | :--- | :---: | :---: | :---: |
| **10 sec** (`47 KB`) | `cohere-transcribe-2-nano` | **1.06 – 1.26 s** | `5 ms` | `91 – 97 ms` |
| **1 min** (`254 KB`) | `cohere-transcribe-2-nano` | **1.54 – 2.04 s** | `30 ms` | `299 – 480 ms` |
| **10 min** (`2.49 MB`) | `cohere-transcribe-2-nano` | **3.90 s** | `328 ms` | `1.36 s` |
| **1 hour** (`14.9 MB`) | `cohere-transcribe-2-nano` | **8.24 s** | `1.91 s` | `2.61 s` |
| **10 sec** (`47 KB`) | `cohere-transcribe-2` (2B) | **0.83 – 1.52 s** | `6 ms` | `158 – 163 ms` |
| **1 min** (`254 KB`) | `cohere-transcribe-2` (2B) | **1.96 – 2.15 s** | `30 ms` | `447 – 605 ms` |
| **10 min** (`2.49 MB`) | `cohere-transcribe-2` (2B) | **4.62 s** | `334 ms` | `1.95 s` |
| **1 hour** (`14.9 MB`) | `cohere-transcribe-2` (2B) | **12.63 s** | `1.93 s` | `5.69 s` |

> **Cold-Start Disclosure**: When a GPU pool has been completely idle (`>60s` with zero traffic) and scaled to zero, container snapshot restore adds `~12s` (Nano) or `~23s` (2B) to the first request only; all subsequent active requests respond at warm latency.

---

## Independently Verifiable Security & Zero Data Retention

You do not need to take marketing prose on faith. Verify every guarantee directly from your terminal:

```bash
# 1. Inspect live machine-readable security posture & corporate registration
curl -fsS https://api.machstt.com/.well-known/security-posture.json | jq .

# 2. Verify SHA-256 parity between live /BillingProofs.lean and security-posture.json
curl -fsS https://api.machstt.com/BillingProofs.lean | shasum -a 256

# 3. Check live operational status & 14-day non-5xx availability
curl -fsS https://api.machstt.com/api/status | jq .

# 4. Run Lean 4 kernel proof & axiom verification locally (requires elan / Lean 4.36.0)
cd verification
LEAN_PATH="$(pwd)" lean -o BillingProofs.olean BillingProofs.lean
LEAN_PATH="$(pwd)" lean --run AuditAxioms.lean
```

---

## Operator & Corporate Governance (運営法人情報)

| Item | Details |
| :--- | :--- |
| **Legal Entity** | **Mugen Studio Inc. (無限スタジオ株式会社)** |
| **Japan NTA Corporate Number** | `9011001176126` ([METI gBizINFO Public Registry](https://info.gbiz.go.jp/hojin/ichiran?hojinBango=9011001176126)) |
| **Representative Director** | Haruki Kurosawa, Representative Director & CEO (代表取締役 黒澤 晴貴) |
| **Registered Head Office** | Shibuya Dogenzaka Tokyu Bldg. 2F-C, 1-10-8 Dogenzaka, Shibuya-ku, Tokyo 150-0043, Japan |
| **Corporate Website** | [https://mugen-studio.com](https://mugen-studio.com) |
| **Speech-AI Track Record** | Developer & operator of [**無限もじおこし (Mugen Mojiokoshi)**](https://mugen-mojiokoshi.com) on iOS App Store & Google Play (covered by independent tech media including Impress 窓の杜; serving consumer & B2B team plans). MachSTT powers our own production transcription workloads and is **100% bootstrapped** (zero external VC pressure to retain or monetize customer audio). |
| **Legal & Compliance Docs** | [Security & ZDR (`/trust`)](https://machstt.com/trust) · [System Status (`/status`)](https://machstt.com/status) · [Terms (`/terms`)](https://machstt.com/terms) · [Privacy (`/privacy`)](https://machstt.com/privacy) · [GDPR DPA (`/dpa.txt`)](https://machstt.com/dpa.txt) · [Commercial Disclosure (`/legal`)](https://machstt.com/legal) |
| **Support & Security Contact** | `machstt@mugen-studio.com` ([`/.well-known/security.txt`](https://machstt.com/.well-known/security.txt)) |
