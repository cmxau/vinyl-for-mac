# Vinyl

A turntable on your Mac desktop that plays along with Spotify, Apple Music or your web browser: the record spins,
the tonearm tracks the song, and the current cover stands beside it.

- Three turntables and three scenes: Cozy Desk (daylight and evening), Lyrics, and a view from above
- Your own desk, wall colour, picture, plants and lamp brightness
- Optional scene on the lock screen
- Idle when you cannot see it

Needs macOS 14 or later on Apple silicon.

## Install

With Homebrew:

```sh
brew tap cmxau/vinyl https://github.com/cmxau/vinyl-for-mac
brew trust cmxau/vinyl
brew install --cask vinyl            # or vinyl@nightly
```

Or download `Vinyl.dmg` from [Releases](https://github.com/cmxau/vinyl-for-mac/releases) and drag Vinyl to
Applications.

Vinyl is not notarized (that needs a paid Apple Developer account), so macOS blocks the first launch until you
allow it in System Settings, Privacy & Security.

## Use

Open Vinyl, allow it to control your music player when asked, and pick a scene from the record icon in the menu
bar. More in [using Vinyl](docs/usage.md).

## Privacy

No analytics, no account. Vinyl goes online only for cover art, for lyrics in the Lyrics scene
([lrclib.net](https://lrclib.net)) and for updates (GitHub). [Details](docs/usage.md#privacy-and-network-use).

## For the nerds

Every scene is path-traced by Vinyl's own Metal renderer, then re-lit live on your Mac.

- [Architecture](docs/architecture.md): how the app and the renderer fit together
- [Tech stack](docs/tech-stack.md): what it is built with, and why
- [Releasing](docs/releasing.md): branches, releases, nightlies and Homebrew

```sh
./build.sh    # needs the Command Line Tools; the first run renders for about 45 minutes on an M2
```

Wood and plaster textures: [Poly Haven](https://polyhaven.com) (CC0).

## Licence

[MIT](LICENSE)
