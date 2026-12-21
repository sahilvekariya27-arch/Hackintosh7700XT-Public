#!/bin/bash
# SPDX-License-Identifier: MIT
# Fresh per-user install. A prebuilt helper avoids needing CLT on a new system.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
[[ $EUID != 0 ]] || { echo "Run as the desktop user without sudo." >&2; exit 1; }
case ${1:-} in --check|--install) ;; *) echo "Usage: $0 --check|--install [signed-iconwarm]" >&2; exit 2;; esac
label=local.rx7700xt.iconwarm
domain="gui/$(id -u)"
agent="$HOME/Library/LaunchAgents/$label.plist"
dest="$HOME/Library/Application Support/RX7700XT/IconWarm/iconwarm"
log="$HOME/Library/Logs/RX7700XT-IconWarm.log"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
bin=${2:-}
if [[ -z "$bin" ]]; then
    bin="$work/iconwarm"
    xcrun clang -O2 -Wall -Wextra -Werror -fobjc-arc -framework AppKit \
        -framework UniformTypeIdentifiers "$(dirname "$0")/iconwarm.m" -o "$bin"
    codesign -s - --identifier "$label" "$bin"
fi
codesign --verify --strict -R="identifier \"$label\"" "$bin"
plist="$work/job.plist"
plutil -create xml1 "$plist"
plutil -insert Label -string "$label" "$plist"
plutil -insert ProgramArguments -array "$plist"
plutil -insert ProgramArguments.0 -string "$dest" "$plist"
plutil -insert RunAtLoad -bool true "$plist"
plutil -insert LimitLoadToSessionType -string Aqua "$plist"
plutil -insert ProcessType -string Background "$plist"
plutil -insert Nice -integer 12 "$plist"
plutil -insert LowPriorityIO -bool true "$plist"
plutil -insert StandardOutPath -string "$log" "$plist"
plutil -lint "$plist"
if [[ "$1" == --check ]]; then
    echo "Icon helper and LaunchAgent validated."
    exit 0
fi
for file in "$dest" "$agent" "$log"; do
    if [[ -e "$file" || -L "$file" ]]; then echo "Already present: $file" >&2; exit 1; fi
done
if launchctl print "$domain/$label" >/dev/null 2>&1; then echo "Job already registered." >&2; exit 1; fi
mkdir -p "$(dirname "$dest")" "$(dirname "$agent")" "$(dirname "$log")"
install -m 700 "$bin" "$dest"
install -m 600 "$plist" "$agent"
touch "$log"
if ! launchctl bootstrap "$domain" "$agent"; then
    rm -f "$agent" "$dest" "$log"
    exit 1
fi
echo "Registered once per graphical login. Results in $log"
