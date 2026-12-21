# Changelog

## 3.4.0 (not released yet)

- The Train is gone. It never looked the way it should, so it is out of the journey for now. The route now goes from the Deep straight to the Rainy Window, through the dark.
- A new place: the Koi Pond. A rainy garden pond seen from above, with lily pads and pink water lilies, koi drifting and schooling, rings spreading wherever the rain lands, and Clawper lying on a sandy shelf under the water, watching the fish swim over. It is adapted from “Koi Pond in the Rain”, a Claude artifact by @tammy. The journey reaches it from Deep Space, mostly by day, and leaves by tilting up past the trees into the Meadow's sky.
- A real sky in the Meadow. By day the sky is now worked out the way sunlight scatters through the air: deep blue overhead, paler and hazier toward the horizon, golden around a low sun, with a soft sun disc. Dusk and night keep their painted colours.
- Real clouds over the Meadow: volumetric cumulus with sunlit tops and grey undersides. They glow pink and gold at sunrise and sunset, catch the moon at night, and drift with the wind. Far clouds fade into the haze, so the horizon stays open.
- Grown trees. A few real 3D trees now stand in the Meadow's grass, grown branch by branch with thousands of leaves. They sway in the wind and glow when the sun shines through them.
- Smoother motion everywhere: every frame now stays on screen for exactly the same time. Before, about a third of frames were shown a screen refresh early or late, which made steady motion stutter. Time also now moves in whole frames.
- Clawper no longer slows down while you watch it. Before, after two minutes without a key press or mouse move it dropped to 30 fps (then 20), which is exactly what happens when you sit back and look at it. Plugged in, it now keeps your chosen frame rate until nobody has been at the Mac for half an hour. When the desktop is mostly covered it still eases off (30 fps, or 20 for a sliver, instead of 15), and it picks up the full rate within a second when you uncover it.
- 120 fps on ProMotion screens (a MacBook Pro's built-in display): choose it under Frame Rate. Other screens stay at their own top refresh, usually 60. Deep Space, the Deep, the Koi Pond and most places hold 120 at full resolution on an M5 MacBook Pro; where a place can't (the Meadow), that screen holds a steady 60 there for the rest of the session instead of stuttering.
- Truly even motion. The animation clock now moves exactly one frame for every frame shown. Before, it followed the moment each frame started drawing, and those moments bunch up when the graphics card is busy: the picture would stand still for one frame and jump two on the next (about one frame in ten in the Meadow), even though frames reached the screen on time.
- Steady frame rate in heavy scenes. At Best quality on a 4K screen, some Meadow visits need 17–21 ms per frame, more than the 16.7 ms a 60 fps frame allows. Each screen now watches how long its frames take and, when a scene gets heavy, draws it a little smaller (never below half size) and sharpens the result, the way consoles hold their frame rate. It goes back to full size once there's room for ten seconds. Measured afterwards, 99.6–100% of frames move exactly one step per refresh, in every place, on a 4K monitor at 60 fps and on a MacBook Pro's screen at 120.
- Calmer grass and leaves in the Meadow. Grass blades, leaves and seed heads are often thinner than a pixel, so as they sway they used to sparkle and crawl from pixel to pixel. Each frame is now drawn shifted by a different fraction of a pixel and blended with the frames before it (temporal anti-aliasing, as games do), and fine detail settles into a steady picture: the flicker in the grass is about a third of what it was. Close grass that is really moving gets a bigger share of each new frame, so it doesn't smear much, but the picture is a little softer than before, mostly in swaying grass up close. It costs the graphics chip about 1 ms a frame (1.7 ms at full 4K); the processor's share barely moves (about 1% of one core, within run-to-run noise). Not on the lock screen.
- Smoother clouds in the Meadow. Each frame only three-quarters of the cloud pixels are carried over from the last one; those now drift with the wind instead of moving in small steps every fourth frame, and the clouds keep their detail when the resolution changes.
- Two background checks (how much of the desktop is covered, and keeping Clawper behind your windows but in front of other wallpaper apps) list every window on screen, which takes a few milliseconds. They no longer run on the thread that draws, so they can't delay a frame.
- With two screens, only one now keeps the animation's clock. Before, each screen moved it on its own rhythm, so a screen could show a moment twice and then jump.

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
