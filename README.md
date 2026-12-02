# Clawper

A live Metal wallpaper for macOS: Claude's mascot travels between seven places (a meadow, deep
space, the deep sea, a night train, a rainy window, an aurora lake and above the clouds), drawn in
real time on the GPU. Created By Amjad.

- `journey/`: the engine and every place (Swift + Metal shaders in `journey/shaders/`)
- `lockext/`: the lock-screen wallpaper extension
- `journey-saver/`: the screen saver
- `vendor/Sparkle.framework`: in-app updates from QStore

## Build

```bash
APP_VERSION=3.1.0 ./build-journey.sh          # dist/Clawper.app (universal, signed)
./build-saver.sh "$PWD/dist/Clawper.saver"
```

The build also copies `STORE.md` and `CHANGELOG.md` next to the app for QStore. Check it with
`./bin/qstore check dist/Clawper.app` from the QStore checkout, then publish from the QStore app.
Raise `APP_VERSION` for each release; the build number is a timestamp, so it always goes up.

Test frames: `ClaudeJourney --snapshot <place 0-6> -1 <seconds> out.png [w h quality]`.
The icon comes from the studio scene; see `tools/make-icon.swift`.
