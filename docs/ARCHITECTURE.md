# Hearthlight — Technical Architecture

Hearthlight is a native macOS menu-bar app that renders weather and seasonal effects
over the desktop. This document records how it works and *why*, including the
platform limits discovered during research.

## Platform research (verified on this machine: M4 MacBook Air, macOS 27.2, Xcode 27.3)

| Question | Finding | Consequence |
|---|---|---|
| Can we know where windows are? | `CGWindowListCopyWindowInfo(.optionOnScreenOnly ∣ .excludeDesktopElements)` returns frames, layers, owner PIDs in front-to-back order. Bounds need **no permission** (only titles need Screen Recording, which we never read). Measured cost ≈ 0.26 ms/call. | Poll every frame while a mouse button is held (drags), ~8 Hz otherwise. No permission prompt. |
| Window layers | Normal app windows are layer 0, Dock is 20, menu bar 24. | Overlay sits at `.floating` (3): above apps, *below* Dock and menu bar, so snow naturally falls behind them. |
| Where is the Dock? | The Dock's CG window covers the whole screen; its real shelf is only available via the Accessibility API (`AXList` of the Dock process). `NSScreen.visibleFrame` gives the Dock height only. | Dock accumulation is optional and uses AX when the user grants it. Without it snow lands at the screen bottom, behind the Dock. |
| Click-through | `NSWindow.ignoresMouseEvents = true` passes every event to windows below. | Overlay never intercepts input. Interactions (scraping frost, rolling snowballs) read `NSEvent.mouseLocation`, global mouse monitors and `NSEvent.modifierFlags`, none of which need permissions. |
| Spaces / full screen | `collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]`, `.fullScreenAuxiliary` only when the user allows effects over full-screen apps. | |
| Power | `ProcessInfo.isLowPowerModeEnabled`, `thermalState`, `NSWorkspace.accessibilityDisplayShouldReduceMotion` with change notifications. | Feed the quality governor. |
| Rendering | 1000s of particles with per-particle physics and collisions against moving surfaces. `SKEmitterNode` cannot collide with arbitrary moving geometry; thousands of `SKSpriteNode`s cost far more than instanced quads. | Custom simulation on the CPU (SIMD, cache-friendly arrays) + one Metal instanced draw per layer. Shaders compiled at launch from source (no build-time metallib step needed with SwiftPM). |

## Module layout

```
HearthlightCore  (pure Swift + simd, no AppKit — unit-tested)
  Math.swift           Box, deterministic SplitMix RNG, value noise, small helpers
  Wind.swift           gusting, travelling wind field
  SnowSurface.swift    heightfield pile attached to a surface (window top, Dock, ground)
  SnowWorld.swift      particles + surfaces + physics step; window motion, heat, melting
  Snowballs.swift      snowballs, stacking, snowmen
  Plough.swift         the snowplough vehicle model
  Frost.swift          frost growth, scrape map, refreeze, thaw
  Santa.swift          sleigh flight, schedule, presents
  FX.swift             short-lived effect particles (embers, smoke, sparkles, confetti, shavings)

Hearthlight  (the app)
  App/          entry point, AppDelegate (status item, first launch, quit fade), Preferences (UserDefaults)
  MenuBar/      SwiftUI popover panel, shared theme
  Settings/     Settings window (SwiftUI, sidebar sections)
  Overlay/      one transparent, click-through window per display; EffectEngine owns the frame loop
  Tracking/     CGWindowList window tracker, AX Dock locator
  Rendering/    Metal renderer, shaders, scene builder, Core Graphics artwork + sprite atlas
  Effects/      EffectsDirector (runs every effect), present click targets, scripted demos
  Audio/        SoundEngine (recorded sounds, synthesised fallback)
  Performance/  quality governor (power, thermal, reduce motion, measured frame cost)
```

## Data flow per frame

1. The primary overlay's `MTKView` fires (60 Hz, or the governor's rate).
2. `EffectEngine.tick` steps once per vsync (dt clamped to 1/20 s so a stall can never teleport particles).
3. If due, `WindowTracker` snapshots windows → `SnowWorld.updateWindows` (moves piles with windows, computes exposed cells, detects shakes/closes).
4. `SnowWorld.step(dt)` integrates particles, deposits snow, relaxes piles, melts.
5. Every overlay view encodes its own screen's slice: piles (triangles) then flakes (instanced quads).

All coordinates in the simulation are **global Cocoa points** (origin bottom-left of the primary display, y up), so snow can cross between stacked displays and piles follow windows across screens.

## Physics model (snow)

* **Flakes** relax toward a target velocity (terminal fall speed from size × depth, wind × depth for parallax, plus per-flake flutter) — inertia, not direct position animation.
* **Depth** 0…1: far flakes are small, slow, translucent and never collide; only near-plane flakes (depth > 0.55) land on windows.
* **Piles** are heightfields (2 pt cells) owned by a surface. Material is conserved: deposit adds volume, angle-of-repose relaxation moves volume, edges spill volume as falling clumps, landing clumps deposit their carried volume.
* **Window motion**: each pile has a slide offset driven by the window's measured acceleration with static/kinetic friction. Gentle moves carry the snow; jerks make it slide and spill off the ends; shakes (≥3 direction reversals at speed) break the pile into tumbling clumps that land on whatever is below.
* **Occlusion**: a cell is exposed only if no window in front covers it; covered cells neither collect nor render snow.

## Permissions

| Permission | Needed for | Required? |
|---|---|---|
| none | snow, window piles, all effects | — |
| Accessibility | snow on the Dock shelf | optional, explained in Settings → Privacy |

## Milestone 3 — how the effects fit in

Every effect reuses the snow systems instead of running a parallel world:

| Effect | Reuses | New code |
|---|---|---|
| Snowballs & snowmen (`Snowballs.swift`) | Pile heightfields (balls take and return real volume), surface attachment (balls ride windows, shed on jerks/shakes), `surfaceHit` / `surfaceCrossing` collision | Ball state machine (rolling / carried / falling / resting / stacked), stacking spring, snowman detection |
| Snowplough (`Plough.swift`) | Ground pile (blade collects volume into a berm), powder particles for spray, snowman positions (it stops) | Vehicle model: speed control with a √(2ad) braking curve, spring-damper suspension, wheel spin from distance |
| Fireplace | `HeatSource` in `SnowWorld` (melts piles, evaporates flakes, melts snowballs), `WindField` (embers drift), shared particle renderer | Procedural flame shader, warm light term shared by pile/flake/sprite shaders |
| Frost (`Frost.swift`) | Powder particles (ice shavings), display list | Procedural frost shader + 4-pt scrape map texture with slow refreeze |
| Window lights | Window surfaces & exposure (bulbs only on visible edges, ride the window, sit in the snow) | Bulbs/glow built per frame in `SceneBuilder` |
| Santa (`Santa.swift`) | `surfaceCrossing` (presents land on windows/ground, ride them, fall when shaken) | Flight path, schedule, present lifecycle |

**Rendering.** One extra pipeline (textured sprites from an atlas drawn with Core Graphics at launch, `Artwork.swift`) draws every illustrated part. Glows need no extra pipeline: with premultiplied blending, an output alpha of 0 is additive light. Draw order per display: far flakes → sky (sleigh) → piles → hearth → flames → logs → lights → arms → snowballs → accessories/presents/plough → near flakes → effect particles → glows → frost.

**Input without permissions.** Pointer position (`NSEvent.mouseLocation`) and the ⌥ key (`CGEventSource.flagsState`) are read each frame; a global mouse monitor sees double-clicks (thaw). None of these need Accessibility or Input Monitoring. The overlay stays click-through; the **only** place Hearthlight takes a click is a present, via a non-activating panel exactly the size of the box.

**Sound** (`SoundEngine.swift`): a bundled set of 21 recordings generated with ElevenLabs (`Tools/generate_sounds.py`, mastered by `Tools/master_sounds.sh`). The API key is read only at generation time and never shipped. The four continuous layers are looping player nodes whose volumes follow the effects; one-shots play on six player nodes through varispeed units, with a random take and ±6 % pitch each time. A procedural synthesiser remains as a fallback for any missing file. The `AVAudioEngine` is created lazily and pauses itself four seconds after the last audible sound.

**Known limitations.**
- Heat shimmer above the fire is not possible: the overlay cannot see what is behind it without Screen Recording, which Hearthlight does not request.
- Lights synced to music would need system-audio capture permission. Not built.
- The Dock sits above the overlay, so the plough passes *behind* the Dock, and frost does not cover the Dock or menu bar.
- Maximised windows have their top edge under the menu bar. Snow there is hidden, and presents deliberately skip such edges.

## Finalization (1.0) notes

- **Full-screen windows.** A full-screen app has no top edge worth snowing on, so the tracker ignores it. On displays with a camera housing (notch), a full-screen window stops below the housing (`NSScreen.safeAreaInsets.top`), so it is matched against both the full frame and the frame minus that inset. Before this fix, with "Show over full-screen apps" on, snow piled along the black strip and the ground snow was hidden.
- **Turning an effect off** clears what it left on screen: snowballs and snowmen puff into powder, frost thaws, unopened presents sparkle away. The plough's current pass and a sleigh already in the air finish normally; the switches stop future visits.
- **Light glows** are drawn after objects (they are additive light), so glows whose bulb sits behind a snowball or a present are skipped.
- **Sound** never plays the same one-shot twice within 90 ms (several balls landing together sound like one event). The fire's crackle pops sit under the loop and follow the Fire sound switch.
- **Startup and shutdown.** The first launch opens the menu panel once, since a menu bar app has no window. Quitting fades the overlays out over 0.35 s.
