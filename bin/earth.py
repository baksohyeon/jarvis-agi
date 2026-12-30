#!/bin/sh
"exec" "/bin/sh" "-c" 'exec "$HOME/.local/share/jarvis-tts/bin/python" "$0" "$@"' "$0" "$@"
import json, math, os, subprocess, sys
import numpy as np
sys.dont_write_bytecode = True
import manifest
STEP = .1


def get(name):
    path = os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "map", name)
    entry = manifest.read()["files"][name]
    if not os.path.exists(path) or manifest.digest(path) != entry["sha256"]:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        subprocess.run(["curl", "-fsSL", "--retry", "3", "--max-time", "600", "-o", path + ".part", entry["url"]], check=True)
        if manifest.digest(path + ".part") != entry["sha256"]:
            sys.exit("%s: the download does not match manifest.json" % name)
        os.rename(path + ".part", path)
    with open(path, encoding="utf-8") as f:
        return json.load(f)["features"]


def land():
    lat = np.arange(-90 + STEP / 2, 90, STEP)
    flips = np.zeros((len(lat), int(360 / STEP) + 1), np.int32)
    for f in get("ne_50m_land.geojson"):
        shapes = f["geometry"]["coordinates"]
        for shape in shapes if f["geometry"]["type"] == "MultiPolygon" else [shapes]:
            for ring in shape:
                for (x1, y1), (x2, y2) in zip(ring, ring[1:]):
                    rows = np.nonzero((lat >= min(y1, y2)) & (lat < max(y1, y2)))[0]
                    if len(rows):
                        x = x1 + (lat[rows] - y1) / (y2 - y1) * (x2 - x1)
                        np.add.at(flips, (rows, np.clip(((x + 180) / STEP).astype(int), 0, flips.shape[1] - 1)), 1)
    return np.cumsum(flips, axis=1) % 2 == 1


def at(lat, lon):
    a, o = np.radians(lat), np.radians(lon)
    return np.stack([np.cos(a) * np.sin(o), np.sin(a), np.cos(a) * np.cos(o)], -1)


if __name__ == "__main__":
    n = 420000
    i = np.arange(n) + .5
    lat, lon = np.degrees(np.arcsin(1 - 2 * i / n)), (i * 137.50776405) % 360 - 180
    on = land()[((lat + 90) / STEP).astype(int).clip(0, int(180 / STEP) - 1), ((lon + 180) / STEP).astype(int)]
    ground = at(lat[on], lon[on])
    towns = [(f["geometry"]["coordinates"], max(0, f["properties"].get("pop_max") or 0)) for f in get("ne_10m_populated_places_simple.geojson")]
    rng, lights = np.random.default_rng(1), []
    for (x, y), people in towns:
        k = int(1 + (people / 90000) ** .72)
        spread = .05 + .1 * math.log10(1 + people / 1e5)
        lights.append(at(y + rng.normal(0, spread, k), x + rng.normal(0, spread, k) / max(.2, math.cos(math.radians(y)))))
    lights = np.concatenate(lights)
    with open(sys.argv[1], "wb") as f:
        f.write(np.array([len(ground), len(lights)], np.int32).tobytes() + ground.astype(np.float32).tobytes() + lights.astype(np.float32).tobytes())
    print(len(ground), "points of land,", len(lights), "lights")
