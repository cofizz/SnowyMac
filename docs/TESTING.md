# Testing

## How to run
```bash
swift test -c release                  # simulation unit tests
UNIVERSAL=0 ./scripts/build.sh         # fast local build
HEARTHLIGHT_STATS=1 ./build/Hearthlight.app/Contents/MacOS/Hearthlight            # prints fps / cost / particles every 0.5 s
HEARTHLIGHT_DEBUG=1 HEARTHLIGHT_STATS=1 …                                         # also prints every snow surface
swiftc -O Tools/TestWindow.swift -o build/TestWindow && build/TestWindow 60       # scripted window: rest 60 s, drift, jerk, shake, close
```
Make sure only one `TestWindow` runs at a time. Two overlapping harness windows contaminate the results (this happened once, see log below).

## Test plan & status (Milestones 1–2)

| # | Area | Method | Status |
|---|---|---|---|
| 1 | Clean launch | launch bundle, stats log | ✅ 60 fps from first second, no errors |
| 2 | Menu bar | screenshot of panel opened via status item | ✅ renders; truncated chip label fixed |
| 3 | Enable / disable | — | ⏳ wired; visual fade not yet captured |
| 4 | Snow rendering | full-res screenshots | ✅ |
| 5 | Accumulation | unit tests + live debug log + screenshots | ✅ |
| 6 | Window movement | unit tests + TestWindow harness + screenshot sequence | ✅ drift keeps snow, jerk spills ~27%, shake clears ~100% |
| 7 | Multiple displays | — | ❌ not testable here (one display) |
| 8 | Resolution change | — | ❌ not tested (would change your display settings) |
| 9 | Sleep / wake | — | ❌ not tested (would sleep your Mac) |
| 10 | Weather updates | — | n/a until Milestone 4 |
| 11 | Network failure | — | n/a until Milestone 4 |
| 12 | Settings persistence | `defaults write/read` round trip | ✅ |
| 13 | Audio | — | n/a until Milestone 5 |
| 14 | Low Power Mode | live run with preference on | ✅ 30 fps, half the flakes, CPU 8.2% → 5.05% |
| 15 | Reduce Motion | — | ⏳ not toggled live yet |
| 16 | Termination | kill / quit | ✅ clean exit |
| 17 | Long-running | 8-min soak, ps sampled each minute, `leaks` | ✅ RSS flat at ~100 MB, 0 leaks, 60 fps throughout, 0.64–0.80 ms/frame |
| 18 | Effects off | CPU over 20 s | ✅ 0% CPU |
| 19 | CPU at defaults | `ps` CPU-time delta over 30 s | 8.2% of one core with the panel closed (needs work in M6) |

## Unit tests (14, all passing)
Flake budget, accumulation, occlusion, same-edge occlusion, layered catching, gentle vs jerk motion, jittery window-server sampling, shake + volume conservation, clumps landing, space switch, closing windows, stop/melt, determinism, step performance (~0.1–0.15 ms per step at max intensity).

## Bugs found by testing and fixed
1. Frame-cost metric included vsync wait (9 ms reported vs ~1 ms real), so the governor throttled quality to 61%. Fixed.
2. Piles rendered as spiky "teeth". Fixed with a wider deposit footprint, lower angle of repose, and mass-conserving diffusion.
3. A window behind caught all the snow above a smaller front window. Fixed with the layered catch model, plus a regression test.
4. A window exactly behind another with the same top edge counted as exposed. Fixed, plus a regression test.
5. Window-server positions arrive irregularly (20–45 ms), and naive differentiation produced fake accelerations. Fixed with a least-squares velocity estimate and fast polling after any movement, plus a regression test.
6. Shaken-off clumps looked like outlined bubbles over white windows. Fixed by shading them.
7. Hearthlight's own Settings window was skipped by tracking (snow fell over it but never settled). Only the overlays are excluded now.
8. `build.sh` with `UNIVERSAL=0` failed under macOS bash 3 (`set -u` with an empty array). Fixed.

## Milestone 3 results (2026-12-18)

**Unit tests: 33, all passing**: snowballs (growth + groove + volume conservation, riding a moving window, stacking, off-centre roll-off, shake topples the snowman, carry & drop, heat melting, splat returns snow, disabled gesture), plough (crosses and clears, smooth acceleration, stops short of a snowman, honks, turns round), heat (melts only nearby, evaporates flakes), frost (scrape, refreeze, thaw; nothing to scrape before it grows), Santa (flight drops a present that lands and opens, smooth path, schedule timing).

**Live, scripted (`--demo`), recorded to `media/`**
| Effect | What was checked | Result |
|---|---|---|
| Snowman | Rolled, lifted, stacked, built; staged reveal; looks at the pointer and waves | ✅ |
| Plough | Enters, berm and spray, clears ground, passes behind the Dock, exits | ✅ |
| Fireplace | Ignition, flames, embers, smoke, warm light, stands in front of snow | ✅ |
| Frost | Grows in from the edges, scraped strokes are clear with rough rims, thaws | ✅ |
| Lights | Bulbs along the visible window edge, twinkle, glow | ✅ |
| Santa | Flight, reindeer gallop, present lands on a window (not under the menu bar), opens | ✅ |
| All together | Everything at once | ✅ 59.9 fps avg (min 48.9), 14.7 % CPU |

**Real input (genuine system events, `Tools/RealInput.swift`)**
- ⌥ + moving the real mouse rolled a snowball, which grew to r = 19.7 pt and landed ✅
- A real click on a present opened it; no focus stolen ✅
- Double-click thaw on the bare desktop: **not tested** (no bare desktop visible; double-clicking elsewhere risked opening things)

**Soak: 8 minutes cycling every effect** (12 presents, 7 plough runs, 8 snowmen, freeze/thaw cycles): RSS 79–88 MB, flat to falling; 60 fps throughout. `leaks`: 136 objects / 8.5 KB, **all** `ListenerBinding` / `ParameterListenerBinding` inside Apple's AudioToolbox (created as the audio engine starts and stops); no Hearthlight objects leaked.

**Sound**
- 21 sounds generated with ElevenLabs SFX v3 (`Tools/generate_sounds.py`), mastered (`Tools/master_sounds.sh`): leading silence trimmed, levelled to per-category loudness, limited.
- Loop seams measured: all four seamless (seam step ≤ a normal sample step).
- In-app: all 21 load from the bundle; the engine starts on demand and pauses 4 s after silence.
- **Not verified by ear.** Listen with `media/sound-preview.m4a`.

**Performance vs Milestone 2:** snow-only measured 11.0 % (8.2 % in M2, under different screen conditions: a video was playing this time). Hearthlight's own per-frame work grew about 0.17 ms (director 0.07 ms). Allocation-free pile relax and direct snow writes were added. No old build was kept for a like-for-like comparison; from now on a milestone build is kept.

**Bugs found and fixed in M3:** volume lost when deposits overflowed a cell; melting at 0 % still melted; snowball pickup scaled wrongly (balls too small); plough overshot its braking curve and touched the snowman; berm had a stair-stepped outline; hearth was covered by ground snow; flames looked cartoonish; presents could land hidden under the menu bar; demos persisted their settings into the user's preferences; frost scrape map re-uploaded every frame; audio engine created threads even when silent; the settings file was corrupted by a bad edit and recovered.

## Milestone 4 results: finalization (2026-12-18)

**Unit tests: 34, all passing** (one added: clearing presents when Santa is turned off).

| Check | Method | Result |
|---|---|---|
| Settings: turning effects off | `--demo toggles`: snowman, frost, Santa and fire on, then switched off while on screen | ✅ snowballs 3→0, snowmen 1→0, frost thawed, presents 1→0, fire dies down; Build/Freeze/Call Santa do nothing while off |
| Snowman button | `--demo snowman-button`, 4 tries with tall windows open; again on the capture stage | ❌→✅ before the fix it built under the menu bar and fell apart (2 of 7 in the soak); after the fix, 4/4 built |
| First launch | launched with no `didShowWelcome` key, screenshot | ✅ panel opens once by itself; key set afterwards |
| Quit | `quit` Apple event, timed | ✅ overlays fade out; process gone 0.54 s after the request |
| Full-screen apps (notch display) | native full-screen window + "Show over full-screen apps" | ❌→✅ before the fix: snow along the top strip, no ground snow. After: ground snow, nothing at the top |
| Light glows | frame-by-frame inspection of recordings | ❌→✅ glows showed through a snowman; after: hidden behind snowballs and presents |
| Soak | `--demo soak` 5 min, RSS and CPU every 30 s | ✅ RSS 106.7–107.0 MB (flat), 60 fps, 1.2–1.9 ms CPU per frame, 8 ploughs, 9 Santa flights, 8 presents opened, no errors |
| Release build, real settings | universal build, `HEARTHLIGHT_STATS`, `leaks` | ✅ 60 fps, ~1.0 ms CPU per frame, 79 MB, **0 leaks** |
| Sound balance | EBU R128 loudness of every file | one-shots −21.4 to −26.2 LUFS, loops −29 to −32.5 LUFS (ambience sits under events). Crackle pops lowered to 55 %; one-shots rate-limited to once per 90 ms |
| Secrets & private paths | grep over every file that would be committed, `strings` on media and the binary | ✅ none |

**Still not tested:** multiple displays, resolution change, sleep/wake, Open at login, Reduce Motion toggled live, behind-windows mode, the Dock pile (needs Accessibility), double-click thaw with a real double-click, sound quality by ear.
