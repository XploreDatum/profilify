# Profilify

Separate shells, one Mac. Profilify is a native macOS app that manages zsh profiles: each profile keeps its own logins, settings, history and global npm packages, so a work and a personal Claude Code or Codex account can run side by side. No virtual machines, no extra macOS users.

**Download:** [Profilify.dmg](https://github.com/XploreDatum/profilify/releases/latest/download/Profilify.dmg) (macOS 14 or later, Apple silicon, signed and notarized)
**Website:** https://xploredatum.github.io/profilify/

## How it works

A profile is a short function in your `~/.zshrc`:

```zsh
mantle() { ( export ZDOTDIR="$HOME/.config/mantle"; exec -a "zsh[mantle]" /bin/zsh -i "$@" ) }
```

Type `mantle` and you get a new zsh whose startup files live in `~/.config/mantle`. Those files point `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `NPM_CONFIG_PREFIX`, `XDG_CONFIG_HOME` and `HISTFILE` at the profile's own folders.

Profilify keeps these functions in one marked block in `~/.zshrc` and backs the file up to `~/.config/profilify/backups/` before every change.

## Features

- Grid of profiles with icons, Claude and Codex sign-in status, size on disk and running state
- Create (inherit your shell, or start clean), rename, change icon, delete (folders go to the Trash)
- Rename and delete are blocked while a profile's shell is running
- Adopts profile functions you wrote by hand
- Opens profiles in Warp, iTerm2, WezTerm or Terminal, with a one-off "Open in" choice
- Menu bar popover: type to filter, arrow keys and Return, or ⌘1 to ⌘9
- `profilify://open/<name>` links for Raycast, Alfred, Shortcuts or a browser (`?terminal=warp|iterm|wezterm|terminal` to override). In a terminal: `open profilify://open/<name>`
- Light, Dark or System appearance
- Signed automatic updates (Sparkle), with Check for Updates… in the app menu and menu bar

## Build from source

Requires Xcode 16 or later (Swift 6).

```sh
git clone https://github.com/XploreDatum/profilify.git
cd profilify
swift test
scripts/build.sh          # ad-hoc signed app at build/Profilify.app
```

`scripts/release.sh` signs with a Developer ID, notarizes and builds the DMG (needs your own signing identity and notary credentials).

## License

Copyright © 2026 XPLOREDATUM TECHNOLOGIES LLP.

Profilify is free software: you can redistribute it and/or modify it under the terms of the GNU Affero General Public License, version 3, as published by the Free Software Foundation. See [LICENSE](LICENSE).
