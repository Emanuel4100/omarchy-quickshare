# Changelog

`quickshare update` shows the sections newer than the version you had. `scripts/release.sh`
turns **Unreleased** into the next version.

## Unreleased

- **Files no longer open as a Quick Share send.** quickshare-direct's *Send with Quick Share* entry claims ~50 file types, so a zip, csv, xlsx, apk and anything else with no other app opened as a send to the phone, and it crowded every Open With menu. install.sh removes the entry and adds a pacman hook that keeps it out after upgrades; `--uninstall` takes the hook away. Sending is unchanged: the bar icon, Nautilus' right-click → Scripts, `quickshare send`.
- **`quickshare update`** (also right-click → *Check for updates*): pulls the latest plugin, then runs install.sh, so the parts outside the plugin folder are updated too (fast mode's root-owned helper, the headphone service). If you've edited the plugin's files, it asks whether to keep your changes on top of the update or set them aside. `omarchy plugin update` refuses to update when there are local edits.
- **The bar says when setup is behind.** After `omarchy plugin update`, the icon turns the urgent color and the tooltip says *click to finish its setup*.
- **Friendlier install.sh:** it shows what's already set up and what it will do before changing anything, asks its questions (Wi-Fi region, fast mode) first, then asks for the sudo password once. Steps are numbered, the output of every command goes to `~/.cache/quickshare-direct/install.log`, and a failure names the step that broke. The end shows only problems.
- `install.sh --check` shows the plan without changing anything.
- `quickshare doctor` flags a setup older than the plugin and local edits that block updates. `doctor --quiet` prints only problems.
- The beacon that wakes up phones always runs on the system Python (`/usr/bin/python3`). A mise, pyenv or conda `python3` first on `PATH` can't see pacman's python-dbus and python-gobject, so sending skipped the beacon without saying so.
- Fast mode is offered on any run until you answer, not only on the first install.
- Internal: `lib/common.sh` holds the paths and checks that install.sh and `quickshare` shared as copies. Added a CHANGELOG, a release script and CI (shellcheck).

## 1.4.1 — 2026-11-14

- Keep the music playing through the headphones' codec switch: players that pause when the output disappears for half a second (Spotify does) get Play again.

## 1.4.0 — 2026-11-14

- Bluetooth headphones drop to AAC (or SBC) during Wi-Fi Direct transfers of 50 MB or more, and switch back afterwards. LDAC on the same chip slowed transfers to about 1 MB/s with stalls; without it they run at 5–6 MB/s. `quickshare audio MB|off` sets the size.
- `scripts/qs-trace` compares transfer speed with and without Bluetooth traffic.

## 1.3.0 — 2026-11-14

- **Fast mode keeps the Wi-Fi connected** without patching NetworkManager: a short-lived D-Bus policy blocks the one call that tore the Wi-Fi Direct group down. If that doesn't hold, it falls back to pausing the Wi-Fi (`QS_KEEP_WIFI=0` forces the fallback).
- "Stop receiving" asks first while a file is still coming in, and `quickshare receive off` needs `--force` mid-transfer.
- `scripts/qs-trace` records a transfer and lines its stalls up with what happened.

## 1.2.0 — 2026-11-04

- Sending wakes up phones with Quick Share's "device nearby is sharing" Bluetooth beacon. Samsung phones weren't found without it.
- `quickshare devices`, `quickshare cancel`, sending several files, and sends from Nautilus (right-click → Scripts → Send to phone).
- Receive progress, speed and link in the bar's tooltip.
- Trusted devices skip the Accept menu.

## 1.1.0 — 2026-10-27

- One-line installer (`install.sh`, safe to re-run), `quickshare doctor`, and the Quick Share icon on notifications.

## 1.0.0 — 2026-10-27

- First release: bar widget and `quickshare` CLI around quickshare-direct, with Accept/Decline as an Omarchy menu and opt-in fast Wi-Fi Direct transfers.
