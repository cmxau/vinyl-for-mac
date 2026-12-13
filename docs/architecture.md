# Architecture

Vinyl has two halves that share one layout: an offline **renderer** that path-traces each scene once, and a small
**app** that re-mixes those pictures live.

## The app

```mermaid
flowchart LR
    subgraph players[Players]
        S[Spotify / Music]
        B[Browser tabs]
    end
    P[NowPlaying] -->|AppleScript| S
    P -->|AppleScript + page script| B
    P -->|HTTPS| W[(iTunes search, lrclib.net)]
    A[App: menu, timers, events] --> P
    A --> ST[Stage: Metal]
    A --> C[Card: title and progress]
    A --> L[LockScreen]
    SE[Settings: UserDefaults] --> A
    U[Updater] -->|signed DMG| G[(GitHub Releases)]
    ST --> D[Desktop-level window]
    C --> D
    L -.moves the scene.-> D
```

| File | What it does |
| --- | --- |
| `Sources/App.swift` | Menu bar app: what it listens to, when it wakes, what it shows |
| `Sources/NowPlaying.swift` | Track, cover art and lyrics from the players and the web |
| `Sources/Lyrics.swift` | Parses lyrics and draws the sheet |
| `Sources/Stage.swift` | Composites the scene, spins the record, moves the arm |
| `Sources/Plates.swift` | Packed scene format: writing and reading |
| `Sources/Settings.swift` | Settings window |
| `Sources/Card.swift` | Now Playing text |
| `Sources/LockScreen.swift` | Lock screen (private SkyLight calls) |
| `Sources/Updater.swift` | Update check, signature check, replace and relaunch |
| `Sources/main.swift` | Entry point and command line modes |

## Drawing as little as possible

```mermaid
stateDiagram-v2
    [*] --> Resting
    Resting: One picture, textures released
    Playing: Picture, plus a small live view around record and arm
    Hidden: Nothing runs
    Resting --> Playing: music starts, desktop in focus
    Playing --> Resting: pause, or another app in focus
    Resting --> Hidden: covered or display asleep
    Playing --> Hidden: covered or display asleep
    Hidden --> Resting: visible again
```

A new lyric line redraws only the sheet. Spotify and Music announce changes themselves; polling covers the rest and
stops while the scene is hidden.

## The renderer

`Sources/Render` builds the geometry (room, turntables, plants, records) and `Resources/tracer.metal` path-traces
it. Light from the lamp, the window and the room is kept in separate pictures, so the app can change the time of
day and lamp brightness without rendering again.

```mermaid
flowchart LR
    R[Sources/Render + tracer.metal] -->|lamp.jpg window.jpg room.jpg id.bin| P[build/plates]
    P -->|Vinyl --pack| K[HEIC + ids, inside Vinyl.app]
    K --> X[composite.metal]
    Art[Covers, painting, lyric sheet] --> X
    V[Time of day, desk, wall, plants] --> X
    X --> F[Frame on screen]
```

Each set in `build/plates` (three turntables, two views) holds:

- the full frame with the arm at its first position;
- `bare-` and `arm0-` … `arm16-` patches of the area the tonearm can reach;
- for the first turntable's room view, the shelf empty and with each plant.

`id.bin` records what each pixel shows (which artwork and where on it, desk, wall, moving arm), so artwork and
colours are applied live. `--pack` turns it into one 32-bit word per pixel plus a soft-shadow byte; the layout is
described in `Sources/Plates.swift`.

`Sources/Render/Layout.swift` holds the cameras and turntable positions that both halves use.
