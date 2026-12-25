# OpenChat

Native Mac, iPhone and iPad client for any OpenAI-compatible API — with simple local tools.

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue) ![iOS 16+](https://img.shields.io/badge/iOS-16%2B-blue) ![Xcode 16+](https://img.shields.io/badge/Xcode-16%2B-blue) ![License Apache 2.0](https://img.shields.io/badge/License-Apache%202.0-green)

## Features

- **Chat** — streaming, cancellable, concurrent per chat, with reasoning display; edit a message or try an answer again
- **Servers** — several connections, each with its own key and models; a chat stays with its server
- **Organize** — pin, rename, search all messages, export as Markdown
- **Vision** — paste, drop or pick images (resized, sent as base64 `image_url`)
- **Files** — attach text files (up to 5 MB, the first 100,000 characters are sent)
- **Tools** — `web_search`/`web_fetch` (DuckDuckGo, SafeSearch, no local network), `remember`/`recall` (persistent memory you can review in Settings), `save_file` (you pick the place)
- **Privacy** — chats in Application Support, API keys in Keychain, no telemetry

## Quick Start

```bash
open MacApp/OpenChat.xcodeproj     # Mac
open MacApp/OpenChatiOS.xcodeproj  # iPhone and iPad
# Run, then set Base URL (e.g. http://localhost:8000/v1) and Model in Settings → Test Connection
```

Both HTTP and HTTPS endpoints are supported.

## Build and test

```bash
cd MacApp
swift test
xcodebuild build -project OpenChat.xcodeproj -scheme OpenChat -configuration Debug
open ~/Library/Developer/Xcode/DerivedData/OpenChat-*/Build/Products/Debug/OpenChat.app
```

## Release (signed + notarized)

```bash
export DEVELOPER_ID_APPLICATION="Developer ID Application: Name (TEAMID)"
export APPLE_TEAM_ID="TEAMID"
export NOTARY_PROFILE="notary-profile" # from `xcrun notarytool store-credentials`
./scripts/release-macos.sh
# DMG
hdiutil create -volname "OpenChat" -srcfolder MacApp/build/release/OpenChat.xcarchive/Products/Applications/OpenChat.app -ov -format UDZO MacApp/build/release/OpenChat.dmg
```

See `scripts/archive-appstore.sh` for App Store Connect archive.

## Project

```
MacApp/Shared/           # Code of both apps: client, tools, storage, views
MacApp/OpenChat/         # Mac app
MacApp/OpenChatiOS/      # iPhone and iPad app
MacApp/OpenChatTests/    # Tests of the shared code
branding/                # logo/icon sources
scripts/                 # release helpers
```

## License

Apache 2.0 — see [LICENSE](LICENSE).
