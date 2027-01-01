# wlcast-apple

Native Apple client (**macOS**, **iOS**, and **iPadOS**) for [wlcast](https://wlcast.github.io/), built with **SwiftUI** + **VideoToolbox** hardware H.264 decoding on top of [`WlcastFFI.xcframework`](https://github.com/wlcast/wlcast).

## Features

- **Zero-copy H.264 Annex-B → VideoToolbox pipeline**: Parses Annex-B NALUs (`SPS`/`PPS` + AVCC conversion) and hardware-decodes via `VTDecompressionSession`, cropping each `FfiAtlasSlot` per SEI-synchronized `FfiLayoutSnapshot`.
- **Dual-Stack Transport**: Connects to `wlcast-server` over pure-Rust WebRTC (`http(s)://` / `host:port`) or zero-config **`iroh` QUIC P2P/Relay (`wlcast-iroh:<ticket>`)**.
- **Cross-platform Apple kit**: Shared `WlcastAppleKit` library targeting both `.macOS(.v13)` and `.iOS(.v16)` plus a runnable macOS SwiftUI `WlcastAppleApp`.

## Quick Start

```bash
# 1. Fetch the prebuilt WlcastFFI.xcframework from wlcast/wlcast Releases
bash scripts/fetch-sdk.sh

# 2. Run unit tests (Annex-B parser + WlcastFFI linking)
swift test

# 3. Launch the native macOS SwiftUI app
swift run WlcastAppleApp
```

To build for iOS / iPadOS in Xcode, open `Package.swift` after running `scripts/fetch-sdk.sh` and embed `WlcastAppleKit` in your iOS app target.

## License

MIT
