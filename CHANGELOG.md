# Changelog

## 3.3.3

- Fixed the wallpaper sometimes freezing right after it started or after a display change (a bug in 3.3.2's paused-screen fix).

## 3.3.2

- Fixed the screen saver and lock screen keeping a whole processor core busy (and the fan running) the entire time they were loaded, even when nothing was moving.
- The screen saver now animates while it's on and holds still after 15 minutes. The lock screen on its own still holds still after two idle minutes.
- After an update, Clawper makes sure macOS picks up the new lock screen and screen saver. Before, macOS could quietly fall back to Apple's aerial screen saver, which uses a lot of power.
- Fixed a black screen when you opened the lid (or woke the display) while the animation was paused.

## 3.3.1

- On battery with 20% or less left (or with Low Power Mode on), the wallpaper holds the current scene as a still until you plug in.
- Uses much less power: the lock screen runs at 30 fps and holds still after two minutes with nobody at the Mac, and the desktop drops to 30 fps while you're away or the Mac runs hot.
- Smarter frame rate on every screen: it slows down when windows cover most of the desktop (30 fps, or 15 when only a sliver shows), on screens you aren't working on, on battery, and when you're away. Uncovering the desktop or coming back brings it straight back to full speed.
- Other Screens can now be turned off, so the wallpaper plays on the main screen only.

## 3.3.0

- Every day is a new journey: the route, the order of places and how long the mascot stays change daily. Everyone on the same day and time zone sees the same route, so colleagues share the trip.
- Each visit looks a little different: the time of night, the light, the camera angle, rain heaviness, aurora colours, how clear the sea is, the mix of drifting chunks in Deep Space.
- Seasons follow where you are. In Kerala and other tropical places that means monsoon rain and mist, a cool season with a paper star lantern for Christmas, and golden kanikonna flowers around Vishu, with no autumn leaves or snow. Temperate places get snow, autumn leaves and spring blossom. You can pick a different climate from the menu (Seasons).
- The train ride is now on the roof of a night train: the mascot sits on top, watching the stars, the moon (in its real phase) and the lit windows of the carriages ahead.
- The mascot has more life: it naps, hums to itself, leans back to watch the sky and looks around. It yawns late at night, stretches on Monday mornings and is extra happy when you come back from lunch.
- Rare moments: sightings are now common, uncommon, rare or legendary. One special moment a day (a meteor shower, a red aurora…) is shown in the menu with its time and place. The Sightings menu keeps track of what you have found.

## 3.2.0

- Deep Space has a new look: the mascot now floats just above a giant planet's rings, with icy chunks drifting past and the banded planet filling the sky.

## 3.1.0

- First QStore release, under its new name: Clawper (formerly Claude Journey).
- Runs on Intel Macs as well as Apple Silicon.
- Updates itself from QStore (menu → Check for Updates…).
- The deep sea is far more detailed: real-looking fish of three kinds, a manta ray, kelp forests, a sandy floor with moving light, and varied jellyfish.
- Stays in front of other wallpaper apps after a restart.
- New About window and app icon.
- The ⌃⌘J lock shortcut is only active once you turn on "Use on Lock Screen".
- "Open at Login" is on by default once installed (you can still turn it off from the menu).
