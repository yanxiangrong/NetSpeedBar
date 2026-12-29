# Security Policy

## Supported Versions

Security fixes are applied to the latest release on the `main` branch.

| Version | Supported |
| --- | --- |
| Latest release | Yes |
| Older releases | No |

## Reporting a Vulnerability

If you discover a security vulnerability in NetSpeedBar, please **do not** open a public issue with exploit details.

Instead, please report it privately using **GitHub Security Advisories** ("Security" tab → "Report a vulnerability").

Please include:
- A clear description of the vulnerability and its potential impact.
- Steps to reproduce or a minimal proof of concept.
- Your macOS version, CPU architecture (`arm64` / `x86_64`), and NetSpeedBar version.

## Security & Privacy Notes

- **Network Access:** NetSpeedBar does not collect telemetry or send usage data to external servers. Outbound network connections only occur for:
  1. Checking GitHub Releases for updates (`api.github.com/repos/yanxiangrong/NetSpeedBar/releases/latest`).
  2. Connecting to a user-configured Proxy (mihomo/Clash) controller endpoint (defaults to local Unix socket or `http://127.0.0.1:9090`).
- **Lyrics WebSocket Server:** Optional and **disabled by default**. When enabled, it binds strictly to the loopback address (`127.0.0.1`) with no TLS and no authentication, intended for local desktop companions only.
- **Proxy API Secret:** If you connect to a TCP HTTP proxy controller with a secret, note that the secret is currently stored in `UserDefaults` (standard macOS app preferences plist) rather than Keychain. Avoid using highly sensitive credentials or prefer the local Unix socket mode where supported.
- **System Permissions:**
  - *Location Services* (optional): required by macOS 13+ only to read the Wi-Fi SSID and scan nearby networks from the Wi-Fi dropdown menu.
  - *Audio Capture* (optional): required by macOS 14.2+ only when the Audio Visualizer component is enabled (uses Core Audio Process Tap; no audio is recorded or transmitted).
