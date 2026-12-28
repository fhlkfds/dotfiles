#!/usr/bin/env bash
# WallpaperState must stop a running Wallhaven search before its cleanup
# deletes the search's files, ignore that search's late exit, and start the
# next search only after cleanup. Runs WallpaperStateSmoke.qml against a fake
# backend that logs each step.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
qs_root="$repo_root/quickshell/.config/quickshell"
test_root=$(mktemp -d -t wallpaper-state-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

command -v quickshell >/dev/null 2>&1 || {
  printf 'skip: quickshell is not installed\n'
  exit 0
}

mkdir -p "$test_root/.local/bin"
cat >"$test_root/.local/bin/hypr-wallpaper-picker" <<'EOF'
#!/usr/bin/env bash
log="$HOME/events"
case "$1" in
index) printf '{"items":[]}\n' ;;
cleanup) echo cleanup-start >>"$log"; sleep 0.3; echo cleanup-end >>"$log" ;;
search)
  echo "search-start $2" >>"$log"
  if [[ "$2" == slow-* ]]; then
    # Like the real backend: TERM removes its files, then it exits non-zero.
    trap 'kill "$sleeper"; sleep 0.3; echo "search-exit $2" >>"$log"; echo "$2 failed" >&2; exit 143' TERM
    sleep 10 & sleeper=$!
    wait "$sleeper"
    echo "search-finished-uncancelled $2" >>"$log"
    exit 0
  fi
  echo "search-exit $2" >>"$log"
  printf '{"page":1,"last_page":1,"items":[{"kind":"local","slug":"result-%s","name":"n","wallpaper":"w","path":"p"}]}\n' "$2"
  ;;
esac
EOF
chmod +x "$test_root/.local/bin/hypr-wallpaper-picker"

log=$test_root/smoke.log
HOME=$test_root QT_QPA_PLATFORM=offscreen \
  timeout 30 quickshell -p "$qs_root/WallpaperStateSmoke.qml" >"$log" 2>&1 || true
if grep -Eq '(^|[[:space:]])FAIL' "$log" || ! grep -Fq 'ok: wallpaper state smoke' "$log"; then
  sed -n '1,80p' "$log" >&2
  fail 'WallpaperStateSmoke.qml did not pass'
fi

expected='search-start slow-a
search-exit slow-a
cleanup-start
cleanup-end
search-start fast-a
search-exit fast-a
search-start slow-b
search-exit slow-b
cleanup-start
cleanup-end
search-start fast-b
search-exit fast-b'
actual=$(cat "$test_root/events")
[[ "$actual" == "$expected" ]] || {
  printf 'backend steps:\n%s\n' "$actual" >&2
  fail 'cleanup did not wait for the stopped search, or a search overlapped cleanup'
}

printf 'ok: wallpaper search stops before cleanup\n'
