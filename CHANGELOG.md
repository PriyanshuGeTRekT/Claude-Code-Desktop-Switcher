# Changelog

All notable changes to Claude Profile Switcher are listed here, newest first.
Each version links to its GitHub release, which has the downloads and checksums.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.0.0] - 2026-09-30

One-click accounts on Windows.

### Added
- **Add account** in one click: a fresh Claude window opens at the sign-in screen and joins the list. Also from the tray, <kbd>Ctrl</kbd>+<kbd>N</kbd>, `-AddAccount` and a **Claude - Add account** Start menu entry.
- Launching an account that is already open brings its window forward instead of starting a second copy.
- A tray icon to jump between accounts, add one, or start with Windows. Closing the window keeps the switcher in the tray.
- Transfer Claude Code chats from one account to another.
- Rename accounts (the label only), a right-click menu and keyboard shortcuts.
- A coloured badge icon per account on desktop and Start menu shortcuts.
- Installs to a fixed place, and shortcuts open without a console window flashing.

### Fixed
- Claude Code sessions no longer make the original account look open.
- Accounts under a Windows user folder with a space in its name show as running, and can't be deleted while open.
- Shortcut icons no longer go blank after Claude updates itself.
- A mistyped `-Launch` name is an error instead of creating an empty account; invalid names and a wrong `-ClaudePath` are caught.
- "Last used" is accurate.

[2.0.0]: https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/tag/v2.0.0
