# Changelog

All notable changes to HUD Clock are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.8.0] - 2026-12-30

### Added

- Mode has a third value, `RealTime`, shown as Daylight (real time): the real minutes and seconds left until dusk or dawn beside the moon or sun, computed from the sky's own settings and checked against the measured rate; `||` after the game-time countdown while the sky stands still. `Daylight` is now labelled Daylight (game time). For players: HUD Clock can now show how many real minutes and seconds are left until it gets dark or light.

### Changed

- The clock's digits and icon have a dark shadow in the Nightmare theme (Nucleus `style.shadow`); needs Nucleus 0.58.0. For players: HUD Clock is easier to read over a bright sky or snow in the Nightmare theme.

## [0.7.0] - 2026-12-27

### Changed

- Daylight mode's icon now shows what is coming: a moon by day while it counts down to dusk, a sun by night while it counts down to dawn (before: a sun by day and a moon by night). For players: the icon beside the time left now says what you are waiting for.

### Fixed

- Daylight mode on a sky whose time doesn't move (`Animate Time of Day` off or `Time Speed` 0 in a started match) no longer shows a countdown that stands still: after 10 seconds it shows the time with the clock icon and logs one warning, and the countdown returns when the sky moves again. For players: where day or night never ends, the clock shows the time.

## [0.6.2] - 2026-12-27

### Fixed

- Docs and comments name where the workspace keeps its planning files since 2026-12-22 (BMad v7 migration entry 13). No behaviour change.

## [0.6.1] - 2026-12-18

### Verified

- Re-verified on V8.3.8 (build 27470737, 2026-12-18; game update V8.3.8 story 4): the match scenario in the VM; Tower Island. `mod.json` `game` names V8.3.8 and 27470737. For players: none.

## [0.6.0] - 2026-12-17

### Added

- Daylight mode. A new setting, **Mode** (`Time` or `Daylight`, changeable any time in the Mod Manager, no restart), beside Update Every. `Time` is the clock as before with a clock icon in front. `Daylight` shows a sun by day or a moon by night and, instead of the time, how much game time is left until dusk (by day) or dawn (by night), as H:MM, for example `1:40`. It counts game time, not real time, and reads Dawn Time and Dusk Time from the sky itself. If the sky has no usable dawn and dusk the clock shows the time and logs one warning. Works on every map with a sky, including Bunker. For players: pick Daylight in HUD Clock's settings to see how long until it gets dark (or light). The icons need Nucleus 0.33.0 or newer; with an older Nucleus the clock shows no icon.
- The icons (`Icons/clock.png`, `sun.png`, `moon.png`) are drawn for this repo (`art/draw-icons.ps1`) and dedicated to the public domain (CC0), see README "Icons".

### Verified

- Re-verified on V8.3.7 (build 27332074, 2026-12-13; game update V8.3.7 story 3): the match scenario in the VM; Tower Island. `mod.json` `game` names V8.3.7 and 27332074. For players: none.

## [0.5.0] - 2026-12-11

### Changed

- Tests: the `mod.json` checks read the version and check the game fields by shape, not pinned to one release or build (2 checks had gone stale). For players: none.

### Verified

- Re-verified on V8.3.6 (build 27286658, 2026-12-10; game update V8.3.6 story 3): the match scenario in the VM; Tower Island. `mod.json` `game` names V8.3.6 and 27286658. For players: none.

## [0.4.0] - 2026-12-10

Game: Nuclear Nightmare V8.3.5 (build 27253792). UE4SS: v3.0.1-1181-g83330635.

### Verified

- Re-verified on V8.3.5 (build 27253792, 2026-12-10; game-update V8.3.5 story 3): the match scenario in the VM; Tower Island. `mod.json` `game` names V8.3.5 and 27253792. For players: none.
- Re-verified on V8.3.4 (build 27195472, 2026-12-08; game-update V8.3.4 story 3): the match scenario in the VM; Tower Island. `mod.json` `game` names V8.3.4 and 27195472. For players: none.

- Re-verified on V8.3.3 (build 27145386, 2026-12-05; game-update spec story 3): the routine scenario passes on Tower Island (host). `mod.json` `game` names V8.3.3 and 27145386. For players: none.

### Changed

- `mod.json` `game.unverified` is `allow`: the mod keeps running on game builds it hasn't been verified on yet (V8.3.6, build 27286658, came out 2026-12-10) instead of being held back. For players: the mod keeps working right after a game update, before it has been re-checked.

- Release scripts story 2: the core version this mod needs now comes from mod.json `dependsOn` through a generated `Scripts/need.lua` (written by the workspace's `tools/release/need.ps1` at build and deploy time) instead of a literal in `main.lua`.

## [0.3.2] - 2026-11-29

Game: Nuclear Nightmare V8.3 (build 26967657). UE4SS: v3.0.1-1181-g83330635. Needs Nucleus 0.9.0 or newer (`>=0.9.0`).

For players: the setting is named "Update Every N Game Minutes" (Title Case, like every mod's setting names now); nothing else changes.

### Changed

- UI design system story 18 (one capitalization rule, `docs/ui-style.md` in the workspace): the `updateEvery` setting's label is Title Case. The key, range and behaviour are unchanged.

## [0.3.1] - 2026-11-27

Game: Nuclear Nightmare V8.3 (build 26967657). UE4SS: v3.0.1-1181-g83330635. Needs Nucleus 0.9.0 or newer (`>=0.9.0`).

For players: made for game V8.3; nothing else changes.

### Changed

- Made for V8.3 (build 26967657): re-verified after the game update in a VM run on Tower Island with Nucleus 0.45.1 (game update V8.3 story 3); the unit tests' pins move with it. No other change.

## [0.3.0] - 2026-11-19

- Catalog listing: the display name "HUD Clock", a description and categories.

Game: Nuclear Nightmare V8.2.3 (build 26601774). UE4SS: v3.0.1-1181-g83330635. Needs Nucleus 0.9.0 or newer (`>=0.9.0`).

For players: the mod is shown as "HUD Clock". The base pack's installer (`Install-NNMods`) moves an earlier install over to it, keeping your `settings.json` and whether the mod is on or off.

### Changed

- Id `nuclearnightmare-community.hud-clock`, folder `Mods/HudClock`, `mods.txt` line `HudClock : 1`, log tag `[HudClock]`, `displayName` "HUD Clock", release file `hud-clock-<version>.zip`.
- The test driver is `HudClockDriver`; `run.ps1` keeps logs in `dumps/<copy>/hud-clock/`.

## [0.2.1] - 2026-11-19

Game: Nuclear Nightmare V8.2.3 (build 26601774). UE4SS: v3.0.1-1181-g83330635. Needs Nucleus 0.9.0 or newer (`>=0.9.0`).

For players: with "update every 1 minute" the clock now counts every minute. Before, it skipped minutes at the Fast and Normal day/night speeds (10:01, 10:03, 10:05, ...).

### Fixed

- The time is read every 250 ms instead of once a second. A game minute lasts 0.55 real s at Fast and 0.84 s at Normal, so the 1 s read skipped most minutes; the sky itself moves every frame (story 5). The text still changes only when the shown value does, and the read tick stays within the 0.1 ms budget.
- A step back of one or two shown values is held back, so a client's once-a-second sky correction from the host can't make the time tick backwards for a moment. A bigger step back (the host setting the time back) and the midnight wrap show at once.

### Changed

- The DEBUG/profile `TICK` cost line covers 240 ticks (still one a minute).
- New test scenario `speed` (`run.ps1 -Scenario speed`, also in the VM): the text and the sky every 50 ms at Fast and Normal; it passes when at least 90% of the changes are +1 minute and none is 3 or more or backwards.
- New two-player scenario `clock-client` (`test/pair/hud-clock-scenarios.ps1`, run by the workspace's `tools/vm/pair.ps1`): the clock on a client, whose text must never step back; judged by `check.ps1 -Scenario pair-client`.

## [0.2.0] - 2026-11-14

Game: Nuclear Nightmare V8.2.3 (build 26601774). UE4SS: v3.0.1-1181-g83330635. Needs Nucleus 0.9.0 or newer (`>=0.9.0`).

For players: the clock's "update every N minutes" setting is now kept by Nucleus in `Mods/HudClock/settings.json`, so it survives a redeploy, and a change (from the Mod Manager, later) shows at the next tick without a restart.

### Changed

- `updateEvery` comes from Nucleus's settings service (`core.settings.get`), and a watched change applies live (`SETTING updateEvery=<n>`). `Scripts/settings.lua` is gone: `deploy.ps1 -UpdateEvery N` writes `Mods/HudClock/settings.json` instead, a redeploy without it keeps an existing one, and a release ships no settings file.
- An existing `Scripts/settings.lua` is no longer read: a value chosen there must be set again in `Mods/HudClock/settings.json` (for example `{"updateEvery":5}`; in Notepad, save with "All files" so the name ends in `.json`, not `.json.txt`).
- The test-only `debug`/`profile` flags moved to `Scripts/dev.lua`, written only by `deploy.ps1 -Test`, read as text and never run.
- Needs Nucleus `>=0.9.0` (`dependsOn` and `connect`).
- The mod id is the namespaced `nuclearnightmare-community.hud-clock`, and `dependsOn` names Nucleus as `nuclearnightmare-community.nucleus` (distribution story 13, `mod-ids.md`): the namespaced ids every released mod takes before the first public release. `deploy.ps1` finds core's entry by the new id, so a dev copy needs a Nucleus deployed with the new id (Nucleus 0.12.0).

## [0.1.0] - 2026-11-13

Soft release to a few testers, not released publicly. Game: Nuclear Nightmare V8.2.3 (build 26601774). UE4SS: v3.0.1-1181-g83330635. Needs Nucleus 0.2.0 or newer (`>=0.2.0`).

For players: the in-game time as `HH:MM` (24-hour, like the Journal map) in the HUD's top-right corner during a match, so you don't have to open the Journal. Only your own screen is changed; it sends nothing over the network.

### Added

- Reads the time from the game's own sky once a second and shows it in the HUD's top-right corner during a match, hidden at the menu; it stays after the HUD is rebuilt.
- Setting `updateEvery` (1-60, default 1): show the time rounded down to a multiple of N game minutes.
- Without a compatible Nucleus, one `[HudClock]` log line naming the cause, and nothing else.
- Log lines `[HudClock] CONNECT`, `READY`, `VERIFY`, `VISIBLE`, `HIDDEN` and `WARN` in `UE4SS.log`.
