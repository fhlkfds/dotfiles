#!/usr/bin/env python3
"""Fixture tests for hypr/.local/bin/wallfx, the wallpaper transition maps.

Everything runs against a temporary cache, data dir and wallpaper folder; the
cut-out model is never loaded (a fake mask stands in for it).
"""
import importlib.machinery
import importlib.util
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WALLFX = ROOT / "hypr/.local/bin/wallfx"

try:
    import numpy as np
    from PIL import Image
except ImportError as exc:
    print(f"skip: {exc.name} not installed, wallfx maps not tested")
    sys.exit(0)

failures = 0


def check(ok, name):
    global failures
    print(("ok   " if ok else "FAIL ") + name)
    failures += 0 if ok else 1


tmp = Path(tempfile.mkdtemp(prefix="wallfx-test."))
env = dict(os.environ,
           WALLFX_CACHE_DIR=str(tmp / "cache"), WALLFX_DATA_DIR=str(tmp / "data"),
           WALLFX_WALLPAPER_DIR=str(tmp / "walls"), WALLFX_NO_OUTLINE=str(tmp / "no-outline"),
           WALLFX_NOTIFY="true", WALLFX_RENEW_DELAY="0")
os.environ.update(env)


def run(*args):
    return subprocess.run([sys.executable, str(WALLFX), *args], env=env,
                          capture_output=True, text=True, timeout=120)


def load():
    loader = importlib.machinery.SourceFileLoader("wallfx_fixture", str(WALLFX))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


def image(path, size=(320, 180), color=(40, 80, 120)):
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.new("RGB", size, color).save(path)
    return path


def arrival16(path):
    a = np.asarray(Image.open(path), np.uint32)
    return a[..., 0] * 256 + a[..., 1]


check(run("--help").returncode == 0, "--help exits 0")
check(run("bogus").returncode == 2, "an unknown command exits 2")
check(run("pick").returncode == 2, "pick without an image exits 2")
check(run("pick", "a", "--bogus").returncode == 2, "an unknown flag exits 2")
run("install", "--dry-run")
check(not (tmp / "data").exists(), "install --dry-run creates nothing")

spread = run("spread")
check(spread.returncode == 0, "spread exits 0")
field, smooth = (Path(p) for p in spread.stdout.splitlines())
check(field.exists() and smooth.exists(), "spread prints a map and its smooth twin")
with Image.open(field) as f:
    check(f.mode == "RGB" and f.size == (480, 270),
          "the contagion map is 480x270 RGB with no alpha for Qt to premultiply")
ranks = arrival16(field)
check(ranks.min() == 0 and ranks.max() == 65535, "arrival ranks span the whole transition")
# Ranked by area: at 30 % of the transition, 30 % of the screen is new.
check(abs((ranks <= 0.3 * 65535).mean() - 0.3) < 0.01, "the covered area grows evenly with time")
check(int(np.asarray(Image.open(smooth))[..., 0].max()) == 0,
      "the smooth twin keeps its 16 bits in G and B, R free")


def zlib_level_bits(path):
    """FLEVEL of the PNG's zlib stream: 0 = fastest (level 0-1), 2 = default, 3 = best."""
    data = Path(path).read_bytes()
    pos = 8
    while pos < len(data):
        size, kind = int.from_bytes(data[pos:pos + 4], "big"), data[pos + 4:pos + 8]
        if kind == b"IDAT":
            return data[pos + 9] >> 6
        pos += 12 + size
    return None


# The pair is written with fast compression (level 1): the pixels must come back
# exactly, the encoder must stay on the fast setting, and the files must not
# grow past the raw pixels.
pair_map = (np.arange(480 * 270, dtype=np.uint32).reshape(270, 480) * 7919 % 65536).astype(np.uint16)
pair_a, pair_b = tmp / "pair" / "m.png", tmp / "pair" / "s.png"
pair_a.parent.mkdir(parents=True, exist_ok=True)
fx = load()
fx._write_pair(str(pair_a), str(pair_b), pair_map)
want_map = np.zeros((270, 480, 3), np.uint8)
want_map[..., 0], want_map[..., 1] = pair_map >> 8, pair_map & 255
want_smooth = fx._rgb16(fx._blur(pair_map.astype(np.float64) / 65535.0, 2.5))
check(np.array_equal(np.asarray(Image.open(pair_a)), want_map)
      and np.array_equal(np.asarray(Image.open(pair_b)), want_smooth),
      "the cached pair decodes to exactly the intended pixels")
check(zlib_level_bits(pair_a) == 0 and zlib_level_bits(pair_b) == 0,
      "the pair is written with fast PNG compression")
check(max(pair_a.stat().st_size, pair_b.stat().st_size) <= 480 * 270 * 3 + 1024,
      "a cached map is never larger than its raw pixels")
check(not list(pair_a.parent.glob("*.tmp.png")), "writing a pair leaves no temporary file")

# The pool slot used by a change is redrawn behind it, so patterns never repeat.
before = field.read_bytes()
deadline = time.time() + 30
while time.time() < deadline and field.read_bytes() == before:
    time.sleep(0.1)
check(field.read_bytes() != before, "a used pool map is renewed in the background")

new = image(tmp / "walls" / "new.png")
pick = run("pick", str(new))
words = pick.stdout.splitlines()
check(pick.returncode == 0 and words[0] == "contagion" and len(words) == 3
      and all(Path(p).exists() for p in words[1:]),
      "a wallpaper with no outline support gets contagion maps")

wallfx = load()
base = Path(wallfx.CACHE) / "outline" / wallfx._key(str(new))
base.parent.mkdir(parents=True, exist_ok=True)
for suffix in ("-field.png", "-line.png"):
    image(Path(str(base) + suffix))
Path(str(base) + ".json").write_text('{"ok": true}')
check(run("pick", str(new)).stdout.splitlines() == ["outline", f"{base}-field.png", f"{base}-line.png"],
      "a wallpaper with a cached character gets its outline maps")

(tmp / "no-outline").write_text("# comment\nnew.png\n")
check(run("pick", str(new)).stdout.splitlines()[0] == "contagion",
      "a wallpaper on the no-outline list gets contagion anyway")
(tmp / "no-outline").unlink()

Path(str(base) + ".json").write_text('{"ok": false}')
check(run("pick", str(new)).stdout.splitlines()[0] == "contagion",
      "a wallpaper cached as having no character gets contagion")

# The contagion arrival times (Dijkstra) run on a padded grid. Compare against
# the plain bounds-checked version they replaced: every time must be identical,
# so the maps (and their PNG bytes) for a given seed do not change.
import heapq
import random as pyrandom

OLD_STEPS = [(-1, 0, 1.0), (1, 0, 1.0), (0, -1, 1.0), (0, 1, 1.0),
             (-1, -1, 1.4142), (1, -1, 1.4142), (-1, 1, 1.4142), (1, 1, 1.4142)]


def arrival_reference(cost, seeds, gw, gh):
    arrival = [float("inf")] * (gw * gh)
    heap = []
    for i, t0 in seeds:
        arrival[i] = t0
        heap.append((t0, i))
    heapq.heapify(heap)
    while heap:
        t, i = heapq.heappop(heap)
        if t != arrival[i]:
            continue
        x, y = i % gw, i // gw
        ci = cost[i]
        for dx, dy, d in OLD_STEPS:
            nx, ny = x + dx, y + dy
            if 0 <= nx < gw and 0 <= ny < gh:
                j = ny * gw + nx
                cand = t + (ci + cost[j]) * 0.5 * d
                if cand < arrival[j]:
                    arrival[j] = cand
                    heapq.heappush(heap, (cand, j))
    return arrival


wallfx = load()
rnd = pyrandom.Random(7)
shapes = [(1, 1), (1, 7), (7, 1), (2, 2), (2, 9), (9, 2), (3, 5), (5, 3), (17, 9), (9, 17), (40, 23), (64, 64)]
same = True
for gw, gh in shapes:
    n = gw * gh
    corners = [0, gw - 1, n - gw, n - 1]
    for trial in range(6):
        kind = trial % 3
        if kind == 0:      # smooth random costs, like the real noise field
            cost = [0.12 + rnd.random() * 5 for _ in range(n)]
        elif kind == 1:    # every cost equal: ties everywhere
            cost = [1.0] * n
        else:              # a few distinct integers: ties and plateaus
            cost = [float(rnd.randrange(1, 4)) for _ in range(n)]
        seeds = [(rnd.randrange(n), float(rnd.randrange(0, 4) if kind else rnd.random() * 3))
                 for _ in range(rnd.randrange(1, 6))]
        seeds += [(c, 0.0) for c in corners[:trial % 5]]              # corners and edges
        if trial % 2:
            seeds += [(seeds[0][0], seeds[0][1] + 1.0), (seeds[0][0], seeds[0][1] - 0.5)]  # duplicates, both orders
        same &= wallfx._arrival(cost, seeds, gw, gh) == arrival_reference(cost, seeds, gw, gh)
check(same, "_arrival gives the same times as the plain grid: odd shapes, ties, duplicate and corner seeds")
check(wallfx._arrival([], [], 0, 0) == [] and wallfx._arrival([1.0, 2.0], [], 2, 1) == [float("inf")] * 2,
      "_arrival handles an empty grid and a grid with no seeds")
check(wallfx._arrival([1.0] * 12, [(5, 0.0)], 4, 3) == arrival_reference([1.0] * 12, [(5, 0.0)], 4, 3)
      and len(wallfx._arrival([1.0] * 20, [(0, 0.0)], 4, 3)) == 12,
      "_arrival returns one time per cell, extra cost entries are ignored")

check(wallfx.contagion_map(11).shape == (270, 480), "the contagion map keeps its 480x270 shape")
pairs = []
for seed in (3, 11, 12345):
    new_map = wallfx.contagion_map(seed)
    new_arrival = wallfx._arrival
    wallfx._arrival = arrival_reference
    try:
        old_map = wallfx.contagion_map(seed)
    finally:
        wallfx._arrival = new_arrival
    pairs.append(np.array_equal(new_map, old_map))
    if seed == 11:
        for name, m in (("new", new_map), ("old", old_map)):
            wallfx._write_pair(str(tmp / f"{name}.png"), str(tmp / f"{name}-smooth.png"), m)
check(all(pairs), "contagion maps for fixed seeds equal the plain-grid maps")
check(all((tmp / f"new{s}.png").read_bytes() == (tmp / f"old{s}.png").read_bytes() for s in ("", "-smooth")),
      "the PNG pair written for a fixed seed is byte for byte the same")

try:
    import cv2  # noqa: F401
except ImportError:
    print("skip: opencv not installed, outline maps not drawn")
else:
    wallfx = load()
    yy, xx = np.mgrid[0:360, 0:640]
    disc = ((xx - 320) ** 2 + (yy - 180) ** 2 < 90 ** 2).astype(np.uint8) * 255
    wallfx._cutout = lambda im: Image.fromarray(disc, "L").resize(im.size)
    hero = image(tmp / "walls" / "hero.png", (640, 360))
    maps = wallfx.outline(str(hero))
    check(maps is not None and all(Path(p).exists() for p in maps),
          "a clear character gets outline maps")
    f = np.asarray(Image.open(maps[0]), np.int32)
    line = np.asarray(Image.open(maps[1]), np.int32)
    check(abs(f[180, 410, 2] - 128) <= 8, "the signed distance is zero on the silhouette")
    check(f[180, 320, 1] > 200 and f[180, 410, 1] < 30, "depth grows from the outline to the centre")
    check(line[89, 320, 0] > 0 and line[180, 320, 0] == 0,
          "the pen parameter lives only near the outline")
    check(line[89, 320, 0] < line[271, 320, 0], "the pens start at the top and meet at the bottom")

    wallfx._cutout = lambda im: Image.new("L", im.size, 255)
    poster = image(tmp / "walls" / "poster.png", (640, 360), (200, 10, 10))
    check(wallfx.outline(str(poster)) is None, "a cut-out covering the whole picture is not a character")

shutil.rmtree(tmp, ignore_errors=True)
print(f"{failures} failure(s)")
sys.exit(1 if failures else 0)
