# Tech stack

| Area | Choice | Why |
| --- | --- | --- |
| Language | Swift (language mode 5) | Native, small binary |
| UI | AppKit, with SwiftUI for Settings | Desktop-level window and menu bar need AppKit |
| Graphics | Metal: own path tracer offline, one compositing shader live | Photographic look at little runtime cost |
| Images | HEIC pictures, LZMA and LZFSE id maps | Keeps the app small |
| Players | AppleScript | The system Now Playing API is closed to third-party apps since macOS 15.4 |
| Lyrics | The player, then [lrclib.net](https://lrclib.net) | Free, no key |
| Updates | GitHub Releases, Ed25519 signature (CryptoKit) | No update server or framework |
| Build | `build.sh` with `swiftc` | No Xcode project, only the Command Line Tools |
| Lint | `swift format`, rules in `.swift-format` | Ships with the toolchain |
| Tests | `Vinyl --selftest` | Asserts on the pure logic, no test framework |
| CI and releases | GitHub Actions | |
| Distribution | DMG and a Homebrew cask in this repository | |

No third-party packages. Wood and plaster textures are from [Poly Haven](https://polyhaven.com) (CC0).

## Security

- Hardened runtime with one entitlement (Apple events); the app is ad-hoc signed and not notarized.
- Updates are installed only if signed with the release key, are a newer version and pass `codesign --verify`.
- Text, images and lyrics from players, pages and the web are size-limited; downloads are HTTPS only.
- Release builds accept only the scene archive whose checksum is committed in `plates.sha256`.

## Command line

```sh
V=build/Vinyl.app/Contents/MacOS/Vinyl
$V --selftest
$V --snapshot <dir> [art.jpg ...]                        # every scene to PNG
PLATE_WIDTH=900 PLATE_SAMPLES=48 ./build.sh              # quick draft render (delete build/plates to redo)
```
