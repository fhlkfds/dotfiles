#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

# Parse the file the way the Arch spotify launcher does.
mapfile -t flags <<<"$(grep -v '^#' "$repo_root/xdg/.config/spotify-flags.conf")"
[[ "${#flags[@]}" -eq 1 && "${flags[0]}" == --ozone-platform=wayland ]] || {
  printf 'FAIL: Spotify would start with unexpected flags:' >&2
  printf ' [%s]' "${flags[@]}" >&2
  printf '\n' >&2
  exit 1
}

printf 'ok: Spotify flags\n'
