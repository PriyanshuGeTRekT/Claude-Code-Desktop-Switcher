# Changelog

All notable changes to Claude Profile Switcher are listed here, newest first.
Each version links to its GitHub release, which has the downloads and checksums.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.4.3] - 2026-12-29

### Added
- The transfer windows say what changes when a chat moves to an account in another organization: Claude can't use its earlier thinking there (#154). The README explains the notice Claude Code shows.

### Changed
- Windows: the switcher is sharp at display scaling above 100%, and its text is smoother (#155). Thanks to JMPC14.
- macOS: `--claude-path` accepts only an application, and `--open-at-login` only `on` or `off`.
- Linux: `--color` accepts only 0 to 7, and account names with line breaks are refused.

### Fixed
- All platforms: deleting an account also lets go of other links that were set to open in it, so a new account with the same name does not inherit them.
- Windows: deleting an account on the Store build also deletes its files in the package's LocalCache, sign-in included.
- Windows: when routing a sign-in fails, the account it was waiting for is forgotten, so the next sign-in is not sent to it by mistake.
- Windows: launch flags ending in a backslash are quoted correctly.
- Windows: **Uninstall...** stays open and lists what did not work instead of exiting, and `-Uninstall -RemoveProfiles` no longer leaves the watchdog task behind.
- Windows: a wrong `-ClaudePath` no longer replaces the saved one, `-Shortcut -To` accepts a relative folder, and a new account's colour avoids ones picked by hand.
- macOS: an account whose folder name starts with another account's name is no longer shown as that one.
- macOS: launch flags with quote marks survive a save in **Edit...**, turning **Keep running** on retries while macOS is still releasing the old agent, and a negative colour in `settings.json` no longer crashes the app.
- Linux: a missing `python3-gi-cairo` is explained instead of crashing the window.

### Security
- Windows: the `.cmd` launcher starts PowerShell by its full path, so a `powershell.exe` in the same folder is never run.
- Windows: `-Doctor` also hides the profile folder's name when it differs from the user name.
- Linux: new account folders are readable by their owner only, and `--doctor` hides the user name only where it stands alone, so other words stay readable.

[2.4.3]: https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/tag/v2.4.3

## [2.4.2] - 2026-11-28

### Fixed
- Windows: newer Claude builds move the original account's data to `%LOCALAPPDATA%\Claude-Data\<name>` (#31). The switcher follows the marker Claude leaves behind, which fixes chat transfer to and from the original account, its *Last used* time and sign-in routing's signed-in check. Thanks to dkgs2000.

[2.4.2]: https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/tag/v2.4.2

## [2.4.1] - 2026-11-23

### Fixed
- Windows: "Could not launch: Access is denied" for extra accounts (#28) when Windows refuses to run the Store build's `Claude.exe` directly. The switcher now starts Claude as a Store app in that case.

[2.4.1]: https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/tag/v2.4.1

## [2.4.0] - 2026-11-07

### Added
- **Linux**: a GTK switcher with per-account app menu entries and taskbar icons, sign-in routing, chat transfer, self-update, `--doctor` and `--uninstall`.
- **macOS** reaches parity with Windows: Edit, sign-in routing, chat transfer, keep running, Open at Login, verified self-update, `--doctor` and `--uninstall`.

### Changed
- `settings.json` is readable by its owner only on macOS and Linux, since per-account variables can hold tokens.
- README, SECURITY and CONTRIBUTING cover all three platforms.

[2.4.0]: https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/tag/v2.4.0

## [2.3.0] - 2026-11-07

### Added
- **macOS**: a native menu bar switcher.
- **Close and Restart** an account from the window, the tray, `-Close` and `-Restart`; <kbd>Ctrl</kbd>+<kbd>1</kbd>..<kbd>9</kbd> open accounts in list order.
- **Edit...** (F2): name, badge colour, environment variables, launch flags and keep running in one dialog. Replaces Rename.
- **Keep running** (#9): accounts closed by Claude's auto-update, a logoff or a restart reopen within two minutes.
- `-ShortcutStyle hidden|plain` (#10) for antivirus products that delete the default launcher.
- `-Doctor` / **Copy diagnostics**, `-Uninstall` / **Uninstall...**, and `-Version`.

### Fixed
- Close no longer reports success when Windows refuses to end Claude, and Restart no longer hands the launch back to the old copy.
- The Edit dialog keeps list-form launch flags and no longer half-saves when a new name is refused.
- Self-update compares the release with the version of the copy it would replace.

[2.3.0]: https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/tag/v2.3.0

## [2.2.0] - 2026-11-02

### Added
- **Environment variables per account** (#11) with `ProfileEnv` in `settings.json`.
- **Launch flags per account** (#8) with `ProfileArgs`, used whenever the switcher starts `Claude.exe` itself. On the Store build the original account starts through the shell, which takes no flags, and an account that is already open keeps the flags it started with.
- `-OpenLink <url> -Account <name>` opens one `claude://` link in a chosen account; `-OpenLinksIn <name>` remembers an account for every non-sign-in link once sign-in routing is on (#8).

### Fixed
- Under PowerShell 7, a variable set for one account's launch was left behind, empty, in the switcher's process.

[2.2.0]: https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/tag/v2.2.0

## [2.1.0] - 2026-10-18

### Added
- **Sign-in routing** (#4): a browser sign-in reaches the account you were adding, not your original account. Off until you agree to it.
- **A taskbar button per account** (#5), with its coloured badge.
- **Cowork's local workspace starts in every account** (#6); each runs its own local VM.

### Changed
- Extra accounts move once, automatically, from `%LOCALAPPDATA%\ClaudeProfiles\<name>` to `%LOCALAPPDATA%\ClaudeProfile-<name>`, leaving a junction at the old place.
- Launching an account adds its Start menu shortcut if it doesn't have one.

[2.1.0]: https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/tag/v2.1.0

## [2.0.1] - 2026-10-07

### Fixed
- Transfer chats said an account "has not used Claude Code yet" on some Store (MSIX) installs, where Windows keeps a second account's files inside Claude's package folder. Chat transfer now looks there too, in both directions.

### Added
- The first automated tests, covering chat transfer, run in CI on Windows PowerShell 5.1 and PowerShell 7.

[2.0.1]: https://github.com/PriyanshuGeTRekT/Claude-Code-Desktop-Switcher/releases/tag/v2.0.1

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
