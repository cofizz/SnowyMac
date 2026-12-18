# Hearthlight — Roadmap

Status legend: ☐ not started · ◐ in progress · ☑ done and tested

| # | Milestone | Scope | Status |
|---|---|---|---|
| 1 | Foundation | App bundle build, menu bar panel, settings model + window, overlay windows per display, display/sleep/space handling, quality governor | ☑ (multi-display, sleep/wake and Open at login implemented but not tested) |
| 2 | Core rendering | Metal renderer, snow particles with depth/wind/flutter, accumulation on windows/ground/Dock, window-motion physics, shake, melting, adaptive quality | ☑ (Dock pile untested: needs Accessibility) |
| 3 | Desktop interactions | Snowballs + snowman, snowplough, frost, fireplace, Christmas lights, Santa, recorded sound | ☑ |
| 4 | Finalization (1.0) | QA pass and fixes, startup/shutdown, settings behaviour, app icon, README, portfolio captures, repository hygiene | ☑ |

The project is finished as a personal/portfolio app. Ideas that were scoped early but deliberately **not** built:

- Further skies (rain, storm, autumn leaves, petals, fireflies, meteors, mist, clouds) and live local weather (Open-Meteo, no API key). The `Scene` model still has a slot for them; the UI hides them while only Snow exists.
- Wallpapers.
- Lights synced to music (needs system-audio capture permission).

## Decisions
* **Swift Package + script-built .app** instead of an Xcode project: no generator dependency, reproducible from the command line (`scripts/build.sh`).
* **Custom Metal renderer** instead of SpriteKit (see ARCHITECTURE.md).
* **No permissions by default**: window frames via CGWindowList, pointer via `NSEvent.mouseLocation`, ⌥ via `CGEventSource.flagsState`. Accessibility is optional (Dock shelf only).
* **Sounds generated offline** (ElevenLabs) and shipped as files: the app makes no network requests and contains no keys.
* **Local signing only**: ad-hoc signature (`codesign -s -`). No developer certificates or notarization.
