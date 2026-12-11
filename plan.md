# VexMail — v1.0 Architecture & Implementation Plan

> **Goal:** A fast, privacy-first mail client written in Vex that ships as a **single binary** running either as a **native desktop app** (`ui.Renderer.Auto`) or a **self-hosted SSR webmail app** (`pkgs/web` + `ui.handle_ssr_event` with built-in authentication), featuring **local AI email screening** that scores incoming mail by spam % and importance % and routes it into user-configurable smart inboxes.

---

## 1. Confirmed v1 Decisions

- **Default smart inbox names:** **Focus**, **Feed**, **Screener**, **Junk** (all ranges & names editable in Settings).
- **Mail protocols (v1):** **IMAP + SMTP** first (with `mail.jmap` deferred to v2, keeping the sync layer clean enough to add it later).
- **Embedded AI engine:** **`llama.cpp` as a git submodule** (`vendor/llama.cpp`) built via CMake, bridged into Vex through a thin C++ facade (`native/ai_bridge/ai_bridge.hpp`) via `@cpp_import`.
- **VPS SSR authentication:** **Built-in login system** using `pkgs/web` (`web.auth` + `std.crypto.argon2` + `HttpOnly` session cookies) wrapping `ui.render_static_html` & `ui.handle_ssr_event`.
- **In-UI AI model setup:** Full **AI Settings & Model Manager** in the UI (both Desktop and Web) where users can paste a direct `.gguf` URL (or pick a preset), download with live progress, switch/delete models, configure threads/GPU layers, or point to an external HTTP backend.

---

## 2. Core Capabilities (v1 Scope)

### Included in v1
- **Dual-mode single binary:**
  - **Desktop mode** (`vexmail`): Native GPU app using `ui` + `uic` + `app.lifecycle`.
  - **Webmail SSR mode** (`vexmail --web --port 7425`): Interactive SSR server powered by `pkgs/web` (`web.auth` session-protected routes) + `ui.render_static_html` / `ui.handle_ssr_event`, reusing the exact same `VexMailView` UI as Desktop.
- **Built-in Web Login System:**
  - Argon2id-hashed password (`std.crypto.argon2`), `HttpOnly` + `SameSite=Lax` session cookies, CSRF protection, login rate-limiting, and logout.
  - First-run web setup flow (or `vexmail auth set-password` CLI command) so the VPS instance is locked down before exposing it behind Caddy/Nginx TLS.
- **Email Protocols (`mail` package):**
  - **IMAP** (`mail.imap`): TLS/STARTTLS, folder list, UID fetch, UIDPLUS, CONDSTORE/QRESYNC incremental sync, and IDLE push in a background thread.
  - **SMTP** (`mail.smtp`): TLS/STARTTLS, AUTH PLAIN/LOGIN/XOAUTH2, persistent outbox queue with retry.
  - **MIME** (`mail.mime`): RFC 5322 + MIME parsing, UTF-8 decoding, plain-text extraction + safe HTML-to-text fallback, attachment metadata & download, Draft building.
- **Local-First Storage (`web.table` + `app.settings`):**
  - Embedded transactional typed tables (`web.table`, backed by `std.kv` + `std.pack`) storing cached headers, bodies, sync cursors (`UIDVALIDITY` / `HIGHESTMODSEQ`), AI scores, user overrides, and outbox items.
  - Layered TOML settings (`app.settings`) for accounts, AI engine/model config, and custom triage bucket rules.
  - Crash-safe draft autosave (`app.recovery`) and rotating logs (`app.log`).
- **Local AI Triage & Smart Inboxes:**
  - Background screening worker reads incoming emails and assigns `spam_pct` (`0..100`), `importance_pct` (`0..100`), and a short 1-line `reason`.
  - Emails route into configurable score-range buckets (**Focus / Feed / Screener / Junk**).
  - Easy **UI Model Manager**: paste any `.gguf` URL (e.g. Hugging Face link) or choose a preset, download in the background with live progress, manage local GGUF files, tune CPU threads / GPU layers, and run a 1-click test score.
  - Pluggable `MailScorer` interface supporting:
    1. **Embedded `llama.cpp`** (`vendor/llama.cpp` + `@cpp_import`) — primary self-contained engine.
    2. **External OpenAI-compatible HTTP** (`std.http.client`) — optional fallback for `llama-server` / Ollama.
    3. **Deterministic `MockScorer`** — for fast headless `vmm test` runs.

### Deferred to v2+
- JMAP support (`mail.jmap`).
- Multi-user webmail accounts with separate mailboxes & RBAC.
- Sandboxed rich-HTML email rendering (v1 renders sanitized text + structured blocks; remote images blocked by default).
- AI reply drafting, thread summarization, and semantic search.
- Multi-account unified inbox (v1 keeps `account_id` in the data model so adding it later is non-breaking).
- Calendar / contacts / PGP/S-MIME.

---

## 3. Smart Inboxes: AI Scoring & Bucket Design

Incoming mail is evaluated on two independent axes:
- **Spam % (`0–100`)**: Likelihood the message is unsolicited junk, phishing, or bulk marketing.
- **Importance % (`0–100`)**: Likelihood the message needs timely human attention (real people, direct replies, urgent bills/security alerts, active threads).

### Default Smart Buckets
Rules are evaluated **top-to-bottom** (first match wins), and every name and score range is editable in Settings:

| Priority | Default Name | Spam % Range | Importance % Range | Purpose |
| :--- | :--- | :---: | :---: | :--- |
| 1 | **Focus** | `0 – 15%` | `60 – 100%` | High-signal mail that deserves immediate attention (humans, direct threads, urgent notices). |
| 2 | **Feed** | `0 – 25%` | `0 – 59%` | Legitimate but low-urgency mail (newsletters, receipts, shipping updates, automated notifications). |
| 3 | **Screener** | `16 – 70%` | `0 – 100%` | Borderline / uncertain messages waiting for a quick human glance (cold outreach, ambiguous promos). |
| 4 | **Junk** | `71 – 100%` | `0 – 100%` | High-confidence spam, phishing, and unwanted bulk mail. |

### System Buckets & Overrides
- **Pending (Screening):** Temporary indicator/bucket for newly synced messages waiting in the AI queue.
- **Manual overrides:** Moving a message to another bucket records `user_bucket_override` in `std.kv` so re-scoring never overrides the user's decision.
- **Sender rules (fast-path):** Allowlist (VIP senders -> auto `Focus`, bypass AI) and blocklist (auto `Junk`).
- **Lightweight feedback loop:** User corrections ("Not Spam" / "Mark Junk") record sender/domain preferences and can feed recent corrections as few-shot examples into the AI prompt.

---

## 4. Local AI Integration & In-UI Model Manager

### Pluggable `MailScorer` Interface

```vex
// src/ai/scorer.vx
pub struct ScoreInput {
    pub string from_addr;
    pub string from_name;
    pub string subject;
    pub string auth_results;   // SPF/DKIM/DMARC header summary if present
    pub string body_excerpt;   // Cleaned plain text, truncated (~1500 chars)
}

pub struct ScoreOutput {
    pub u8 spam_pct;           // 0..100
    pub u8 importance_pct;     // 0..100
    pub string reason;         // <= 120 chars
}

pub interface MailScorer {
    Result<ScoreOutput, AiError> score(mut self, ScoreInput* input, mut Allocator alloc);
    bool is_ready(self);
}
```

### Embedded `llama.cpp` via Git Submodule + `@cpp_import`
- **Submodule:** `vendor/llama.cpp` pinned to a known-good release tag.
- **Build:** A small CMake script (`native/CMakeLists.txt` + `scripts/build_native.sh`) compiles `llama.cpp` (with optional Vulkan/CUDA/Metal flags on desktop, or pure CPU AVX2/NEON on VPS) + our thin wrapper `native/ai_bridge/ai_bridge.cpp` into `native/build/libai_bridge` + `libllama` + `libggml`.
- **Vex Integration:** `vmm.toml` configures `[cpp]` (`include_dirs = ["native/ai_bridge"]`, `lib_dirs = ["native/build"]`, `libs = ["ai_bridge", "llama", "ggml"]`) and `[[runtime_libs]]` so shared libraries are copied next to the `VexMail` binary automatically.
- **Why a thin C++ facade (`ai_bridge.hpp`) instead of raw `@c_import("llama.h")`:**
  - Keeps tokenization, KV-cache clearing, batch decoding, and **GBNF grammar-constrained JSON decoding** cleanly encapsulated in ~150 lines of C++.
  - `std::string` bridges automatically to Vex `string`.
  - Guarantees strictly valid JSON output:
    ```json
    {"spam": 12, "importance": 84, "reason": "Direct reply from colleague about project deadline"}
    ```
  - Isolates Vex code from upstream `llama.cpp` API changes.

### Easy In-UI AI Settings & Model Manager (`src/ui/settings_ui.vx` + `src/ai/models.vx`)
Users can set up and manage local AI completely inside the app (both Desktop and Web SSR) without touching a terminal:
1. **Quick-Add by URL:**
   - Paste any direct `.gguf` download URL (e.g., a Hugging Face resolve URL like `https://huggingface.co/.../resolve/main/model.Q4_K_M.gguf`) into a text field and click **Download**.
   - Validates the URL (`https://` / `.gguf` filename extraction), follows redirects via `std.http.client`, streams directly to `app.paths.data/models/<filename>.gguf.part` on a background thread, updates an atomic progress struct (`bytes_downloaded`, `total_bytes`, `status`, `cancel_flag`), and atomically renames to `.gguf` on completion.
2. **Curated One-Click Presets:**
   - Built-in preset list with RAM/size badges so users don't have to hunt for GGUF links:
     - *Lightweight (VPS / CPU, ~1.0 GB):* `Qwen2.5-1.5B-Instruct (Q4_K_M)`
     - *Ultra-Fast (CPU, ~0.8 GB):* `Llama-3.2-1B-Instruct (Q4_K_M)`
     - *Balanced (Desktop, ~2.0 GB):* `Qwen2.5-3B-Instruct (Q4_K_M)`
   - Presets include pinned SHA-256 checksums verified via `std.crypto.sha256` after download.
3. **Installed Models List:**
   - Scans `app.paths.data/models/*.gguf` (plus any custom local path) showing filename, size on disk, active status, **Activate** (hot-reloads the AI worker safely with the new model), and **Delete** buttons.
4. **Engine & Performance Controls:**
   - Switch between **Embedded (`llama.cpp`)** and **External HTTP (`llama-server` / Ollama URL + model name)**.
   - Sliders/inputs for **CPU Threads** (auto-detected via `std.os.cpu_count`), **GPU Layers** (`0` for CPU-only VPS, `-1` / max for Desktop GPU), and **Context Size** (default `2048`).
   - **"Test Screening" button:** Runs the active model on a built-in sample email right inside Settings and displays the resulting `spam %`, `importance %`, `reason`, and inference latency (ms).

### Prompt Injection & Safety Guardrails
1. Strip HTML, collapse whitespace, truncate body to ~1,500 chars, and wrap email fields inside a per-request random nonce delimiter (`<email_7f3a9c>...</email_7f3a9c>`).
2. Enforce GBNF grammar (embedded) / JSON schema (HTTP) + strict Vex parser clamping `spam_pct` and `importance_pct` to `0..100`.
3. Pass `Authentication-Results` (SPF/DKIM/DMARC) and `List-Unsubscribe` header signals as structured metadata.
4. On timeout or inference error, mark `ScoreState.Failed` (shown in `Screener` with a retry button) rather than dropping or misclassifying as `Junk`.

---

## 5. Built-In Webmail Login Architecture (`--web` Mode)

`ui.serve_ssr` alone serves a single unauthenticated view without HTTP session cookies. To make `--web` genuinely safe to host on a VPS:
- Add `"web"` to `vex_packages` in `vmm.toml`.
- Implement `src/web/server.vx` using `pkgs/web` + `web.auth`:
  - **`GET /login` & `POST /login`:** Renders a clean login page, verifies password against an Argon2id hash (`std.crypto.argon2`) stored in `settings.toml` (with per-IP brute-force rate limiting), and issues a signed `HttpOnly; SameSite=Lax` session cookie.
  - **`GET /setup` & `POST /setup`:** Active *only* when no web password hash is configured yet, letting the owner set their initial webmail password from the browser (or via `vexmail auth set-password` on the CLI).
  - **`POST /logout`:** Clears the session cookie and invalidates the server-side session token.
  - **`GET /` (auth required):** Redirects to `/login` if unauthenticated; otherwise renders `VexMailView` via `ui.render_static_html(..., interactive_ssr: true)`.
  - **`POST /_ui/event` (auth required):** Verifies session cookie + CSRF header, acquires the UI state lock, runs `ui.handle_ssr_event(&mut view, ...)`, and returns the updated HTML fragment.
- Still recommended to run behind **Caddy** or **Nginx** on the VPS for automatic HTTPS/TLS termination (`Secure` cookie flag).

---

## 6. Application Architecture & Module Layout

Every arrow points downward (no circular imports). All non-UI modules are headless and unit-testable with `vmm test`.

```text
VexMail/
├── vmm.toml                   # vex_packages = ["app", "mail", "web"], [cpp] + [[runtime_libs]]
├── vendor/
│   └── llama.cpp/             # Git submodule (pinned release tag)
├── native/
│   ├── CMakeLists.txt         # Builds vendor/llama.cpp + ai_bridge
│   └── ai_bridge/
│       ├── ai_bridge.hpp      # Thin C++ facade imported via @cpp_import
│       └── ai_bridge.cpp      # Model load, KV-cache reset, GBNF JSON-constrained inference
├── scripts/
│   └── build_native.sh        # One-command build helper for libllama + libai_bridge
└── src/
    ├── main.vx                # CLI args (--web, --port, auth, model), app.lifecycle, Desktop or Web boot
    ├── model.vx               # Pure data: Account, Email, MimePart, AiScore, BucketRule, ModelInfo, AppState
    ├── mime.vx                # mail.mime parsing, plain-text extraction, HTML stripping, Draft builder
    ├── sync/
    │   ├── imap.vx            # IMAP connect, QRESYNC/UID sync, IDLE push loop
    │   └── outbox.vx          # SMTP send + persistent retry queue
    ├── store/
    │   ├── db.vx              # web.table typed tables over std.kv + std.pack (emails, bodies, scores, sync_state, outbox, overrides)
    │   └── settings.vx        # app.paths, app.settings (TOML), encrypted credentials (std.crypto.aead), auth hash
    ├── triage/
    │   ├── rules.vx           # Score-range bucket matcher + sender allowlist/blocklist
    │   └── worker.vx          # Background AI screening queue + hot model reload (std.thread + Channel)
    ├── ai/
    │   ├── scorer.vx          # MailScorer interface, prompt builder, JSON parser, MockScorer
    │   ├── models.vx          # GGUF preset catalog, background URL downloader w/ progress, local model scanner
    │   ├── http_scorer.vx     # External HTTP (llama-server / Ollama) backend via std.http.client
    │   └── llama_scorer.vx    # Embedded llama.cpp backend via @cpp_import("ai_bridge.hpp")
    ├── webmail/
    │   └── server.vx          # Authenticated Web SSR server: /setup, /login, /logout, session-gated GET / & POST /_ui/event
    └── views/
        ├── shell.vx           # Root VexMailView (shared by Desktop GPU & Web SSR)
        ├── sidebar.vx         # Smart AI buckets (Focus/Feed/Screener/Junk) + IMAP folders + AI status pill
        ├── list.vx            # Message list with spam/importance badges, search, quick actions
        ├── reader.vx          # Message view + AI explanation bar ("8% spam · 88% important — reason") + overrides
        ├── compose.vx         # Composer + app.recovery autosave
        └── settings_ui.vx     # Tabs: Account (IMAP/SMTP), Smart Buckets, Local AI & Model Manager, Web Auth
```

### Concurrency Model (Desktop & Web SSR)
- **UI / Web Server:** Never blocks on IMAP, SMTP, GGUF downloads, or LLM inference.
- **Sync worker (`std.thread`):** Maintains IMAP connection (IDLE + periodic poll), writes messages into `std.kv`, enqueues new `EmailId`s onto the triage `Channel<EmailId>`.
- **AI triage worker (`std.thread`):** Pulls `EmailId`s from `Channel<EmailId>`, scores via `MailScorer`, writes `AiScore` to `std.kv`, supports hot-reloading the model when changed in Settings, and bumps `atomic<u64> state_version`.
- **Model download worker (`std.thread`):** Streams GGUF downloads to disk with atomic progress updates and cancellation.
- **Outbox worker:** Drains pending outgoing messages via `mail.smtp`.

---

## 7. Phased Implementation Roadmap

### Phase 1 — Foundation, Storage, Dual-Mode Shell & Web Login
**Goal:** Modular skeleton running on both Desktop (`ui.run`) and authenticated Web SSR (`--web`).
- [x] Add `"web"` to `vex_packages` in `vmm.toml`.
- [x] Split `src/main.vx` into `model.vx`, `store/settings.vx`, `store/db.vx`, `views/shell.vx`, and `webmail/server.vx`.
- [x] Add CLI parsing (`std.cli`): `--web`, `--port <u16>`, `--config <path>`, `auth set-password`.
- [x] Wire application lifecycle (XDG paths, file logging, `ui.store` data dir, single-instance lock in desktop mode).
- [x] Implement `web.table` schema (`emails`, `bodies`, `scores`, `overrides`, `sync_state`, `outbox`).
- [x] Implement `src/webmail/server.vx` with password login, `/setup` first-run flow, `HttpOnly` session cookies, CSRF check, rate limiting, and authenticated `GET /` + `POST /_ui/event`.
- [x] **Verify:** `vmm check`, `vmm test` (incl. `-D VEX_CHECKED_HEAP`) for `web.table` and auth/session logic; live smoke test of Desktop mode and `--web` login flow.

### Phase 2 — Real Email (MIME, IMAP Sync & SMTP Send)
**Goal:** Connect to a real IMAP/SMTP account, sync offline, read mail, and send replies.
- [x] Implement `src/mime.vx` using `mail.mime` (RFC 5322 parsing, UTF-8 plain text + HTML stripping, attachments, Draft builder).
- [x] Implement `src/sync/imap.vx` using `mail.imap` (folder sync, UID/CONDSTORE/QRESYNC incremental sync, IDLE push).
- [x] Implement `src/sync/outbox.vx` using `mail.smtp` + `app.recovery` draft autosave.
- [x] Encrypt stored IMAP/SMTP credentials with `std.crypto.aead` (with optional env-var override on VPS).
- [x] Add **Account** tab in `src/views/settings_ui.vx` (IMAP/SMTP host, port, TLS/STARTTLS, credentials, "Test Connection").
- [x] **Verify:** Unit tests for MIME/HTML stripping; integration test against a real or local test IMAP/SMTP server.

### Phase 3 — Smart Inboxes, AI Pipeline (HTTP First) & Settings UI
**Goal:** End-to-end AI screening, configurable buckets, and the full Settings UI working cleanly.
- [x] Implement `src/triage/rules.vx`: `(spam_min..spam_max, imp_min..imp_max)` matcher, defaults (**Focus / Feed / Screener / Junk**), sender allowlist/blocklist, user overrides.
- [x] Implement `src/ai/scorer.vx`: `MailScorer` interface, injection-resistant prompt builder, strict JSON parser, `MockScorer`.
- [x] Implement `src/ai/http_scorer.vx` (`std.http.client` for `llama-server` / Ollama).
- [x] Implement `src/triage/worker.vx` background queue (`std.thread` + `std.sync.Channel`) with hot-reload support.
- [x] Implement `src/ai/models.vx`: GGUF URL downloader with background progress/cancel, curated presets + SHA-256 check, local `models/` directory scanner & delete.
- [x] Build triage UI:
  - Sidebar with **Focus / Feed / Screener / Junk** + unread counts + pending screening indicator.
  - Message list with spam/importance indicators.
  - Reader banner showing AI score, 1-line reason, quick override buttons, and Re-screen.
  - Settings UI tabs: **Smart Inboxes** (edit names & ranges + allowlist/blocklist) and **Local AI & Models** (paste `.gguf` URL, presets, download progress bar, active model switcher, threads/GPU layers, "Test Screening").
- [x] **Verify:** Unit tests for bucket rules, JSON parsing, prompt injection edge cases, and downloader; live triage test via HTTP backend.

### Phase 4 — Embedded `llama.cpp` Engine (`vendor/llama.cpp` + `@cpp_import`)
**Goal:** True zero-daemon local AI built directly into VexMail.
- [x] Add `vendor/llama.cpp` pinned to release tag `b13190`.
- [x] Create `native/CMakeLists.txt`, `scripts/build_native.sh`, and `native/ai_bridge/{ai_bridge.hpp,ai_bridge.cpp}` with GBNF grammar-constrained JSON output and KV-cache reset.
- [x] Wire `[cpp]` and `[[runtime_libs]]` in `vmm.toml`.
- [x] Implement `src/ai/llama_scorer.vx` via `@cpp_import("ai_bridge.hpp")` implementing `MailScorer`, connected to the UI Model Manager's active `.gguf` selection.
- [x] **Verify:** Benchmarked tiny GGUF candidates on CPU against ham/spam/newsletter/outreach/phishing+injection fixtures; verified `Qwen3.5-0.8B-Q4_K_M.gguf` (508 MB, ~1.48s/email, 5/5 categories) with SHA-256 verification.

### Phase 5 — Polish, Hardening & VPS Deployment
**Goal:** Daily-driver reliability for both Desktop and VPS webmail.
- [ ] Instant local search across `std.kv` (subject, sender, body, bucket filter).
- [ ] Keyboard shortcuts (`j`/`k` navigate, `r` reply, `e` archive, `c` compose, `1`–`4` move to bucket).
- [ ] Attachment download & viewing.
- [ ] Re-screen action (re-run AI on a message or folder after switching models or editing prompts).
- [ ] VPS deployment docs: `systemd` service unit + `Caddyfile` reverse proxy config for TLS.
- [ ] Full `vmm test -D VEX_CHECKED_HEAP` memory check + `vmm build --release` verification.
