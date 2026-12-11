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

## Scope of External Verification vs. Contractual Assurance

- **Directly Verifiable from Outside**:
  1. Mathematical soundness of our formal prepaid billing model (`58` Lean 4 theorems, `0 sorry`, `0` custom axioms: zero balance overdraft, FIFO fund conservation, no expiry-crossing free-ride) and SHA-256 parity against `/.well-known/security-posture.json`.
  2. Single-read async polling lock (`delete_on_read=true`), where the first `GET` returns `X-ZDR-Purged` and an immediate second `GET` returns `HTTP 410 Gone`.
  3. Live TLS 1.3, HSTS preload, CSP, `api.machstt.com` isolation headers, and `/api/status` request/probe/percentile telemetry.
- **Outside External Proof Scope (Governed by Terms, DPA & Internal Runtime Controls)**:
  1. While `HTTP 410 Gone` proves re-reads are blocked over the API, absence of internal server memory copies cannot be proved over HTTP alone and rests on our internal `#![forbid(unsafe_code)]` Rust zeroization controls and binding contractual covenants in our Terms and DPA.
  2. Lean 4 theorems prove the formal billing specification (bridged to production TypeScript/SQLite via 10,000-step differential fuzzing in CI), not the absence of all software bugs across the application stack.

---

## Compliance & Subprocessor Audit Posture

- **Application-Level Audit Status**: MachSTT itself has not yet completed a standalone application-level penetration test or SOC 2 / ISO 27001 audit. We mitigate custody risk structurally by not retaining customer audio or transcripts.
- **API Content Path Subprocessors (SOC 2 Type II Certified)**:
  - **Cloudflare, Inc.** (Global Anycast Edge / D1 / Durable Objects / Queues / Ephemeral R2) — SOC 2 Type II & ISO 27001
  - **Modal Labs, Inc.** (Volatile US NVIDIA GPU Compute) — SOC 2 Type II
- **Billing & Payment Processing (Zero API Audio Access)**:
  - **Polar Software Inc. (Polar.sh)** acts as Merchant of Record for self-serve credit pack checkout and global VAT/sales tax compliance, with payment card credentials processed directly by **Stripe, Inc. (PCI-DSS Level 1 & SOC 2 Type II certified)**.
- **Self-Executing GDPR / UK / Swiss DPA & SCCs**: Automatically incorporated by reference upon acceptance of the Terms of Service and published at [`https://machstt.com/dpa.txt`](https://machstt.com/dpa.txt) (100% automated self-serve; no bespoke redlines or manually countersigned PDFs).
