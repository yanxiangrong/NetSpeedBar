# NetSpeedBar Documentation

Design documents, protocol specifications, and architecture notes for NetSpeedBar.

## Component Design Documents

> Note: Design documents are currently maintained in Simplified Chinese.

| Document | Description |
| --- | --- |
| [Clock (`clock.md`)](design/clock.md) | Date/time formatting, layout modes, and flashing separator design. |
| [Wi-Fi (`wifi.md`)](design/wifi.md) | CoreWLAN monitoring, icon styles, permissions, and dropdown network scanning. |
| [Volume (`volume.md`)](design/volume.md) | CoreAudio output volume, device-aware icons, and quick output switching. |
| [Input Source (`input-source.md`)](design/input-source.md) | Carbon TIS input method monitoring and custom abbreviation mapping. |
| [Proxy Speed (`proxy-speed.md`)](design/proxy-speed.md) | mihomo (Clash) RESTful API client (Unix Socket & HTTP/TCP) and traffic monitor. |
| [Now Playing (`now-playing.md`)](design/now-playing.md) | `mediaremote-adapter` integration, artwork, progress bar, and marquee scrolling. |
| [Desktop Lyrics Protocol v2 (`lyrics-websocket.md`)](design/lyrics-websocket.md) | Loopback WebSocket specification (`ws://127.0.0.1:<port>/lyrics`), per-word timing, and state pushes. |

## Architecture & Engineering Notes

| Document | Description |
| --- | --- |
| [Performance Notes (`performance-notes.md`)](performance-notes.md) | Key CPU and energy optimizations for macOS menu bar rendering and sampling. |

## Related Root Guides

- [README (English)](../README.md) / [README (简体中文)](../README.zh-CN.md)
- [Contributing Guide](../CONTRIBUTING.md)
- [Security Policy](../SECURITY.md)
- [Third-Party Notices](../THIRD_PARTY_NOTICES.md)
- [Changelog](../CHANGELOG.md)
