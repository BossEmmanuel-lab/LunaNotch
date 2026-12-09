# Security Policy

## Supported Versions

Only the latest release on the `main` branch receives security fixes and updates.

| Version | Supported |
| ------- | --------- |
| `main` (latest) | Yes |
| Older commits | No |

## How AuraNotch Interacts with macOS

AuraNotch is an open-source, unsandboxed macOS utility that runs locally on your machine:

- **Lock-Screen Overlay:** Uses dynamic runtime lookup (`dlopen`/`dlsym`) against Apple's local `SkyLight.framework` to display a non-activating media control overlay on the lock screen. It never reads, intercepts, or logs keyboard input or passwords, and its lock-screen panel is non-activating (`canBecomeKey = false`) so keyboard focus always remains with macOS `loginwindow`.
- **Network Requests:** Only contacts public endpoints (`itunes.apple.com` for high-resolution album art fallback and `lrclib.net` for synced lyrics) using only track title/artist metadata. No analytics, telemetry, or user identifiers are sent.
- **No Root Privileges:** AuraNotch runs entirely as a standard unprivileged user process.

## Reporting a Vulnerability

If you discover a security issue in AuraNotch, please do not open a public GitHub issue with exploit details.

Instead, report it privately using **GitHub Security Advisories** ("Security" tab → "Report a vulnerability") on https://github.com/BossEmmanuel-lab/AuraNotch. Include:

1. A clear description of the issue and its potential impact.
2. Steps to reproduce, along with your macOS version and architecture.
3. Any suggested fix or mitigation, if you have one.

We aim to acknowledge reports within 72 hours and provide a fix or update as quickly as possible.
