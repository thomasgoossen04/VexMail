# VexMail

**A fast, privacy-first email client written in [Vex](https://github.com/thomasgoossen04/Vex) with on-device AI screening.**

VexMail is a single native binary that runs as a GPU-accelerated desktop app or as a self-hosted webmail server (`--web`). Incoming mail is cached locally, synced over IMAP/SMTP, and triaged into **Focus**, **Feed**, **Screener**, and **Junk** by a tiny embedded `llama.cpp` model running on your own CPU, integrated GPU, or dedicated GPU — nothing is ever sent to external AI APIs.

[**Releases**](https://github.com/thomasgoossen04/VexMail/releases) ·
[**Vex language**](https://github.com/thomasgoossen04/Vex)

> **Heads up:** VexMail is an active personal project built alongside Vex. Expect rough edges and breaking changes before 1.0.

## What VexMail does

- **Local-first IMAP & SMTP.** Multiple email accounts with a combined **All Accounts** view, incremental UID/CONDSTORE/QRESYNC sync, an offline-safe Outbox, and crash-safe draft recovery.
- **On-device AI triage.** Embeds `llama.cpp` directly into the binary via `@cpp_import` with GBNF grammar-constrained JSON output and prompt-injection delimiters. Pick between **CPU Only**, **Efficiency (iGPU)**, or **Performance (dGPU)** (Vulkan on Linux/Windows, Metal on macOS) — or point it at an external OpenAI-compatible server (`llama-server` / Ollama).
- **Smart Inboxes you control.** Tune the spam/importance ranges for **Focus**, **Feed**, **Screener**, and **Junk**, add VIP allowlist / blocklist fast-path rules, or override any message with one click.
- **Desktop GPU & Self-Hosted Webmail.** The same UI renders natively on the desktop and as an authenticated SSR web app (`VexMail --web --port 7425`) with PBKDF2-HMAC-SHA256 login, `HttpOnly` session cookies, CSRF protection, and login rate limiting.
- **Encrypted local credentials.** IMAP/SMTP passwords are encrypted at rest with XChaCha20-Poly1305 (`<config>/master.key`, `0600`), with optional `VEXMAIL_MAIL_PASSWORD` / `VEXMAIL_MASTER_KEY` environment overrides for VPS deployments.
- **Customizable.** First-run setup wizard, System / Light / Dark modes across 8 built-in themes, and click-to-rebind keyboard shortcuts.

## Installing

Download the file for your system from [Releases](https://github.com/thomasgoossen04/VexMail/releases/latest):

| System | File | Install |
| --- | --- | --- |
| Windows | `VexMail-<version>-windows-x86_64-setup.exe` | Run it. Installs for the current user, no administrator rights. |
| Debian / Ubuntu | `vexmail_<version>_amd64.deb` | `sudo apt install ./vexmail_*.deb` |
| Fedora / openSUSE | `vexmail-<version>-1.x86_64.rpm` | `sudo dnf install ./vexmail-*.rpm` |
| Arch | `vexmail-<version>-1-x86_64.pkg.tar.zst` | `sudo pacman -U vexmail-*.pkg.tar.zst` |
| Other Linux | `VexMail-<version>-x86_64.AppImage` | `chmod +x`, then run it. |
| macOS (Apple silicon) | `VexMail-<version>-macos-aarch64.dmg` | Drag VexMail onto Applications. |

The installers are not code-signed: Windows SmartScreen shows a warning (**More info → Run anyway**), and on macOS you have to allow the app under **System Settings → Privacy & Security**.

On Windows, use `VexMail-cli.exe` (in `%LOCALAPPDATA%\Programs\VexMail`) for the command-line modes below.

## Building from source

Install the [Vex toolchain](https://github.com/thomasgoossen04/Vex/releases) (`vmm` / `vex`), plus `cmake` and a C++20 compiler (and the Vulkan SDK on Linux/Windows if you want GPU acceleration):

```console
$ git clone https://github.com/thomasgoossen04/VexMail.git
$ cd VexMail
$ vmm run
```

`vmm` automatically runs the `[[pre_build]]` hook in `vmm.toml` to fetch `llama.cpp` and build `libai_bridge` the first time you build.

### Self-hosted webmail mode

```console
$ VexMail auth set-password
$ VexMail --web --bind 127.0.0.1 --port 7425
```

Put it behind Caddy or Nginx for TLS termination and enable **Require HTTPS** in **Settings → Web Access**.

### Running tests

```console
$ vmm check
$ vmm test
```

## Releases

Pushes to `main` build the installers (see `scripts/package_*.sh` and `packaging/`) and publish a GitHub Release tagged with the version in `vmm.toml`.
