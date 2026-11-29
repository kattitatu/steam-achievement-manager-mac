# Steam Achievement Manager for Mac

A Mac version of [Steam Achievement Manager](https://github.com/gibbed/SteamAchievementManager) by Rick "Gibbed" Gibbed.
Written from scratch in Swift/SwiftUI. Not affiliated with Valve.

## What it does

- **Game picker:** lists the games you own that have achievements.
- **Manager window:** shows a game's achievements. Tick or untick them, then press Apply to send the changes to Steam.

Each game opens in its own window (a separate copy of the app), because Steam identifies a process by game.

## Requirements

- Apple Silicon Mac, macOS 14 or newer
- Xcode installed (the build needs its toolchain)
- Steam running and signed in

## Build

```
./Scripts/build_app.sh
```

This produces `build/Steam Achievement Manager.app`. It is ad-hoc signed, so macOS may ask you to right-click and choose Open the first time.

## How it works

The app loads Steam's own libraries from your installed Steam
(`~/Library/Application Support/Steam/Steam.AppBundle/...`). Nothing from Valve is copied into this repo or the app.

The list of games with achievements is downloaded from `https://gib.me/sam/games.xml` (the list the original SAM uses),
and a copy is kept in `~/Library/Application Support/SteamAchievementManagerMac/` for offline use.

## Notes

- Steam shows you as playing a game while its manager window is open.
- Some games block achievement changes, and the app reports those instead of failing quietly.
- It relies on Steam's internal interface and may break when Steam updates. Tested only on one machine.
- Use at your own risk. Changing achievements is not something Valve officially supports.

## Credits and license

Inspired by [Steam Achievement Manager](https://github.com/gibbed/SteamAchievementManager) by Rick "Gibbed" Gibbed
(zlib license). This project is an independent rewrite and doesn't contain SAM's code.
The list of games with achievements comes from the list that SAM's author publishes.

Released under the [MIT License](LICENSE). Steam is a trademark of Valve Corporation; this project isn't affiliated with or endorsed by Valve.
