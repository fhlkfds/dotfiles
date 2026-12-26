#!/usr/bin/env bash
# Fixture tests for `webapp launch` and the webapp-launch helper: a menu click
# reaches the browser with the app's URL, and the launch path stays lean -- it
# must not import argparse, the network stack or the modules only install and
# edit use, which together were most of its startup time. The helper runs the
# manager's current source on every launch and reads the app's metadata fresh.
#
# The browser is a stub that records its arguments, and everything lives under
# a scratch XDG tree, so nothing here opens a window or touches the network.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
manager="$repo_root/hypr/.config/hypr/webapp/manager.py"
helper="$repo_root/hypr/.local/bin/webapp-launch"
test_root=$(mktemp -d -t webapp-launch-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

python3 -m py_compile "$manager" || fail 'manager.py does not compile'
bash -n "$helper" || fail 'webapp-launch has a syntax error'

mkdir -p "$test_root/bin" "$test_root/config" "$test_root/data" \
  "$test_root/cache" "$test_root/runtime"
browser_log="$test_root/browser.log"
cat > "$test_root/bin/brave" <<EOF
#!/bin/sh
printf '%s\n' "\$@" > "$browser_log.tmp" && mv "$browser_log.tmp" "$browser_log"
EOF
chmod +x "$test_root/bin/brave"

# A scratch XDG_CONFIG_HOME has no hypr/webapp/manager.py, so the helper falls
# back to the manager next to it in this checkout rather than the stowed one.
export XDG_CONFIG_HOME="$test_root/config"
export XDG_DATA_HOME="$test_root/data"
export XDG_CACHE_HOME="$test_root/cache"
export XDG_RUNTIME_DIR="$test_root/runtime"
export WEBAPP_BROWSER="$test_root/bin/brave"

webapp() { python3 "$manager" "$@"; }

webapp install --name Tube --url https://tube.example.com/watch --no-icon \
  --json >/dev/null

# ── the helper reaches the browser ──────────────────────────────────────────
"$helper" tube || fail 'webapp-launch exited non-zero'
for _ in $(seq 50); do
  [[ -f $browser_log ]] && break
  sleep 0.1
done
[[ -f $browser_log ]] || fail 'the browser was never started'
[[ $(<"$browser_log") == --app=https://tube.example.com/watch ]] ||
  fail "the browser got the wrong arguments: $(<"$browser_log")"
printf 'ok: webapp-launch opens the app URL in app mode\n'

# ── the fast path stays lean ────────────────────────────────────────────────
rm -f "$browser_log"
loaded=$(python3 -I -S - "$manager" <<'PY'
import runpy, sys
manager = sys.argv[1]
sys.argv = [manager, "launch", "tube"]
try:
    runpy.run_path(manager, run_name="__main__")
except SystemExit as exc:
    if exc.code:
        raise
heavy = ("argparse", "urllib.request", "http.client", "html.parser",
         "configparser", "tempfile", "json", "dataclasses", "inspect")
print(" ".join(m for m in heavy if m in sys.modules))
PY
) || fail 'launching through the fast path failed'
[[ -z $loaded ]] || fail "launch imported modules it does not need: $loaded"
printf 'ok: launch skips argparse, the network stack and the manager-only modules\n'

# ── everything else still takes the full parser ─────────────────────────────
out=$(webapp launch --print-command tube)
[[ $out == *'"--app=https://tube.example.com/watch"'* ]] ||
  fail "--print-command lost the URL: $out"
webapp launch --help | grep -- '--print-command' >/dev/null ||
  fail 'launch --help no longer reaches argparse'
printf 'ok: other launch forms still parse normally\n'

# ── failures are still reported ─────────────────────────────────────────────
# Called directly: through the helper this would raise a desktop notification.
if webapp launch nosuch 2>"$test_root/missing.err"; then
  fail 'launching an unknown id succeeded'
fi
grep -q '^error: ' "$test_root/missing.err" ||
  fail 'an unknown id did not produce an error message'
printf 'ok: an unknown id fails with a message\n'

# ── icon discovery still parses page heads ──────────────────────────────────
python3 - "$repo_root/hypr/.config/hypr/webapp" <<'PY' || fail 'icon link parsing regressed'
import sys
sys.path.insert(0, sys.argv[1])
import weblib
html = """<html><head>
<link rel="icon" href="/favicon.ico">
<link rel="apple-touch-icon" href="/touch.png">
<link rel="icon" sizes="512x512" href="/big.png">
<meta property="og:image" content="/banner.jpg">
</head><body></body></html>"""
got = sorted(weblib._icon_link_candidates(html), reverse=True)
want = [(512, "/big.png"), (180, "/touch.png"), (32, "/favicon.ico"),
        (16, "/banner.jpg")]
assert got == want, got
PY
printf 'ok: icon links are still ranked\n'

# ── the helper always runs the manager's current source ─────────────────────
# A copy under the scratch config home also exercises the helper's first choice
# of manager, which the checkout fallback above does not.
mkdir -p "$test_root/config/hypr"
cp -R "$repo_root/hypr/.config/hypr/webapp" "$test_root/config/hypr/webapp"
rm -rf "$test_root/config/hypr/webapp/__pycache__"
launch_and_wait() {
  rm -f "$browser_log"
  "$helper" "$1" || fail "webapp-launch $1 exited non-zero"
  for _ in $(seq 50); do
    [[ -f $browser_log ]] && break
    sleep 0.1
  done
  [[ -f $browser_log ]] || fail "the browser was never started for $1"
}
launch_and_wait tube
[[ $(<"$browser_log") == --app=https://tube.example.com/watch ]] ||
  fail "the browser got the wrong arguments from the scratch manager: $(<"$browser_log")"
printf 'ok: the helper finds the manager under the config home\n'

# A bytecode cache keys on the source's modification time (whole seconds) and
# size. An edit that keeps both -- same-length change within the same second,
# the way a quick fix or a revert lands -- would keep running the old code if
# the manager were loaded from a cache. Swap two letters in the browser flag
# and restore the old mtime: the next launch must use the new source.
scratch_manager="$test_root/config/hypr/webapp/manager.py"
cp -p "$scratch_manager" "$test_root/manager.stamp"
size_before=$(stat -c %s "$scratch_manager")
sed -i 's|cmd = \[browser, f"--app={url}"\]|cmd = [browser, f"--aap={url}"]|' "$scratch_manager"
touch -r "$test_root/manager.stamp" "$scratch_manager"
[[ $(stat -c %s "$scratch_manager") == "$size_before" ]] ||
  fail 'the stale-source fixture changed the manager size'
grep -q -- '--aap=' "$scratch_manager" || fail 'the stale-source fixture did not edit the manager'
launch_and_wait tube
[[ $(<"$browser_log") == --aap=https://tube.example.com/watch ]] ||
  fail "a same-size, same-second edit of manager.py was not picked up: $(<"$browser_log")"
printf 'ok: an edit to manager.py is used by the very next launch\n'
sed -i 's|--aap=|--app=|' "$scratch_manager"
touch -r "$test_root/manager.stamp" "$scratch_manager"

# ── every launch reads the metadata again ───────────────────────────────────
sed -i 's|https://tube.example.com/watch|https://tube.example.com/edited?x=1#f|' \
  "$test_root/data/webapps/apps/tube.toml"
launch_and_wait tube
[[ $(<"$browser_log") == '--app=https://tube.example.com/edited?x=1#f' ]] ||
  fail "an edited URL was not picked up: $(<"$browser_log")"
printf 'ok: an edited URL is used by the next launch\n'

# ── the helper reports a failed launch where a menu user can see it ─────────
cat > "$test_root/bin/notify-send" <<EOF
#!/bin/sh
printf '%s\n' "\$@" > "$test_root/notify.log"
EOF
chmod +x "$test_root/bin/notify-send"
if PATH="$test_root/bin:$PATH" "$helper" nosuch; then
  fail 'the helper succeeded for an unknown id'
fi
grep -qx 'Could not launch nosuch' "$test_root/notify.log" ||
  fail "no notification for a failed launch: $(cat "$test_root/notify.log" 2>/dev/null)"
grep -q "no web app with id 'nosuch'" "$test_root/notify.log" ||
  fail 'the notification lost the error text'
printf 'ok: a failed launch raises a notification\n'

# ── WebApp is hand-written, so pin what the dataclass used to give ──────────
python3 - "$repo_root/hypr/.config/hypr/webapp" <<'PY' || fail 'WebApp semantics regressed'
import sys
sys.path.insert(0, sys.argv[1])
import weblib
fields = dict(id="a", name="A", url="https://a.example.com/", icon="",
              desktop_file="/d", wm_class="w", icon_source="generated",
              created_at="t")
app = weblib.WebApp(**fields)
assert app.version == weblib.SCHEMA_VERSION
assert app == weblib.WebApp(**fields)
assert app != weblib.WebApp(**dict(fields, name="B"))
assert app.__hash__ is None
assert repr(app).startswith("WebApp(id='a', name='A', url='https://a.example.com/'")
assert weblib.WebApp(*fields.values()).to_dict() == app.to_dict()
app.name = "B"                                   # edit renames in place
assert 'name = "B"' in app.to_toml()
try:
    weblib.WebApp(**{k: v for k, v in fields.items() if k != "url"})
except TypeError:
    pass
else:
    raise AssertionError("a missing field must still be an error")
PY
printf 'ok: WebApp keeps its fields, defaults, repr and equality\n'

printf 'all webapp launch tests passed\n'
