# Claude Meadow — live wallpaper

A blue-hour meadow: wind rolling through ~110k grass blades, a moonlit lake that
reflects the mountains, drifting mist, fireflies, shooting stars, and the Claude
mascot sitting on a rock beside its lantern.

## Native app (default, ~5% CPU at 60 fps)
- `mac/Shaders.metal` — all shading (sky, grass wind, water, mascot lighting)
- `mac/Scene.swift` — procedural geometry (terrain, grass, mountains, mascot, rock, lantern)
- `mac/Renderer.swift` — Metal renderer, mascot animation, snapshot mode
- `mac/main.swift` — wallpaper host: one window per display, pauses when covered/asleep/locked
- `./build-app.sh` → `dist/Claude Meadow.app`

Menu bar ✨: Pause, Quality (Battery saver / Balanced / Best = native 4K), Frame Rate, Lake Reflections, Open at Login, Quit.

Snapshot without a window (for tweaking):
`"dist/Claude Meadow.app/Contents/MacOS/ClaudeMeadow" --snapshot 20 out.png 2880 1620 med 1`

## WebGL version (fallback / browser preview)
- `src/main.js` (Three.js) → `npm run build` → `web/`
- `./build-web-app.sh` → `dist/web/Claude Meadow (WebGL).app` (~27% CPU at 60 fps)
