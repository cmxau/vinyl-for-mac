# Using Vinyl

## Menu bar

The record icon offers Cozy Desk, Lyrics, Turntable, Settings and Quit.

- **Cozy Desk**: Dynamic (Daylight by day, After Hours in the evening, at hours you choose), Daylight or After Hours.
- **Lyrics**: the desk with the song's words standing in the holder and the current cover on top of the pile. The
  words come from the player when it has them (Apple Music library songs; a browser with its lyrics view open),
  otherwise from lrclib.net. The Spotify app shares none.
- **Turntable**: the view from above.

## Settings

- **General**: Launch at Login, the Now Playing card, pausing while the desktop is not in focus, Lock Screen (Off,
  Still picture or Live) and web browsers.
- **Scene**: scene; turntable (T1 Walnut Cream, T2 Audio-Technica AT-LP60X, T3 Technics SL-1200); shelf plants
  (money plant, jade, peace lily); desk (wood, white, black); wall colour, picture and light.
- **About**: version, updates, feature requests and bug reports.

## Permissions

- Spotify and Music: allow the prompt on first run (System Settings, Privacy & Security, Automation).
- Browsers: turn on "Allow JavaScript from Apple Events" in the browser.
- Live lock screen uses private macOS calls, so a macOS update may break it. Choosing Off restores your wallpaper.

## Privacy and network use

Vinyl connects only to:

- the cover art address the player or web page gives (HTTPS), and Apple's iTunes search when there is none, which
  is sent the artist and album;
- lrclib.net, only in the Lyrics scene, which is sent the song's title, artist, album and length;
- GitHub, when you check for updates or turn on automatic updates.

Recent covers are kept in `~/Library/Application Support/Vinyl`. With browser playback on, a script reads the song
from tabs on YouTube, YouTube Music, SoundCloud, Spotify, Apple Music, Bandcamp, Tidal and Deezer only.

## Limits

The main display only.
