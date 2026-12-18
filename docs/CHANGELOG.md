# Changelog

## 1.1.0 — 2026-12-18
- The snowplough now clears windows too. When a wide window is piled high with snow, the plough drops onto one end of its top edge. It shoves the snow off the far end, turns round for the rest, then drives off the edge and lands on whatever is below. Snow it can't hold tumbles off the front, and snowballs in its way fall too. The snow is conserved: it lands as clumps on whatever is below. The Plough button picks a snowy window first.
- "Build a Snowman" picks a random spot each time, on a window with room above it or on the ground, away from a lit fire.
- Santa visits more often: the first visit comes 2½–5½ minutes after launch, then every 10–20 minutes (Sometimes), 4–8 (Often) or 25–45 (Rarely).


## 1.0.0 — 2026-12-18 (Milestone 4: finalization)
- App icon (drawn in code, `Tools/MakeIcon.swift`).
- First launch opens the menu panel once; quitting fades the snow out instead of cutting it.
- Turning an effect off now clears it: snowballs/snowmen puff away, frost thaws, unopened presents disappear. "Call Santa" is unavailable while Santa is off.
- Unbuilt skies and the empty Weather settings page are hidden (only Snow exists).
- Fix: on displays with a notch, full-screen apps were treated as ordinary windows (snow piled along the top strip and the ground snow was hidden) when "Show over full-screen apps" was on.
- Fix: "Build a Snowman" could pick a window edge just under the menu bar, where the balls fell onto a higher edge and the snowman fell apart. It now needs headroom and a clear column above the spot.
- Fix: string-light glows shone through snowballs and presents standing in front of them.
- Fix: fire crackle pops played even with Fire sound off; they are also quieter now, under the fire loop.
- Sound: the same one-shot can't retrigger within 90 ms.
- Settings: multi-line explanations are left-aligned; the Audio footer no longer claims every sound is synthesised.
- README with genuine captures; capture stage tool (`Tools/Stage.swift`); docs brought up to date.


## 0.2.0 — 2026-12-18 (Milestone 3)
- Snowballs, stacking and snowmen; snowplough; fireplace; frost; window lights; Santa and presents.
- Original Core Graphics artwork atlas; sprite, flame and frost shaders; warm firelight on snow.
- Sound: 21 recorded effects generated with ElevenLabs (seamless loops for fire, plough, sleigh bells and scraping; several takes of frequent sounds with pitch variation), mastered for consistent loudness. The engine only runs while audible.
- Menu panel "Moments" and complete Special Effects and Audio settings.
- Fixes: snow lost when deposits hit a full cell (now spreads outward); melting at 0% now means none; plough braking overshoot; presents no longer land under the menu bar; demo runs no longer touch real preferences.

## 0.1.0 — 2026-12-18 (Milestones 1–2, in progress)
- New native menu-bar app, Hearthlight: overlay architecture, menu panel, settings window, preferences.
- Metal snow renderer with depth layers, procedural flakes, gusting wind.
- Snow settles on windows, the bottom of the screen and (with Accessibility) the Dock, and reacts to window movement.
- Quality governor for power, heat, Reduce Motion and measured cost.
- 14 simulation unit tests; scripted window harness for live physics testing.
