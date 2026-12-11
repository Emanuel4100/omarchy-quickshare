#!/usr/bin/env bash
# Quick Share for Omarchy: one-shot setup.
#
#   curl -fsSL https://raw.githubusercontent.com/Emanuel4100/omarchy-quickshare/main/install.sh | bash
#   ~/.config/omarchy/plugins/emanuel.quickshare/install.sh [--check | --uninstall]
#
# Adds the plugin (when run through curl), installs quickshare-direct from its latest release
# (checksum-verified), opens its ports in ufw/firewalld, sets the Wi-Fi region if none is set,
# routes the receiver's Accept/Decline prompts through bin/notify-send, links the `quickshare`
# CLI into ~/.local/bin, adds "Send to phone" to Nautilus, starts receiving and puts the icon on
# the bar.
#
# It first checks what's already done (changing nothing), shows the plan, asks its questions,
# then asks for the sudo password once and does the rest. Run it again any time: only what's
# missing or out of date is redone, which is also how a plugin update reaches the parts outside
# the plugin folder. Every command's output goes to ~/.cache/quickshare-direct/install.log.
#
# Environment: QS_REPO (plugin git URL), QS_YES=1 (ask nothing: skip the Wi-Fi region and fast mode)
set -euo pipefail

ID=emanuel.quickshare
REPO=${QS_REPO:-https://github.com/Emanuel4100/omarchy-quickshare.git}
QSD_REPO=papshmeare/quickshare-direct
PLUGIN_DIR=$HOME/.config/omarchy/plugins/$ID
OMARCHY_BIN=${OMARCHY_PATH:-/usr/share/omarchy}/bin
REGDOM_FILE=/etc/conf.d/wireless-regdom
export PATH="$OMARCHY_BIN:$HOME/.local/bin:$PATH"

if [[ -t 1 ]]; then
  bold=$'\e[1m' dim=$'\e[2m' green=$'\e[32m' yellow=$'\e[33m' red=$'\e[31m' reset=$'\e[0m'
else
  bold='' dim='' green='' yellow='' red='' reset=''
fi
LOG=
# Messages go to the terminal and, once it's open, to the log (without colors).
logline() { [[ -z $LOG ]] || printf '%s\n' "$*" >>"$LOG"; }
ok() { printf '  %s✓%s %s\n' "$green" "$reset" "$*"; logline "  ✓ $*"; }
note() { printf '  %s!%s %s\n' "$yellow" "$reset" "$*"; logline "  ! $*"; }
die() { printf '%serror:%s %s\n' "$red" "$reset" "$*" >&2; logline "error: $*"; exit 1; }

interactive() { [[ -t 0 && -t 1 && -z ${QS_YES:-} ]]; }
confirm() { interactive && gum confirm "$@"; }

# Run a command with its output in the log only. When it fails, show the end of that output.
run() {
  local rc
  logline "\$ $*"
  "$@" >>"$LOG" 2>&1 && return 0
  rc=$?
  printf '%s    … %s\n' "$dim" "$reset" >&2
  tail -n 12 "$LOG" | sed 's/^/    /' >&2
  return "$rc"
}

# Cleanup on exit: temp files, the sudo keep-alive, and which step failed.
TMP_DIRS=() SUDO_KEEPER= CURRENT=
on_exit() {
  local rc=$?
  [[ -z $SUDO_KEEPER ]] || kill "$SUDO_KEEPER" 2>/dev/null || true
  (( ${#TMP_DIRS[@]} == 0 )) || rm -rf "${TMP_DIRS[@]}"
  if (( rc != 0 )) && [[ -n $CURRENT ]]; then
    printf '\n%s✗ "%s" failed.%s\n' "$red" "$CURRENT" "$reset" >&2
    printf '  Full log: %s\n' "$LOG" >&2
    printf '  Fix what it says above and run install.sh again; finished steps are skipped.\n' >&2
  fi
}
trap on_exit EXIT

# curl | bash, or a copy outside the plugin folder: add the plugin, then run its own install.sh
# with the terminal as stdin (the pipe is the script itself, so prompts can't read from it).
bootstrap() {
  command -v omarchy >/dev/null || die "this is an Omarchy plugin; Omarchy wasn't found (https://omarchy.org)"
  if [[ -f $PLUGIN_DIR/manifest.json ]]; then
    ok "plugin already added: $PLUGIN_DIR"
  elif [[ ${1:-} == --uninstall ]]; then
    die "$ID isn't installed"
  else
    printf '%s==>%s Adding the plugin\n' "$bold" "$reset"
    omarchy plugin add "$REPO" --yes
  fi
  if [[ ! -x $PLUGIN_DIR/install.sh || ! -f $PLUGIN_DIR/lib/common.sh ]]; then
    [[ -d $PLUGIN_DIR/.git ]] || die "$PLUGIN_DIR is an old copy without lib/common.sh; remove it and run this again"
    printf '%s==>%s Updating the plugin (this copy is too old for this installer)\n' "$bold" "$reset"
    omarchy plugin update "$ID" --yes ||
      die "couldn't update $PLUGIN_DIR (local edits?); run: $PLUGIN_DIR/quickshare update"
  fi
  if [[ -t 0 ]]; then
    exec "$PLUGIN_DIR/install.sh" "$@"
  elif (: </dev/tty) 2>/dev/null; then
    exec "$PLUGIN_DIR/install.sh" "$@" </dev/tty
  else
    QS_YES=1 exec "$PLUGIN_DIR/install.sh" "$@" </dev/null
  fi
}

# ---------------------------------------------------------------------------------------------
# The steps. Each has a title, check_<step> (no side effects; sets DETAIL; returns 0 done,
# 1 to do, 2 nothing to do but worth a note) and do_<step>. ROOT lists the ones that use sudo.

STEPS=(qsd firewall region prompts cli beacon nautilus openwith receiver audio bar fast)
declare -A TITLE=(
  [qsd]="quickshare-direct (the receiver)"
  [firewall]="Firewall"
  [region]="Wi-Fi region"
  [prompts]="Accept/Decline as an Omarchy menu"
  [cli]="quickshare command"
  [beacon]="Waking up phones for sending"
  [nautilus]="Send from the file manager"
  [openwith]="Files open in their own apps"
  [receiver]="Receiving"
  [audio]="Bluetooth headphones during transfers"
  [bar]="Bar icon"
  [fast]="Fast Wi-Fi transfers"
)
declare -A ROOT=([qsd]=1 [firewall]=1 [region]=1 [beacon]=1 [openwith]=1 [fast]=1)
declare -A STATE=()
DETAIL=

pkg_arch() {
  case $(uname -m) in
    x86_64) echo x86_64 ;;
    aarch64) echo aarch64 ;;
    *) die "quickshare-direct has packages for x86_64 and aarch64 only, not $(uname -m)" ;;
  esac
}

# Latest quickshare-direct release tag (e.g. qsd-v0.1.5), from where /releases/latest redirects.
latest_tag() {
  curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$QSD_REPO/releases/latest" 2>/dev/null |
    sed -n 's|.*/releases/tag/||p'
}

QSD_HAVE= QSD_TAG=
check_qsd() {
  QSD_HAVE=$(pacman -Q quickshare-direct 2>/dev/null | awk '{print $2}') || true
  if [[ -z $QSD_HAVE ]] && command -v quickshare-direct >/dev/null; then
    DETAIL="installed outside pacman ($(command -v quickshare-direct)); left alone"
    return 0
  fi
  QSD_TAG=$(latest_tag) || true
  if [[ -z $QSD_TAG ]]; then
    [[ -n $QSD_HAVE ]] || die "couldn't reach github.com to download quickshare-direct"
    DETAIL="$QSD_HAVE (couldn't check for a newer release)"
    return 2
  fi
  if [[ -n $QSD_HAVE ]] && (( $(vercmp "${QSD_HAVE%-*}" "${QSD_TAG#qsd-v}") >= 0 )); then
    DETAIL=$QSD_HAVE
    return 0
  fi
  DETAIL="install ${QSD_HAVE:+$QSD_HAVE → }${QSD_TAG#qsd-v}"
  return 1
}
do_qsd() {
  local file tmp base
  file=quickshare-direct-$(pkg_arch).pkg.tar.zst
  base=https://github.com/$QSD_REPO/releases/download/$QSD_TAG
  tmp=$(mktemp -d)
  TMP_DIRS+=("$tmp")
  echo "  downloading $file ($QSD_TAG)"
  curl -fL --retry 3 --progress-bar -o "$tmp/$file" "$base/$file"
  run curl -fsSL --retry 3 -o "$tmp/SHA256SUMS" "$base/SHA256SUMS"
  (cd "$tmp" && sha256sum --check --ignore-missing --quiet SHA256SUMS) >>"$LOG" 2>&1 ||
    die "$file doesn't match the release's SHA256SUMS"
  ok "checksum matches"
  run sudo pacman -U --needed --noconfirm "$tmp/$file"
  ok "installed ${QSD_HAVE:+$QSD_HAVE → }${QSD_TAG#qsd-v}"
}

FW=
check_firewall() {
  if command -v ufw >/dev/null && systemctl is-active -q ufw; then
    FW=ufw
    # App rules are recorded by name in user.rules, which is world-readable.
    if grep -q 'quickshare-direct' /etc/ufw/user.rules 2>/dev/null; then DETAIL="ufw allows quickshare-direct"; return 0; fi
    DETAIL="ufw: allow quickshare-direct (TCP 46257-46258)"
    return 1
  elif command -v firewall-cmd >/dev/null && systemctl is-active -q firewalld; then
    FW=firewalld
    if firewall-cmd -q --query-service=quickshare-direct 2>/dev/null; then DETAIL="firewalld allows quickshare-direct"; return 0; fi
    DETAIL="firewalld: allow quickshare-direct"
    return 1
  fi
  DETAIL="no active firewall"
  return 0
}
do_firewall() {
  if [[ $FW == ufw ]]; then
    run sudo ufw allow quickshare-direct
  else
    run sudo firewall-cmd --permanent --add-service=quickshare-direct
    run sudo firewall-cmd --reload
  fi
  ok "$FW allows quickshare-direct"
}

# The country of the system timezone, as a regulatory domain guess (Israel → Asia/Jerusalem → IL).
timezone_country() {
  local tz canon
  tz=$(timedatectl show -p Timezone --value 2>/dev/null) || return 0
  canon=$(awk -v z="$tz" '$1 == "L" && $3 == z { print $2; exit }' /usr/share/zoneinfo/tzdata.zi 2>/dev/null) || true
  awk -F'\t' -v z="${canon:-$tz}" '$3 == z { print $1; exit }' /usr/share/zoneinfo/zone.tab 2>/dev/null || true
}

REGION=
check_region() {
  local r
  r=$(wifi_region)
  case $r in
    *self) DETAIL="${r% *}, set by the Wi-Fi card"; return 0 ;;
    ?*) DETAIL=${r% *}; return 0 ;;
  esac
  if interactive && [[ ! -e $QS_STATE_DIR/asked-region ]]; then
    DETAIL="not set, so the direct Wi-Fi link can't use 5 GHz: you'll be asked for your country"
    return 1
  fi
  DETAIL="not set, so the direct Wi-Fi link can't use 5 GHz (sudo iw reg set XX)"
  return 2
}
ask_region() {
  local cc
  cc=$(gum input --header "Wi-Fi region: your country's 2-letter code (empty to skip)" \
    --value "$(timezone_country)" --char-limit 2) || true
  cc=${cc^^}
  if [[ -z $cc ]]; then
    touch "$QS_STATE_DIR/asked-region"
    return 1
  fi
  [[ $cc =~ ^[A-Z]{2}$ ]] || die "'$cc' isn't a 2-letter country code"
  REGION=$cc
}
do_region() {
  run sudo iw reg set "$REGION"
  if grep -q "^#\?WIRELESS_REGDOM=\"$REGION\"" "$REGDOM_FILE" 2>/dev/null; then
    run sudo sed -i -e 's/^WIRELESS_REGDOM=/#&/' -e "s/^#WIRELESS_REGDOM=\"$REGION\"/WIRELESS_REGDOM=\"$REGION\"/" "$REGDOM_FILE"
    ok "set to $REGION (saved in $REGDOM_FILE)"
  else
    note "set to $REGION until reboot ($REGDOM_FILE has no entry for it)"
  fi
}

# quickshare-direct asks Accept/Decline through notify-send; our shim must come first on the
# receiver's PATH (systemd reads this file as-is, so the paths are written out in full). The shim
# gives every notification our icon, by its icon-theme name.
want_path() { echo "PATH=$QS_DIR/bin:$OMARCHY_BIN:$HOME/.local/bin:/usr/local/bin:/usr/bin"; }
check_prompts() {
  DETAIL="routed through $QS_ENV_FILE"
  cmp -s "$QS_DIR/assets/quickshare.svg" "$QS_ICON_FILE" &&
    grep -qxF "$(want_path)" "$QS_ENV_FILE" 2>/dev/null && (( $(grep -c '^PATH=' "$QS_ENV_FILE") == 1 ))
}
do_prompts() {
  local rest
  mkdir -p "${QS_ICON_FILE%/*}" "${QS_ENV_FILE%/*}"
  cp "$QS_DIR/assets/quickshare.svg" "$QS_ICON_FILE"
  rest=$(grep -v '^PATH=' "$QS_ENV_FILE" 2>/dev/null || true)
  printf '%s\n' ${rest:+"$rest"} "$(want_path)" > "$QS_ENV_FILE"
  ok "icon installed, prompts routed through $QS_ENV_FILE"
}

check_cli() {
  if [[ $(readlink -f "$QS_CLI_LINK" 2>/dev/null) == "$QS_DIR/quickshare" ]]; then
    DETAIL=$QS_CLI_LINK
    return 0
  elif [[ -e $QS_CLI_LINK && ! -L $QS_CLI_LINK ]]; then
    DETAIL="$QS_CLI_LINK exists and isn't a link to this plugin; left alone"
    return 2
  fi
  DETAIL="link $QS_CLI_LINK"
  return 1
}
do_cli() {
  mkdir -p "${QS_CLI_LINK%/*}"
  ln -sfn "$QS_DIR/quickshare" "$QS_CLI_LINK"
  ok "linked $QS_CLI_LINK"
}

# Sending wakes up phones on their receive screen with a Bluetooth beacon (scripts/qs-beacon),
# which needs Python's D-Bus and GLib bindings, for the system Python.
check_beacon() {
  if have_beacon_deps; then DETAIL="python-dbus and python-gobject installed"; return 0; fi
  DETAIL="install python-dbus and python-gobject"
  return 1
}
do_beacon() {
  run sudo pacman -S --needed --noconfirm python-dbus python-gobject
  ok "installed python-dbus and python-gobject"
}

# Nautilus: right-click → Scripts → Send to phone (Quick Share), for one or several files.
nautilus_script() {
  printf '%s\n' '#!/usr/bin/env bash' \
    '# Nautilus: right-click → Scripts → Send to phone. Installed by emanuel.quickshare (install.sh).' \
    "exec $(printf '%q' "$QS_DIR/quickshare") send \"\$@\""
}
check_nautilus() {
  DETAIL="right-click → Scripts → Send to phone (Quick Share)"
  [[ -f $QS_NAUTILUS_SCRIPT && $(cat "$QS_NAUTILUS_SCRIPT") == "$(nautilus_script)" ]]
}
do_nautilus() {
  mkdir -p "${QS_NAUTILUS_SCRIPT%/*}"
  nautilus_script > "$QS_NAUTILUS_SCRIPT"
  chmod +x "$QS_NAUTILUS_SCRIPT"
  ok "Nautilus: right-click → Scripts → Send to phone (Quick Share)"
}

# quickshare-direct's "Send with Quick Share" entry claims ~50 file types, so a file with no other
# app (zip, csv, xlsx, apk…) opened as a Quick Share send, from the file manager and from xdg-open.
# A user-level Hidden= copy isn't enough: xdg-open falls back to the system entry. So the entry
# is removed, and a pacman hook removes it again after every upgrade of the package.
check_openwith() {
  DETAIL="no \"Send with Quick Share\" in Open With or as a default app"
  # cmp exits 2 when the hook is missing, which the plan would read as "nothing to do".
  cmp -s "$QS_OPENWITH_HOOK_SRC" "$QS_OPENWITH_HOOK" && [[ ! -e $QS_SEND_DESKTOP ]] || return 1
}
do_openwith() {
  run sudo install -Dm644 "$QS_OPENWITH_HOOK_SRC" "$QS_OPENWITH_HOOK"
  if [[ -e $QS_SEND_DESKTOP ]]; then
    run sudo rm -f "$QS_SEND_DESKTOP"
    ! command -v update-desktop-database >/dev/null ||
      run sudo update-desktop-database --quiet "${QS_SEND_DESKTOP%/*}"
  fi
  ok "files open in their own apps; send from the bar icon or right-click → Scripts"
}

# Running, and started with the current prompt routing (else it needs a restart).
check_receiver() {
  local pid
  if systemctl --user is-active -q "$QS_UNIT"; then
    pid=$(systemctl --user show -p MainPID --value "$QS_UNIT")
    if grep -qzxF "$(want_path)" "/proc/$pid/environ" 2>/dev/null; then
      DETAIL="on: phones can pick $(device_name)"
      return 0
    fi
    DETAIL="restart, to pick up the prompt routing"
    return 1
  fi
  DETAIL="turn on, so phones can pick $(device_name)"
  return 1
}
do_receiver() {
  run systemctl --user daemon-reload
  if systemctl --user is-active -q "$QS_UNIT"; then
    run systemctl --user restart "$QS_UNIT"
    ok "restarted with the prompt routing"
  else
    run systemctl --user enable --now "$QS_UNIT"
    ok "on: phones can now pick $(device_name)"
  fi
}

# Bluetooth headphones share the Wi-Fi card's 2.4 GHz radio with Wi-Fi Direct: a user service lowers
# their bitrate while a big transfer runs (`quickshare audio`).
check_audio() {
  DETAIL="lower bitrate during big transfers ($("$QS_DIR/quickshare" audio))"
  cmp -s "$QS_DIR/systemd/$QS_AUDIO_UNIT" "$QS_AUDIO_UNIT_FILE" &&
    systemctl --user is-enabled -q "$QS_AUDIO_UNIT" 2>/dev/null &&
    { ! systemctl --user is-active -q "$QS_UNIT" || systemctl --user is-active -q "$QS_AUDIO_UNIT"; }
}
do_audio() {
  mkdir -p "${QS_AUDIO_UNIT_FILE%/*}"
  install -m644 "$QS_DIR/systemd/$QS_AUDIO_UNIT" "$QS_AUDIO_UNIT_FILE"
  run systemctl --user daemon-reload
  run systemctl --user enable "$QS_AUDIO_UNIT"
  if systemctl --user is-active -q "$QS_UNIT"; then run systemctl --user restart "$QS_AUDIO_UNIT"; fi
  ok "lower bitrate during transfers: $("$QS_DIR/quickshare" audio) (change it: quickshare audio MB|off)"
}

check_bar() {
  DETAIL="on the bar"
  omarchy plugin list --json 2>/dev/null | jq -e --arg id "$ID" 'any(.[]; .id == $id and .enabled)' >/dev/null
}
do_bar() {
  omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
  run omarchy plugin enable "$ID"
  ok "added to the bar"
}

# The helper runs as root from a copy in /usr/local, which a plugin update doesn't touch: refresh it.
# Offered once, on cards that can host a Wi-Fi Direct group.
FAST_WANT=
check_fast() {
  if fast_on; then
    if fast_helper_current; then DETAIL="on"; return 0; fi
    DETAIL="on: update its helper to this version"
    FAST_WANT=1
    return 1
  fi
  if ! can_wifi_direct; then
    DETAIL="this Wi-Fi card can't do Wi-Fi Direct, so transfers use Bluetooth"
    return 0
  fi
  if interactive && [[ ! -e $QS_STATE_DIR/asked-fast ]]; then
    DETAIL="off: you'll be asked whether to turn it on"
    return 1
  fi
  DETAIL="off: transfers use Bluetooth (turn on any time: quickshare fast on)"
  return 0
}
ask_fast() {
  [[ -z $FAST_WANT ]] || return 0
  touch "$QS_STATE_DIR/asked-fast"
  if gum confirm --default=false "Turn on fast Wi-Fi transfers? Your Wi-Fi stays connected where the card allows it, else it pauses during a transfer (see the README)."; then
    FAST_WANT=1
  else
    return 1
  fi
}
do_fast() {
  run fast_install sudo
  ok "on (the journal says how each transfer went: journalctl -u 'quickshare-ap@*')"
}

# ---------------------------------------------------------------------------------------------

# Check every step and print the plan. Fills STATE and TODO.
TODO=()
plan() {
  local s rc mark
  TODO=()
  for s in "${STEPS[@]}"; do
    rc=0
    DETAIL=
    "check_$s" || rc=$?
    STATE[$s]=$rc
    case $rc in
      0) mark="$green✓$reset" ;;
      1) mark="$bold•$reset"; TODO+=("$s") ;;
      *) mark="$yellow!$reset" ;;
    esac
    printf '  %s %-38s %s%s%s%s\n' "$mark" "${TITLE[$s]}" "$dim" "$DETAIL" "$reset" \
      "$( (( rc == 1 && ${ROOT[$s]:-0} )) && echo " ${yellow}(sudo)$reset")"
    logline "  [$rc] ${TITLE[$s]}: $DETAIL"
  done
}

# Ask the plan's questions up front, so the rest runs on its own. A "no" drops the step.
ask() {
  local s keep=()
  for s in "${TODO[@]}"; do
    case $s in
      region) ask_region || { ok "Wi-Fi region: skipped"; continue; } ;;
      fast) ask_fast || { ok "Fast Wi-Fi: off (turn on any time: quickshare fast on)"; continue; } ;;
    esac
    keep+=("$s")
  done
  TODO=("${keep[@]}")
}

# One password prompt for every step that needs root, kept valid until the end.
sudo_once() {
  local s
  for s in "${TODO[@]}"; do
    if [[ -n ${ROOT[$s]:-} ]]; then
      echo
      echo "  Steps marked (sudo) need your password; it's asked once, now."
      sudo -v || die "sudo is needed for the steps marked (sudo)"
      ( while kill -0 "$$" 2>/dev/null; do sudo -n -v 2>/dev/null || exit 0; sleep 50; done ) &
      SUDO_KEEPER=$!
      return
    fi
  done
}

finish() {
  local problems
  mkdir -p "$QS_STATE_DIR"
  plugin_version > "$QS_SETUP_STAMP"
  CURRENT=
  printf '\n%s==>%s Checking the setup\n' "$bold" "$reset"
  problems=$("$QS_DIR/quickshare" doctor --quiet 2>&1) || true
  if [[ -n $problems ]]; then
    printf '%s\n' "$problems"
  else
    ok "everything checks out"
  fi
  printf '\n%sDone.%s On your phone: Share → Quick Share → pick %s%s%s.\n' "$bold" "$reset" "$bold" "$(device_name)" "$reset"
  echo "To send, click the bar icon (the phone must be on its Quick Share receive screen)."
  echo "Log: $LOG"
}

do_install() {
  local check_only=${1:-} s i=0
  [[ $EUID -ne 0 ]] || die "run this as your normal user, not root; it uses sudo where it has to"
  command -v omarchy-shell >/dev/null || die "this is an Omarchy plugin; Omarchy wasn't found (https://omarchy.org)"
  pkg_arch >/dev/null
  mkdir -p "$QS_CACHE_DIR" "$QS_STATE_DIR"
  LOG=$QS_CACHE_DIR/install.log
  printf 'install.sh %s, %s\n' "$(plugin_version)" "$(date '+%F %T')" > "$LOG"

  printf '%sQuick Share for Omarchy %s%s' "$bold" "$(plugin_version)" "$reset"
  case $(setup_state) in
    outdated) printf ' %s(finishing the update from %s)%s' "$dim" "$(setup_version)" "$reset" ;;
  esac
  printf '\n\n'
  plan

  if [[ $check_only == --check ]]; then
    (( ${#TODO[@]} )) && printf '\n%d step(s) to do: run install.sh to do them.\n' "${#TODO[@]}" ||
      printf '\nEverything is set up.\n'
    return 0
  fi
  if (( ${#TODO[@]} == 0 )); then
    finish
    return 0
  fi

  echo
  interactive && ask
  if (( ${#TODO[@]} == 0 )); then
    finish
    return 0
  fi
  if interactive && ! gum confirm "Set up the ${#TODO[@]} step(s) marked •?"; then
    echo "Nothing changed."
    return 1
  fi
  sudo_once

  for s in "${TODO[@]}"; do
    i=$((i + 1))
    CURRENT=${TITLE[$s]}
    printf '\n%s[%d/%d]%s %s\n' "$bold" "$i" "${#TODO[@]}" "$reset" "$CURRENT"
    logline "[$i/${#TODO[@]}] $CURRENT"
    "do_$s"
  done
  finish
}

uninstall() {
  mkdir -p "$QS_CACHE_DIR"
  LOG=$QS_CACHE_DIR/install.log
  printf 'install.sh --uninstall, %s\n' "$(date '+%F %T')" > "$LOG"
  printf '%sRemoving Quick Share for Omarchy%s\n' "$bold" "$reset"
  if fast_on; then
    sudo -v
    run fast_remove sudo
    ok "fast Wi-Fi off"
  fi
  if systemctl --user cat "$QS_UNIT" >/dev/null 2>&1; then
    systemctl --user disable --now "$QS_UNIT" 2>/dev/null || true
    ok "receiving off"
  fi
  if [[ -e $QS_AUDIO_UNIT_FILE ]]; then
    systemctl --user disable --now -q "$QS_AUDIO_UNIT" 2>/dev/null || true
    "$QS_DIR/quickshare" audio-restore 2>/dev/null || true
    rm -f "$QS_AUDIO_UNIT_FILE"
    systemctl --user daemon-reload
    ok "headphone service removed"
  fi
  if [[ -f $QS_ENV_FILE ]] && grep -q "^PATH=$QS_DIR/bin:" "$QS_ENV_FILE"; then
    sed -i '\|^PATH='"$QS_DIR"'/bin:|d' "$QS_ENV_FILE"
    [[ -s $QS_ENV_FILE ]] || { rm -f "$QS_ENV_FILE"; rmdir --ignore-fail-on-non-empty "${QS_ENV_FILE%/*}"; }
    ok "prompt routing removed from $QS_ENV_FILE"
  fi
  if [[ -e $QS_OPENWITH_HOOK ]]; then
    sudo -v
    run sudo rm -f "$QS_OPENWITH_HOOK"
    ok "Open With hook removed (\"Send with Quick Share\" comes back when quickshare-direct is reinstalled)"
  fi
  rm -f "$QS_ICON_FILE" "$QS_NAUTILUS_SCRIPT"
  rm -rf "$QS_STATE_DIR"
  if [[ -L $QS_CLI_LINK && $(readlink -f "$QS_CLI_LINK") == "$QS_DIR/quickshare" ]]; then
    rm -f "$QS_CLI_LINK"
    ok "removed $QS_CLI_LINK"
  fi
  if pacman -Q quickshare-direct >/dev/null 2>&1 &&
    confirm --default=false "Also uninstall the quickshare-direct package (and its firewall rule)?"; then
    if command -v ufw >/dev/null && grep -q 'quickshare-direct' /etc/ufw/user.rules 2>/dev/null; then
      run sudo ufw delete allow quickshare-direct && ok "ufw rule removed"
    fi
    run sudo pacman -R --noconfirm quickshare-direct
    ok "quickshare-direct uninstalled"
  elif pacman -Q quickshare-direct >/dev/null 2>&1; then
    note "quickshare-direct stays installed (remove it with: sudo pacman -R quickshare-direct)"
  fi
  exec omarchy plugin remove "$ID" --yes
}

usage() {
  cat <<'USAGE'
Quick Share for Omarchy: set up (or remove) the plugin, quickshare-direct and the bar icon.

  install.sh               install, update, or finish/repair an install (safe to run again)
  install.sh --check       show what's set up and what install.sh would do; changes nothing
  install.sh --uninstall   remove the plugin; asks before removing quickshare-direct too

Environment: QS_YES=1 asks nothing; QS_REPO=<git url> adds the plugin from another repo.
Log of the last run: ~/.cache/quickshare-direct/install.log
USAGE
}

main() {
  case ${1:-} in
    "" | --uninstall | --check) ;;
    -h | --help) usage; return ;;
    *) die "unknown option: $1 (try --help)" ;;
  esac
  if [[ $(readlink -f "${BASH_SOURCE[0]:-}" 2>/dev/null) != "$(readlink -f "$PLUGIN_DIR/install.sh" 2>/dev/null)" ]]; then
    bootstrap "$@"
  fi
  QS_DIR=$(readlink -f "$PLUGIN_DIR")
  # shellcheck source=lib/common.sh
  source "$QS_DIR/lib/common.sh"
  if [[ ${1:-} == --uninstall ]]; then uninstall; else do_install "${1:-}"; fi
}

# On one line: with curl | bash, bash reads the script from the pipe as it runs.
main "$@"; exit
