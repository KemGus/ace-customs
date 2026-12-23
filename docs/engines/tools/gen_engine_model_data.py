#!/usr/bin/env python3
"""Generate lua/ace/shared/mobility/engine_model_data.lua for ACE.EngineModel.Resolve.

Input : docs/engines/research/model_inventory.json (P3: hulls read from the .mdl headers, inches)
        and the engine definitions of ACE and ACF-Extra (for displacement, stroke, bore).
        ACF-Extra engines count only for the models ACE has adopted into models/ace/engines/;
        they extend coverage to the layouts and cylinder counts ACE has no models of its own for.
Output: one row per ACE piston/radial/Wankel model that exists under models/, plus the crank axis
        per layout, worked out from the hulls.

Rules:
- Only engines of addon "ACE" whose .mdl exists under <repo>/models are used.
- A model belongs to the (layout, cylinders) most of its engines have (ties: the number in the
  file name). Engines disagreeing with that are ignored for that model.
- Reference bore and stroke per model are the medians over its engines. Each engine gives
  bore and stroke in mm: from its definition's `displacement` (L), `cylinders` and `stroke` (m)
  or `bore` (m) when written there. When the definition gives neither, bore = stroke is assumed:
  bore = (4 * Vd / (pi * n)) ^ (1/3). With no `displacement` field the litres are read from the
  id ("5.7-V8", "0.8L-I2", "900cc-R"). Wankel n is the rotor count (from the model name).
- Reference displacement per model (Vd, litres): the median `displacement` of the engines that
  use that model (same rule for the litres as above). ACE.EngineModel.Scale sizes a custom engine
  by (its Vd / this Vd) ^ (1/3).
- Crank axis per layout: the hull axis whose extent, relative to the mean of the other two axes
  (a size proxy), grows most with the cylinder count across the models of that layout. Layouts
  with a single cylinder count (radial) have no crank axis (uniform scaling).
- Size class: models of one layout whose width and height (the two non-crank hull extents) agree
  within 5 % are one physical block size with different cylinder counts (v4s, v8s, v12s ...).
  They share one reference bore and stroke, the median over the class, so that a V4 and a V8 of
  the same bore are drawn at the same width and height. Layouts without a crank axis (radial)
  keep one class per model.

Re-run from anywhere:  python docs/engines/tools/gen_engine_model_data.py
"""
import json
import math
import os
import re
import statistics
import struct
from collections import Counter, defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
INVENTORY = os.path.join(REPO, "docs", "engines", "research", "model_inventory.json")
OUT = os.path.join(REPO, "lua", "ace", "shared", "mobility", "engine_model_data.lua")
AXES = "xyz"


def read_header_hull(path):
    """Hull min/max from the .mdl header (little-endian floats at 104 and 116, inches)."""
    with open(path, "rb") as f:
        head = f.read(128)
    return struct.unpack_from("<3f", head, 104), struct.unpack_from("<3f", head, 116)


EXTRA_ROOT = "E:/GMODDS/research/extra"


def addon_root(engine):
    return EXTRA_ROOT if engine.get("addon") == "ACF-Extra" else REPO


def definition_fields(engine):
    """displacement (L), stroke (m), bore (m), cylinders written in the engine's definition block."""
    path = os.path.join(addon_root(engine), engine["file"])
    with open(path, encoding="utf-8", errors="replace") as f:
        lines = f.read().splitlines()
    out = {}
    for line in lines[engine["line"]:]:  # engine["line"] is 1-based: this starts after the call
        if "DefineEngine" in line:
            break
        m = re.match(r"\s*(displacement|stroke|bore|cylinders)\s*=\s*([0-9.]+)", line)
        if m:
            out[m.group(1)] = float(m.group(2))
    return out


def id_litres(engine_id):
    m = re.match(r"([0-9.]+)\s*(cc|L)?", engine_id)
    if not m:
        # ACF-Extra ids put the litres after the layout letters: B8-3.8, R3-1.2, I12-13.0.
        m = re.search(r"-([0-9.]+)\s*(cc|L)?", engine_id)
    if not m:
        return None
    v = float(m.group(1))
    return v / 1000 if m.group(2) == "cc" else v


def name_litres(name):
    """Litres written out in the engine name: "B8 3.8L Flat 8 Petrol", "13.0L I12"."""
    if not name:
        return None
    m = re.search(r"([0-9.]+)\s*L", name)
    if m:
        return float(m.group(1))
    m = re.search(r"([0-9.]+)\s*cc", name)
    return float(m.group(1)) / 1000 if m else None


def litres_of(engine):
    return definition_fields(engine).get("displacement") or name_litres(engine.get("name")) or id_litres(engine["id"])


def model_class(engine):
    """(layout, cylinders) for an engine; Wankel cylinders are rotors read from the model name."""
    layout, cyl = engine["layout"], engine["cylinders"]
    if layout == "Wankel":
        m = re.search(r"wankel_(\d+)", engine["model"])
        cyl = int(m.group(1)) if m else None
    if layout is None or cyl is None:
        return None
    return layout, cyl


def file_digits(model):
    m = re.search(r"(\d+)", os.path.basename(model))
    return int(m.group(1)) if m else None


def displacement_l(engine):
    """Displacement in litres: the definition's `displacement`, else the name, else the id."""
    return litres_of(engine)


def bore_stroke_mm(engine, cyl):
    f = definition_fields(engine)
    vd = litres_of(engine)
    if not vd:
        return None
    n = f.get("cylinders", cyl)
    stroke, bore = f.get("stroke"), f.get("bore")
    if bore and not stroke:
        stroke = 4 * vd * 1e-3 / (math.pi * bore ** 2 * n)
    elif stroke and not bore:
        bore = math.sqrt(4 * vd * 1e-3 / (math.pi * stroke * n))
    elif not bore and not stroke:
        bore = stroke = (4 * vd * 1e-3 / (math.pi * n)) ** (1 / 3)
    return bore * 1000, stroke * 1000


def crank_axes(rows):
    """Layout -> crank axis, or None when it cannot be told (one cylinder count only)."""
    by_layout = defaultdict(list)
    for r in rows:
        by_layout[r["layout"]].append(r)
    result = {}
    for layout, rs in by_layout.items():
        # Radials never grow a crank axis: the cylinders wrap the shaft, so more of them means
        # a wider disk, not a longer engine. They scale uniformly and pick the model of the
        # nearest cylinder count instead of stretching one.
        if layout == "R" or len({r["cyl"] for r in rs}) < 2:
            result[layout] = None
            continue
        best, best_slope = None, -1e9
        for a in range(3):
            xs, ys = [], []
            for r in rs:
                ext = [r["max"][i] - r["min"][i] for i in range(3)]
                others = [ext[i] for i in range(3) if i != a]
                xs.append(r["cyl"])
                ys.append(ext[a] / (sum(others) / 2))
            mx, my = statistics.mean(xs), statistics.mean(ys)
            slope = sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / sum((x - mx) ** 2 for x in xs) / my
            if slope > best_slope:
                best, best_slope = AXES[a], slope
        result[layout] = best
    return result


def size_classes(rows, axes):
    """Replace each row's bore and stroke by the median of its size class (see module doc)."""
    by_layout = defaultdict(list)
    for r in rows:
        by_layout[r["layout"]].append(r)
    for layout, rs in by_layout.items():
        crank = axes[layout]
        if not crank:
            continue
        def cross(r):
            ext = [r["max"][i] - r["min"][i] for i in range(3) if AXES[i] != crank]
            return tuple(sorted(ext))
        classes = []
        for r in sorted(rs, key=cross):
            c = cross(r)
            for cl in classes:
                if all(abs(a - b) <= 0.05 * b for a, b in zip(c, cross(cl[0]))):
                    cl.append(r)
                    break
            else:
                classes.append([r])
        for cl in classes:
            bore = statistics.median(r["bore"] for r in cl)
            stroke = statistics.median(r["stroke"] for r in cl)
            for r in cl:
                r["bore"], r["stroke"] = bore, stroke


def main():
    inv = json.load(open(INVENTORY, encoding="utf-8"))

    # Layouts the piston motor type can express. ACF-Extra also covers VR and X engines and
    # pulsejets; those models sit in models/ace/engines/ unused until a motor type wants them.
    supported = {"I", "V", "B", "W", "R", "Wankel"}

    def adopted_path(mp):
        """The in-tree path of an adopted ACF-Extra model, or None when ACE does not ship it."""
        base = os.path.basename(mp)
        cand = "models/ace/engines/" + base
        return cand if os.path.isfile(os.path.join(REPO, cand)) else None

    by_model = defaultdict(list)
    for e in inv["engines"]:
        if not e["model_exists"] or not e["hull_min"]:
            continue
        mp = e["model_path_norm"]
        if e["addon"] == "ACF-Extra":
            mp = adopted_path(mp)
            if mp is None:
                continue
        elif e["addon"] != "ACE":
            continue
        if not os.path.isfile(os.path.join(REPO, mp)):
            continue
        cls = model_class(e)
        if cls is None or cls[0] not in supported:
            continue
        by_model[mp].append(e)

    rows = []
    for mp, engines in sorted(by_model.items()):
        votes = Counter(model_class(e) for e in engines)
        top = votes.most_common()
        want = file_digits(mp)
        cands = [c for c, n in top if n == top[0][1]]
        cls = next((c for c in cands if c[1] == want), cands[0])
        group = [e for e in engines if model_class(e) == cls]
        pairs = [p for p in (bore_stroke_mm(e, cls[1]) for e in group) if p]
        if not pairs:
            continue
        hmin, hmax = group[0]["hull_min"], group[0]["hull_max"]
        # Cross-check the inventory against the header of the file in this tree.
        hm, hx = read_header_hull(os.path.join(REPO, mp))
        assert all(abs(a - b) < 0.01 for a, b in zip(list(hm) + list(hx), list(hmin) + list(hmax))), mp
        rows.append({
            "layout": cls[0], "cyl": cls[1], "model": mp, "min": hmin, "max": hmax,
            "bore": statistics.median(p[0] for p in pairs),
            "stroke": statistics.median(p[1] for p in pairs),
            "vd": statistics.median(v for v in (displacement_l(e) for e in group) if v),
            "n": len(pairs),
        })
    rows.sort(key=lambda r: (r["layout"], r["cyl"], r["bore"], r["model"]))
    axes = crank_axes(rows)
    size_classes(rows, axes)

    def vec(v):
        return "{ " + ", ".join(f"{x:.4f}".rstrip("0").rstrip(".") for x in v) + " }"

    L = []
    L.append("-- GENERATED by docs/engines/tools/gen_engine_model_data.py - do not edit by hand.")
    L.append("-- Source: docs/engines/research/model_inventory.json (hulls read from the .mdl headers, in")
    L.append("-- inches = source units) and the ACE engine definitions. Only ACE models that exist under")
    L.append("-- models/ are listed.")
    L.append("--")
    L.append("-- Bore and Stroke are the reference size of each model in mm: the median over the engines")
    L.append("-- of its size class (same width and height, any cylinder count), from the definitions'")
    L.append("-- displacement and cylinders (stroke or bore where the")
    L.append("-- definition gives one). Where it gives neither, bore = stroke is ASSUMED:")
    L.append("--   bore = (4 * Vd / (pi * Cylinders)) ^ (1/3).")
    L.append("-- Vd is the median displacement in litres of the engines that use the model (the size the")
    L.append("-- model is drawn at, ACE.EngineModel.Scale).")
    L.append("-- Wankel Cylinders is the rotor count. Crank is the hull axis that grows with cylinder count")
    L.append("-- within a layout (worked out from the hulls); false for radials (one count only).")
    L.append("")
    L.append("ACE = ACE or {}")
    L.append("ACE.EngineModel = ACE.EngineModel or {}")
    L.append("")
    L.append("ACE.EngineModel.Crank = {")
    for layout in sorted(axes):
        L.append(f'\t{layout} = {json.dumps(axes[layout]) if axes[layout] else "false"},')
    L.append("}")
    L.append("")
    L.append("ACE.EngineModel.Models = {")
    for r in rows:
        L.append(
            f'\t{{ Layout = "{r["layout"]}", Cylinders = {r["cyl"]}, Model = "{r["model"]}", '
            f'Mins = {vec(r["min"])}, Maxs = {vec(r["max"])}, Bore = {r["bore"]:.1f}, Stroke = {r["stroke"]:.1f}, Vd = {r["vd"]:.3f} }},'
        )
    L.append("}")
    L.append("")
    with open(OUT, "w", encoding="utf-8", newline="\r\n") as fh:
        fh.write("\n".join(L))
    print(f"wrote {OUT}: {len(rows)} models, crank axes {axes}")


if __name__ == "__main__":
    main()
