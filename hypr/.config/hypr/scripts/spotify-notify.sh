#!/usr/bin/env bash
set -uo pipefail

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/spotify-art"
mkdir -p "$CACHE_DIR"

# Art older than seven days is swept. Sweeping lists the whole cache, so a
# watcher does it on its first eligible track and then at most once per
# interval, tracked in memory against the clock (no state file to go stale).
CLEANUP_INTERVAL="${SPOTIFY_NOTIFY_CLEANUP_INTERVAL:-86400}"
[[ "$CLEANUP_INTERVAL" =~ ^[0-9]+$ ]] || CLEANUP_INTERVAL=86400
last_cleanup=""

playerctl --player=spotify metadata --follow \
  --format '{{artist}}|{{title}}|{{album}}|{{mpris:artUrl}}' |
while IFS='|' read -r artist title album arturl; do
  [ -z "${title:-}" ] && continue

  icon=""

  case "${arturl:-}" in
    file://*)
      icon="${arturl#file://}"
      ;;
    http://*|https://*)
      # One file per art URL: the notification cards cache images by path, so
      # a shared file would show the first track's art on every later card.
      sum=$(printf '%s' "$arturl" | sha1sum)
      artfile="$CACHE_DIR/${sum%% *}.jpg"
      if [ -s "$artfile" ]; then
        touch "$artfile"
        icon="$artfile"
      elif curl --fail --location --silent --show-error \
        --proto '=http,https' --proto-redir '=http,https' \
        --connect-timeout 3 --max-time 5 "$arturl" -o "$artfile.part" &&
        mv -f "$artfile.part" "$artfile"; then
        icon="$artfile"
      else
        rm -f "$artfile.part"
      fi
      # A clock set backwards counts as due, so the sweep cannot stall.
      printf -v now '%(%s)T' -1
      if [ -z "$last_cleanup" ] || [ "$now" -lt "$last_cleanup" ] ||
        [ $((now - last_cleanup)) -ge "$CLEANUP_INTERVAL" ]; then
        find "$CACHE_DIR" -maxdepth 1 -type f -mtime +7 -delete
        last_cleanup=$now
      fi
      ;;
  esac

  body="$artist"
  [ -n "${album:-}" ] && body="$artist — $album"

  if [ -n "$icon" ] && [ -f "$icon" ]; then
    notify-send \
      -a "Spotify" \
      -r 991049 \
      -i "$icon" \
      "Now Playing" \
      "$title"$'\n'"$body"
  else
    notify-send \
      -a "Spotify" \
      -r 991049 \
      "Now Playing" \
      "$title"$'\n'"$body"
  fi
done
