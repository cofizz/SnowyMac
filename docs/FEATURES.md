# Feature checklist

☑ implemented and verified · ◐ implemented, only partly verified · ☐ not built

## Milestone 1 — Foundation
- ☑ Native app bundle (`scripts/build.sh`), universal arm64 + x86_64, menu-bar only (LSUIElement)
- ☑ Menu bar item: left click opens the panel, right click toggles effects
- ☑ Menu panel: on/off, intensity, wind + direction, brush off snow, pause, window snow, Low Power
- ☑ Settings window with eight sections (General, Appearance, Snow & Physics, Special Effects, Audio, Performance, Displays, Privacy)
- ☑ Preferences persist in UserDefaults
- ☑ Transparent, click-through overlay per display, above apps / below Dock and menu bar
- ◐ Behind-windows placement (implemented; not yet visually verified)
- ◐ Multiple displays and display reconfiguration (implemented; this Mac has one display, so not tested on real hardware)
- ◐ Sleep / wake / lock / screensaver suspension (implemented; not exercised in testing, to avoid sleeping your Mac)
- ◐ Open at login via SMAppService (implemented; not toggled during testing)
- ☑ Quality governor: Low Power, thermal state, Reduce Motion, battery pause, adaptive budget from measured frame cost

## Milestone 2 — Core rendering
- ☑ Metal renderer: instanced procedural flakes, three depth layers (far flakes → piles → near flakes)
- ☑ Flakes: depth/parallax, size, opacity, rotation, flutter, inertia, travelling wind gusts, bokeh foreground flakes, crystal detail on large flakes
- ☑ Accumulation on window tops, bottom of screen; smooth drifts (angle of repose + diffusion), rounded window corners
- ◐ Accumulation on the Dock shelf (needs Accessibility; not granted in testing)
- ☑ Occlusion: covered edges neither collect nor show snow
- ☑ Layered catching: a back window cannot starve a front window below it
- ☑ Window motion: gentle drags carry snow; jerks slide it off; shakes break it into tumbling clumps that land on surfaces below; closing a window drops its snow; space switches keep piles
- ☑ Melting; snowfall start/stop fades with no popping
- ☑ ~1 ms CPU per frame at default intensity on an M4

## Milestone 3 — Desktop interactions
- ☑ Snowballs: ⌥ + sweep rolls a ball that collects real snow (leaves a groove), grows, can be lifted, carried, dropped, thrown; splats on hard landings; melts near the fire. Verified with the real mouse and ⌥ key.
- ☑ Stacking with a balance spring; off-centre balls roll off; three balls become a snowman. Shaking the window topples it.
- ☑ Snowman: staged reveal (eyes, nose, mouth, buttons, arms, scarf, bouncing hat), blinks, breathes, turns its head toward the pointer, waves when you come close, scarf sways in the wind, chime + sparkles.
- ☑ "Build snowman" action (accessible alternative to the gesture).
- ☑ Snowplough: drives in, collects ground snow into a smooth berm with spray, suspension and squat/dive, rolling wheels, beacon, headlight, exhaust; stops for a snowman, honks, leaves its berm, turns round. Automatic visits when the ground is deep.
- ☑ Fireplace: original stone hearth with mantel garland and stockings, procedural flames (five independent tongues, wisps, glowing log bed), embers, smoke, warm light on nearby snow and objects, melts snow and evaporates flakes. Ignites and dies down smoothly.
- ☑ Frost: grows in from the edges as ice crystals and ferns, scraped by the pointer with ice shavings and a crusty rim, slowly refreezes, thaws from the middle out.
- ◐ Thaw by double-clicking the bare desktop: implemented; not tested with a real double-click (your windows covered the whole desktop, and double-clicking elsewhere could open things). Thaw via menu is tested.
- ☑ Window lights: individual glass bulbs in the snow along visible window edges, glow halos, four palettes, four patterns (twinkle with filament-style flashers, slow glow, chase, steady), brightness.
- ☐ Lights synced to music (needs system-audio capture permission — not built).
- ☑ Santa: occasional surprise flight (Rarely/Sometimes/Often) or on demand; galloping reindeer, waving Santa, reins, sparkle trail, bells; drops a present that lands on a window or the ground.
- ☑ Presents: click to open (verified with a real click); lid flies off; contents are a golden flurry, confetti, or a snowman kit.
- ☑ Recorded sound for every effect (21 files generated with ElevenLabs and mastered; loops for fire, engine, bells, scraping; several takes of frequent sounds), synthesised fallback if a file is missing. Loudness measured and loops checked for seams; not listened to during automated testing.
- ☑ Every effect independently toggleable (menu Moments + Settings → Special Effects / Audio).

## Milestone 4 — Finalization
- ☑ App icon
- ☑ First launch shows the menu panel; quit fades out (verified: process exits 0.54 s after a quit request)
- ☑ Turning an effect off clears it (verified live with `--demo toggles`: snowballs 3→0, snowmen 1→0, frost thawed, presents 1→0; actions while off do nothing)
- ☑ Full-screen apps on notched displays recognised (verified live on the capture stage: ground snow visible, no pile along the top strip)
- ☑ "Build a Snowman" picks a spot with headroom (verified 4/4 with tall windows open, and on the capture stage)
- ☑ README, captures, repository hygiene

## 1.1
- ☑ Plough clears windows: drops in, two passes, shoves snow off the ends, drives off and lands below (unit-tested: window cleared to <10 %, snow lands on the ground, two landings, finishes). Not yet watched live on screen.
- ☑ Random snowman spot (verified live: 6/6 built, at different places)
- ◐ Santa's first visit 2½–5½ min after launch, then more frequent (implemented; the live wait was interrupted when the Mac stopped drawing)

## Not built (by decision)
- ☐ Further skies and live weather · ☐ Wallpapers · ☐ Lights synced to music
