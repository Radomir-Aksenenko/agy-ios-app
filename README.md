# AgyMobile — Fast Native iOS Client for Google Antigravity

A lightweight, native **SwiftUI (iOS 17+)** client and zero-dependency **Go bridge server** (`agy-bridge`) for interacting with your local Antigravity instance directly from your iPhone or iPad without the sluggish mobile web UI.

## What You Get

- **Native iOS Performance (120Hz SwiftUI)**: Zero WebViews, zero Electron overhead, instant list scrolling, native gestures, and haptics.
- **Full Chat Experience**:
  - Browse, search, filter (`All`, `Active`, `Pinned`, `Media`), and delete your Antigravity conversations.
  - Real-time SSE token streaming (`agy --output-format stream-json`), collapsible Reasoning/Thinking blocks, expandable Tool Call cards, Markdown + copyable code blocks, model/effort/mode picker, and mid-turn Stop/Cancel.
  - Live desktop sync: watches `transcript.jsonl` so chats active in Antigravity Desktop update on your phone automatically.
- **First-Class Media & Artifacts**:
  - Inline image thumbnails and artifact cards inside messages plus a per-conversation **Media & Files** gallery.
  - Full-screen pinch-to-zoom image viewer with gallery strip, native `AVPlayer` video/audio playback, Markdown artifact viewer, and iOS QuickLook (`QLPreviewController`) for PDFs and files.
  - One-tap **Save to Photos** and native iOS **Share / Save to Files**.
  - Upload photos, videos, or files from iPhone straight into the conversation for Antigravity to inspect.
- **Automated macOS Cloud Builder (GitHub Actions)**:
  - Builds an unsigned `AgyMobile-unsigned.ipa` on `macos-15` using XcodeGen + `xcodebuild`, ready for **AltStore**, **SideStore**, **Sideloadly**, **TrollStore**, or **ESign**.

---

## Quick Start

### 1. Install the iOS App

1. Open the **[Releases](../../releases)** page on your iPhone or computer.
2. Download `AgyMobile-unsigned.ipa`.
3. Install it via **AltStore**, **SideStore**, **Sideloadly**, **TrollStore**, or **ESign**.

### 2. Start `agy-bridge` on Your PC

Make sure Antigravity CLI (`agy`) is installed and signed in (`agy models` works).

**Option A — Same Wi-Fi / Tailscale (fastest):**

```powershell
# Windows (from bridge/ folder or downloaded binary)
.\agy-bridge.exe
```

**Option B — Access from Anywhere via Cloudflare Quick Tunnel (HTTPS):**

Install `cloudflared` once (`winget install Cloudflare.cloudflared` on Windows or `brew install cloudflared` on macOS), then run:

```powershell
.\agy-bridge.exe -tunnel
```

On first run, `agy-bridge` automatically generates a random 256-bit Bearer token stored locally in `~/.agy-bridge/config.json`.

### 3. Pair Your iPhone

1. On your PC, open **`http://127.0.0.1:8787/pair`** (localhost-only for security).
2. Open **AgyMobile** on your iPhone and tap **Scan Pairing QR Code**.
3. Point your camera at the QR code — connected.

---

## Security Notes

- Every `/api/v1/*` endpoint requires a 256-bit `Authorization: Bearer <token>` header validated in constant time.
- The `/pair` QR page is strictly restricted to loopback (`127.0.0.1` / `::1`) and refuses LAN or tunnel requests.
- Media access enforces strict UUID conversation validation, path-traversal checks, hidden-folder blocking (`.system_generated` is never exposed as downloadable media), and symlink containment.
- Auth tokens on iOS are stored in the iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).

## Building Locally

### Bridge (Go 1.22+)

```bash
cd bridge
go test ./...
go build -o agy-bridge .
```

### iOS (macOS with Xcode 16+ & XcodeGen)

```bash
cd ios
brew install xcodegen
xcodegen generate
open AgyMobile.xcodeproj
```
