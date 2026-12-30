# Clawper

A live Metal wallpaper for macOS: Claude's mascot travels between different places, drawn in real
time on the GPU. Created By Amjad.

- `journey/`: the engine and every place (Swift + Metal shaders in `journey/shaders/`)
- `lockext/`: the lock-screen wallpaper extension
- `journey-saver/`: the screen saver
- `vendor/Sparkle.framework`: in-app updates from QStore

## Build

```bash
APP_VERSION=3.6.0 ./build-journey.sh          # dist/Clawper.app (universal, signed)
./build-saver.sh "$PWD/dist/Clawper.saver"
```

The build also copies `STORE.md` and `CHANGELOG.md` next to the app for QStore. Check it with
`./bin/qstore check dist/Clawper.app` from the QStore checkout, then publish from the QStore app.
Raise `APP_VERSION` for each release; the build number is a timestamp, so it always goes up.

Test frames: `ClaudeJourney --snapshot <place 0-10> -1 <seconds> out.png [w h quality]`.
The icon comes from the studio scene; see `tools/make-icon.swift`.

Most of what you see is worked out by code when a place opens. Only the Forgotten Field brings pictures
along (`journey/Art/`): our own, made by the scripts in `tools/art/` (the jungle's plants with Blender).
The app carries them once, inside the lock screen's extension, and reads them there: the store takes no download over 25 MiB.
