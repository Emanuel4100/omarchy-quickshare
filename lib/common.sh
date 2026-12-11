# shellcheck shell=bash
# Shared by install.sh and quickshare: paths, versions and the checks both of them make.
# Source it after setting QS_DIR to the plugin folder (resolved, no symlinks).
#
# Only definitions here: sourcing it changes nothing and prints nothing.

: "${QS_DIR:?set QS_DIR to the plugin folder before sourcing lib/common.sh}"

QS_ID=emanuel.quickshare
QS_UNIT=quickshare-direct.service
QS_AUDIO_UNIT=quickshare-audio-guard.service
QS_AUDIO_UNIT_FILE=$HOME/.config/systemd/user/$QS_AUDIO_UNIT
QS_ENV_FILE=$HOME/.config/quickshare-direct/env
QS_CLI_LINK=$HOME/.local/bin/quickshare
QS_ICON_FILE=$HOME/.local/share/icons/hicolor/scalable/apps/omarchy-quickshare.svg
QS_NAUTILUS_SCRIPT="$HOME/.local/share/nautilus/scripts/Send to phone (Quick Share)"
QS_CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/quickshare-direct
# Survives reboots (unlike the runtime dir): what install.sh last set up, and answers it remembers.
QS_STATE_DIR=${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-quickshare
QS_SETUP_STAMP=$QS_STATE_DIR/setup-version

# Fast mode's root-owned copies: a plugin update doesn't touch them, install.sh refreshes them.
QS_FAST_HELPER=/usr/local/lib/omarchy-quickshare/quickshare-fastlink
QS_FAST_DROPIN=/etc/systemd/system/quickshare-ap@.service.d/50-omarchy-fastlink.conf
QS_FAST_HELPER_SRC=$QS_DIR/system/quickshare-fastlink
QS_FAST_DROPIN_SRC=$QS_DIR/system/quickshare-ap@.service.d/50-omarchy-fastlink.conf

# quickshare-direct's "Send with Quick Share" entry, which claims ~50 file types, and the pacman
# hook that keeps it out so files don't open as a Quick Share send.
QS_SEND_DESKTOP=/usr/share/applications/quickshare-direct-send.desktop
QS_OPENWITH_HOOK=/etc/pacman.d/hooks/20-omarchy-quickshare-no-open-with.hook
QS_OPENWITH_HOOK_SRC=$QS_DIR/system/20-omarchy-quickshare-no-open-with.hook

# The system Python, never the first python3 on PATH: a mise/pyenv/conda python3 can't see the
# python-dbus and python-gobject that pacman installs, and the beacon would be skipped silently.
QS_PYTHON=/usr/bin/python3

# The Bluetooth beacon that wakes up phones for sending (scripts/qs-beacon) can run.
have_beacon_deps() { "$QS_PYTHON" -I -c 'import dbus, gi' 2>/dev/null; }

# The name phones see: QSD_NAME from the receiver's env file, else the host name.
device_name() { sed -n 's/^QSD_NAME=//p' "$QS_ENV_FILE" 2>/dev/null | tail -1 | grep . || uname -n; }

# This copy of the plugin, from manifest.json.
plugin_version() { jq -r '.version // empty' "$QS_DIR/manifest.json" 2>/dev/null; }

# The version install.sh last finished setting up, or nothing.
setup_version() { cat "$QS_SETUP_STAMP" 2>/dev/null; }

# current: install.sh ran for this version; outdated: for an older one (the plugin was updated
# since, so the root-owned helper and the user units may be stale); none: it never finished.
setup_state() {
  local have
  have=$(setup_version)
  if [[ -z $have ]]; then echo none
  elif [[ $have == "$(plugin_version)" ]]; then echo current
  else echo outdated; fi
}

# The Wi-Fi region that applies to the Wi-Fi card, and how: "XX self" (the card sets its own, as
# Intel's do: "phy#0 (self-managed)"), "XX global", or nothing when unset (country 00).
wifi_region() {
  local reg sta phy cc
  reg=$(iw reg get 2>/dev/null) || return 0
  sta=$(iw dev 2>/dev/null | awk '/Interface/ {i = $2} /type managed/ {print i; exit}')
  phy=$(cat "/sys/class/net/$sta/phy80211/name" 2>/dev/null)
  # The card's own region; with no managed interface, any self-managed card's.
  cc=$(awk -v want="phy#${phy#phy}" -v any="${phy:+0}" '
    /^phy#/ && /self-managed/ && (any == "" || $1 == want) { s = 1; next } /^(global|phy#)/ { s = 0 }
    s && /^country/ { sub(":", "", $2); print $2; exit }' <<<"$reg")
  if [[ -n $cc ]]; then echo "$cc self"; return; fi
  cc=$(awk '/^global/ { g = 1; next } g && /^country/ { sub(":", "", $2); print $2; exit }' <<<"$reg")
  [[ -z $cc || $cc == 00 ]] || echo "$cc global"
}

# The Wi-Fi card can host a Wi-Fi Direct group, which fast mode needs.
can_wifi_direct() { [[ $(iw phy 2>/dev/null) == *P2P-GO* ]]; }

fast_on() { [[ -e $QS_FAST_DROPIN ]]; }

# Fast mode's root-owned copies match this version of the plugin.
fast_helper_current() {
  cmp -s "$QS_FAST_HELPER_SRC" "$QS_FAST_HELPER" && cmp -s "$QS_FAST_DROPIN_SRC" "$QS_FAST_DROPIN"
}

# Install or remove fast mode's root-owned copies, as root through $1 (pkexec from the bar's
# menu, which has no terminal; sudo from install.sh, which asks for the password once).
fast_install() {
  "$1" /bin/sh -c 'install -Dm755 "$1" "$3" && install -Dm644 "$2" "$4" && systemctl daemon-reload' sh \
    "$QS_FAST_HELPER_SRC" "$QS_FAST_DROPIN_SRC" "$QS_FAST_HELPER" "$QS_FAST_DROPIN"
}
fast_remove() {
  "$1" /bin/sh -c 'rm -f "$1" "$2" && rmdir --ignore-fail-on-non-empty "${2%/*}" "${1%/*}"; systemctl daemon-reload' sh \
    "$QS_FAST_HELPER" "$QS_FAST_DROPIN"
}

# Uncommitted edits in the plugin's git checkout, which make `omarchy plugin update` refuse.
local_edits() { git -C "$QS_DIR" status --porcelain --untracked-files=no 2>/dev/null | grep .; }
