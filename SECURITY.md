# Security Policy & Zero-Data-Retention Verification

## Responsible Vulnerability Disclosure

Mugen Studio Inc. (無限スタジオ株式会社) welcomes good-faith security research.

- **Security Contact**: `machstt@mugen-studio.com`
- **RFC 9116 Manifest**: [`https://machstt.com/.well-known/security.txt`](https://machstt.com/.well-known/security.txt)
- **Machine-Readable Security Posture**: [`https://api.machstt.com/.well-known/security-posture.json`](https://api.machstt.com/.well-known/security-posture.json)
- **Security Architecture & Data Lifecycle**: [`https://machstt.com/trust`](https://machstt.com/trust)

Please report suspected vulnerabilities privately with reproduction steps to `machstt@mugen-studio.com` before public disclosure. Avoid testing against other customers' accounts or conducting volumetric denial-of-service attacks.

---

## Technical Zero-Data-Retention (ZDR) Architecture

1. **Zero Model Training or Human Review**: Customer audio waveforms, filenames, URLs, and transcripts are never used to train, fine-tune, or evaluate AI models, and no human personnel can inspect in-flight payloads.
2. **Synchronous Volatile-RAM Execution (`0` Persistent Disk Bytes)**:
   - Synchronous requests (`POST /v1/audio/transcriptions`, `POST /v1/run/{model}`, and Playground) execute strictly in Cloudflare Edge RAM and US NVIDIA L4 GPU container RAM.
   - GPU HTTP ingress, IP-pinned `rustls` TLS downloads, and primary container decoding execute inside a native Rust gateway compiled with `#![forbid(unsafe_code)]`, `RLIMIT_CORE=0`, `RLIMIT_FSIZE=0`, and volatile buffer zeroization (`zeroize::Zeroizing`) of compressed audio, 16 kHz PCM waveforms, and transcript strings immediately after serialization.
3. **Client-Verifiable Single-Read Purge (`HTTP 410 Gone`)**:
   - Asynchronous queue polling (`GET /v1/queue/requests/{requestId}`) defaults to `delete_on_read=true`: the first `GET` returns `X-ZDR-Purged: true` once temporary object deletion is acknowledged, and an immediate second `GET` returns `HTTP 410 Gone`.
   - Customer `audio_url` and `webhook_url` columns in Cloudflare D1 are always `NULL` (never stored), and in-flight queue URLs are sealed with short-lived `AES-256-GCM`.

---

## Compliance & Third-Party Audit Posture

- **Application-Level Audit Status**: MachSTT itself has not yet completed a standalone application-level SOC 2 or ISO 27001 audit (planned as enterprise demand grows). We mitigate custody risk structurally by not retaining customer audio or transcripts.
- **SOC 2 Type II Certified Subprocessors**:
  - **Cloudflare, Inc.** (Global Anycast Edge / D1 / Durable Objects / Queues / Ephemeral R2) — SOC 2 Type II & ISO 27001
  - **Modal Labs, Inc.** (Volatile US NVIDIA GPU Compute) — SOC 2 Type II
  - **Polar Software Inc. / Stripe, Inc.** (Merchant of Record Billing; zero access to API audio traffic) — SOC 2 Type II & PCI-DSS Level 1
- **GDPR / UK / Swiss DPA & SCCs**: Published at [`https://machstt.com/dpa.txt`](https://machstt.com/dpa.txt) (countersigned enterprise PDFs available via `machstt@mugen-studio.com`).
