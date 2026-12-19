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
   - Synchronous requests (`POST /v1/audio/transcriptions`, `POST /v1/run/{model}`, and Playground) execute strictly in Cloudflare Edge RAM and US NVIDIA L4 / L40S GPU container RAM.
   - GPU HTTP ingress, IP-pinned `rustls` TLS downloads, and primary container decoding execute inside a native Rust gateway compiled with `#![forbid(unsafe_code)]`, `RLIMIT_CORE=0`, `RLIMIT_FSIZE=0`, and volatile buffer zeroization (`zeroize::Zeroizing`) of compressed audio, 16 kHz PCM waveforms, custom `dictionary` payloads, and transcript strings immediately after serialization.
3. **Client-Verifiable Single-Read Purge (`HTTP 410 Gone`)**:
   - Remote MCP defaults to `delete_on_read=false` (ttl_1h) for pagination. REST and CLI claim a result once by default. `X-ZDR-Purged: pending_sweep` means physical cleanup will be retried.
   - REST asynchronous queue polling (`GET /v1/queue/requests/{requestId}`) defaults to `delete_on_read=true`: the first `GET` returns `X-ZDR-Purged: true` once temporary object deletion is acknowledged, and an immediate second `GET` returns `HTTP 410 Gone`.
   - Customer `audio_url`, `webhook_url`, and custom `dictionary` terms are never stored in Cloudflare D1 (`audio_url` / `webhook_url` columns are always `NULL`), and in-flight queue URLs and dictionary payloads are sealed with short-lived `AES-256-GCM` (ephemeral R2 dictionary objects >32 KB are deleted immediately upon job completion).

---

## Scope of External Verification vs. Contractual Assurance

- **Directly Verifiable from Outside**:
  1. Single-read async polling lock (`delete_on_read=true`), where the first `GET` returns `X-ZDR-Purged` and an immediate second `GET` returns `HTTP 410 Gone`.
  2. Live `/.well-known/security-posture.json` ZDR TTL manifest, TLS 1.2/1.3 ingress and internal TLS 1.3, HSTS preload, CSP, and `api.machstt.com` isolation headers.
  3. Live `/api/status` request counts, 5-minute synthetic probe pass rates, and `p50` / `p95` latency histograms.
- **Outside External HTTP Proof Scope (Governed by Terms, DPA & Internal Runtime Controls)**:
  1. While `HTTP 410 Gone` proves re-reads are blocked over the API, absence of internal server memory copies or absence of all software bugs cannot be proved over HTTP alone. Those guarantees rest on our internal `#![forbid(unsafe_code)]` Rust zeroization and `RLIMIT_CORE=0` runtime controls, backed by binding contractual covenants in our Terms of Service and DPA.

---

## Compliance & Subprocessor Audit Posture

- **Application-Level Audit Status**: MachSTT itself has not yet completed a standalone application-level penetration test or SOC 2 / ISO 27001 audit. We mitigate custody risk structurally by not retaining customer audio or transcripts.
- **API Content Path Subprocessors (SOC 2 Type II Certified)**:
  - **Cloudflare, Inc.** (Global Anycast Edge / D1 / Durable Objects / Queues / Ephemeral R2) — SOC 2 Type II & ISO 27001
  - **Modal Labs, Inc.** (Volatile US NVIDIA GPU Compute) — SOC 2 Type II
- **Account notifications** — Resend, Inc. (United States / Tokyo region) receives verified addresses and billing or account details only, never API audio or transcripts.
- **Billing & Payment Processing (Zero API Audio Access)**:
  - **Polar Software Inc. (Polar.sh)** acts as Merchant of Record for self-serve credit pack checkout and global VAT/sales tax compliance, with payment card credentials processed directly by **Stripe, Inc. (PCI-DSS Level 1 & SOC 2 Type II certified)**.
- **Self-Executing GDPR / UK / Swiss DPA & SCCs**: Automatically incorporated by reference upon acceptance of the Terms of Service and published at [`https://machstt.com/dpa.txt`](https://machstt.com/dpa.txt) (100% automated self-serve; no bespoke redlines or manually countersigned PDFs).
