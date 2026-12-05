#!/usr/bin/env bash
# Replace the installed master launcher only when the scheduler is idle.
set -euo pipefail
umask 077
home="$(cd -- "${HOME:?HOME required}" && pwd -P)"
base="$home/extension-library"
lock="$base/.atgv-launcher.lock"
target="$home/run.sh"
[[ -d "$base" && ! -L "$base" && -O "$base" ]] || { echo 'Missing or unsafe extension-library directory.' >&2; exit 1; }
[[ ! -L "$lock" && ( ! -e "$lock" || ( -f "$lock" && -O "$lock" ) ) ]] || exit 1
[[ ! -L "$target" && ( ! -e "$target" || ( -f "$target" && -O "$target" ) ) ]] || exit 1
exec 9>>"$lock"
flock -n 9 || { echo 'Launcher already running; update skipped.'; exit 0; }
tmp=$(mktemp "$home/.run.sh.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
curl --proto '=https' --tlsv1.2 -fsSL --max-time 120 https://raw.githubusercontent.com/aidilazharo/run/main/run.sh -o "$tmp"
[[ -s "$tmp" ]] && bash -n "$tmp"
if [[ -f "$target" ]] && cmp -s "$tmp" "$target"; then echo 'Launcher already current.'; exit 0; fi
chmod 700 "$tmp"
mv -fT -- "$tmp" "$target"
echo "Updated $target from aidilazharo/run."
