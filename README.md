<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Hearthlight icon">
</p>

<h1 align="center">Hearthlight</h1>

<p align="center">
  A cosy winter that lives on your Mac desktop. Snow falls over your windows and settles on them, and you can roll it into snowmen. A fire crackles in the corner, and now and then Santa flies past.
</p>

<p align="center">
  Native macOS · Swift · SwiftUI + AppKit · Metal · no third-party dependencies
</p>

![Hearthlight running on a desktop: snow on a window with string lights, a snowman, Santa's sleigh, a fireplace and the snowplough](docs/images/hero.png)

*Every image and animation on this page is a screen recording of the running app. The backdrop and the "Notes" window come from a small capture tool, [`Tools/Stage.swift`](Tools/Stage.swift), so the recordings show Hearthlight and nothing else.*

## What it does

Hearthlight is a menu bar app. It draws a transparent, click-through layer over the desktop, so everything you click still reaches your apps.

- **Snow that behaves like snow.** Flakes fall in three depth layers, with gusting wind and parallax. They settle on the top edges of your real windows and at the bottom of the screen, and the snow is conserved as it moves. Move a window gently and its snow rides along. Jerk it and the snow slides off. Shake it and the snow breaks into clumps that tumble onto whatever is below.
- **Snowballs and snowmen.** Hold ⌥ and sweep the pointer through settled snow to roll a ball. It picks up real snow and leaves a groove behind it. Stack three balls and they become a snowman that blinks, looks at your pointer and waves.
- **Snowplough.** When a window's top edge is piled high, the plough drops onto it, shoves the snow off the end and drives off after it. It also clears the ground when that gets deep. It bounces on its suspension and stops to honk rather than hit a snowman.
- **Fireplace.** Animated flames, embers and smoke. Its warm light falls on nearby snow, and the heat melts it.
- **Frost.** Ice grows in from the screen edges. Move the pointer to scrape it off; it slowly freezes over again.
- **Window lights.** A string of glass bulbs along each window's visible top edge, with four palettes and four patterns.
- **Santa.** He flies across every so often (first a few minutes after launch) and drops a present on a window or the ground. Click it to open it: a golden flurry, confetti or a snowman kit.
- **Sound.** 21 recorded sounds, with looping fire, engine, bells and scraping, plus several takes of the frequent one-shots so repeats don't sound the same.

Every effect can be switched on and off by itself, from the menu bar panel or from Settings.

| | |
|:---:|:---:|
| ![Rolling snowballs and stacking them into a snowman](docs/images/snowman.gif) | ![The snowplough pushing a berm of snow past the fireplace](docs/images/plough.gif) |
| **Snowman**: roll, lift, stack | **Snowplough**: berm, spray, suspension |
| ![Frost growing over the screen, scraped away with the pointer, then thawing](docs/images/frost.gif) | ![The fireplace: flames, embers and smoke](docs/images/fireplace.gif) |
| **Frost**: grows, scrape it, thaw | **Fireplace** |

![Santa's sleigh crossing the sky, dropping a present that lands on a window and is opened](docs/images/santa.gif)

| Menu bar panel | Settings |
|:---:|:---:|
| <img src="docs/images/menu-panel.png" width="300" alt="The menu bar panel"> | <img src="docs/images/settings.png" width="520" alt="The Special Effects settings"> |

## Technology

| | |
|---|---|
| Language & UI | Swift, SwiftUI for the menu bar panel and Settings, AppKit for windows, the status item and the event plumbing |
| Rendering | A custom Metal renderer: instanced quads, premultiplied alpha, shaders compiled from source at launch, triple-buffered |
| Simulation | Pure Swift + `simd` in a separate, unit-tested module (`HearthlightCore`) with no AppKit dependency |
| Artwork | Every sprite is drawn in code with Core Graphics at launch and packed into a mipmapped texture atlas. There are no image files. |
| Audio | `AVAudioEngine`, created only when needed: looping player nodes for continuous sounds, a pool of one-shot players behind varispeed units for pitch variation |
| Window awareness | `CGWindowListCopyWindowInfo`: window frames only, no titles or contents, so it needs no Screen Recording permission |
| Build | Swift Package Manager plus a shell script that assembles and ad-hoc signs the `.app` bundle. No Xcode project. |

## How it works

```
             ┌──────────────── one MTKView per display ────────────────┐
  60 Hz ──▶  EffectEngine.tick
               ├─ WindowTracker   (window frames: polled every frame while dragging, ~8 Hz otherwise)
               ├─ EffectsDirector (snowballs, plough, fire, frost, Santa, sound, pointer input)
               └─ SnowWorld.step  (particles, heightfield piles, window motion, melting)
             SceneBuilder ─▶ instance buffers ─▶ SnowRenderer (Metal) ─▶ overlay window
```

- **Snow piles are heightfields.** Each window's top edge carries a row of 2-point cells. Snow volume is conserved: it is added when flakes land, moved by angle-of-repose relaxation and diffusion, and spilled off the ends as falling clumps. Snowballs and the plough's blade take real volume out of the pile and put it back.
- **Occlusion.** A cell collects and shows snow only if no window in front covers it. A layered catch model stops a large window at the back from catching all the snow meant for a smaller one in front.
- **Window motion.** The window server reports positions at irregular intervals, so velocity comes from a least-squares fit over the last 150 ms. Piles slide with static and kinetic friction, so a gentle drag keeps the snow and a jerk spills it.
- **Clicks pass through.** The overlay ignores mouse events completely. The pointer position and the ⌥ key are read each frame, which needs no permission. The only place Hearthlight takes a click is a present: a small non-activating panel the size of the box.
- **Power.** A quality governor watches Low Power Mode, thermal state, Reduce Motion, battery and the measured frame cost, and scales the flake budget and frame rate to match. When effects are off, rendering stops completely.

More detail, including the platform research behind these choices, is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Build and run

Requirements: macOS 14 or later, and Xcode or the Command Line Tools (Swift 5.10 or later; developed with Swift 6.4).

```bash
git clone <this repository> && cd <repository folder>
./scripts/build.sh            # universal (Apple silicon + Intel) build → build/Hearthlight.app
open build/Hearthlight.app    # a snowflake appears in the menu bar
```

- **Faster local builds:** use `UNIVERSAL=0 ./scripts/build.sh` for an Apple silicon only build.
- **Signing:** the app is ad-hoc signed, so it runs on the Mac that built it. It is not notarized for distribution.
- **Quitting:** use the panel's Quit button or ⌘Q while Settings is open.

```bash
swift test                    # 36 unit tests for the simulation (snow, snowballs, plough, heat, frost, Santa)
```

### Developer tools

| Command | Purpose |
|---|---|
| `HEARTHLIGHT_STATS=1 build/Hearthlight.app/Contents/MacOS/Hearthlight` | Prints fps, CPU time per frame, particle counts and effect events twice a second |
| `… --demo <snowman\|plough\|fire\|frost\|lights\|santa\|all\|soak\|toggles>` | Scripted, repeatable runs of each effect. A scripted pointer stands in for the mouse, and settings changes go to a scratch domain, never to your own preferences. |
| `swiftc -O Tools/Stage.swift -o build/Stage && build/Stage` | Full-screen capture backdrop used for the images above (run the demo with `--stage`) |
| `swiftc -O Tools/TestWindow.swift -o build/TestWindow` | A window that moves itself through drift, jerk and shake phases, to test the window physics |
| `swift Tools/MakeIcon.swift` | Draws the app icon and writes `Resources/AppIcon.icns` |

## Sound assets

The sounds in `Resources/Sounds` were generated with [ElevenLabs](https://elevenlabs.io) text-to-sound-effects (model `eleven_text_to_sound_v3`), then mastered locally:

1. `Tools/generate_sounds.py --env /path/to/.env` holds the prompts and calls the API. It reads `ELEVENLABS_API_KEY` from a local env file that you pass in, and never prints or stores the key. Raw output goes to `Resources/Sounds/raw/`, which isn't committed.
2. `Tools/master_sounds.sh` (needs `ffmpeg`) trims leading silence, sets each category to a loudness target, peak-limits, and leaves the loop seams untouched.

The app itself makes no network requests and contains no API key. If a sound file is missing, a built-in synthesiser takes its place.

## Privacy and permissions

Hearthlight works without asking for any permission.

| Permission | Used for | Required? |
|---|---|---|
| None | Snow, window piles, every effect, pointer and ⌥ input | — |
| Accessibility | Finding the Dock, so snow can settle on top of it | Optional. Without it, snow settles at the bottom of the screen, behind the Dock. |

Window tracking reads frames only, never titles or contents, and nothing leaves the Mac.

## Performance

These numbers were measured on an M4 MacBook Air at the default settings:

| Scenario | Frame rate | CPU (one core) |
|---|---|---|
| Snow only | 60 fps | 8–11 % (about 1 ms of work per frame) |
| All effects at once | 60 fps (lowest dip 49) | 12–15 % |
| Low Power Mode | 30 fps, half the flakes | ~5 % |
| Effects switched off | rendering stopped | 0 % |

A 5-minute stress run that cycles every effect (fire, lights, plough, Santa, presents, snowmen, freezing and thawing) kept a flat ~107 MB of memory at 60 fps.

## Limitations

- **Snow:** only the Snow sky is built. The code has a place for other weather, but none is implemented, so the app doesn't offer any.
- **Dock and menu bar:** they sit above the overlay, so the plough drives behind the Dock, and frost doesn't cover the Dock or the menu bar.
- **Heat shimmer:** a shimmer above the fire would need to see the screen behind the overlay, which takes Screen Recording permission. Hearthlight doesn't ask for it, so there's no shimmer.
- **Not tested:** multiple displays, sleep and wake, and Open at login are implemented but untested. The development Mac has a single display, and the other two weren't exercised during testing. See [docs/TESTING.md](docs/TESTING.md).

## Project layout

```
Sources/HearthlightCore/   simulation: snow world, piles, wind, snowballs, plough, frost, Santa, particles
Sources/Hearthlight/       the app: menu bar, settings, overlay windows, tracking, Metal rendering, audio, artwork
Tests/                     unit tests for HearthlightCore
Resources/                 app icon and the mastered sound set
Tools/                     capture stage, test window, real-input tester, icon and sound generators
scripts/build.sh           builds the .app bundle
docs/                      architecture, features, testing log, roadmap, changelog
```

## Docs

- [Architecture](docs/ARCHITECTURE.md): how it works and why
- [Features](docs/FEATURES.md): checklist with verification status
- [Testing](docs/TESTING.md): what was tested, how, and what wasn't
- [Changelog](docs/CHANGELOG.md)

---

Hearthlight is a personal project. All artwork is original and drawn in code. The sounds were generated for this project with ElevenLabs.
