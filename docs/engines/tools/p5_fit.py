"""P5: fit the piston-engine torque model to real engines.

Model (engine_physics.verified.json, figures 0-2, Heywood 2.14 via Rose-Hulman ME410):
    T_peak = eta_b * eta_v * rho_i * Vd * Q_HV * (F/A) / (4*pi)        (4-stroke)
    eta_b  = C_fuel * (1 - CR^-(gamma-1))     Otto ideal (figure 16), gamma 1.4
    rho_i  = rho_amb * (p_i/p_amb) * (T_amb/T_i), compressor eta 0.70 (figure 93),
             intercooler effectiveness 0.70 (estimated, figure 90 gives no number)
Two free constants, C_SI and C_CI, fitted on the calibration rows only. Hold-out rows are
never used for fitting. Boosted rows have no sourced boost (P2b), so for them the script
reports the boost the model needs ("implied boost") instead of an error.

Run: python docs/engines/tools/p5_fit.py  (writes docs/engines/p5_fit.md)
"""
import json, math, os

ROOT = os.path.join(os.path.dirname(__file__), "..")
RES = os.path.join(ROOT, "research")
HOLDOUT = {"honda_k20c2_civic_2020", "bmw_b57d30_x3_30d", "toyota_g16e_gts_gr_yaris_2024",
           "rotax_916_is_160hp", "continental_avds_1790_2a", "scania_dc13_540", "rolls_royce_merlin_61",
           "lycoming_o360_a1a", "bmw_s65b40_m3_2008", "v92s2"}

RHO_AMB, T_AMB, GAMMA_AIR = 1.184, 298.15, 1.4          # 25 C, 1 atm
Q_HV = {"SI": 43.4e6, "CI": 42.6e6}                       # figures 50, 52
FA = {"SI": 1 / 14.7 / 0.9, "CI": 1 / 25}               # 45 + SI lambda 0.9 at full load (estimated); CI full-load A/F 25 (56)
ETA_C, ETA_IC = 0.70, 0.70                                # 93; intercooler estimated


def num(v):
    if isinstance(v, (int, float)): return float(v)
    if isinstance(v, str):
        try: return float(v.split(":")[0].split()[0])
        except ValueError: return None
    return None


def p2c():
    """Sourced boost (P2c, all 'partial': gauge vs absolute not stated) and the Austro fix."""
    d = json.load(open(os.path.join(RES, "boost_p2c.verified.json"), encoding="utf-8"))
    boost = {b["id"]: b["boost_bar_gauge"] for b in d["boost"] if b.get("boost_bar_gauge") is not None}
    # Austro AE300: 512 N.m is at the propeller after a 1.69:1 gearbox; ust-media gives 340 N.m at the
    # crankshaft. AE330's 550 N.m has no crank figure, so that row is dropped.
    return boost, {"austro_ae300_e4_168hp": 340}, {"austro_ae330_e4_180hp"}


def rows():
    BOOST, TFIX, DROP = p2c()
    out = []
    for f in ("road", "heavy"):
        for r in json.load(open(os.path.join(RES, f"real_engines_{f}.v3.verified.json"), encoding="utf-8")):
            if r.get("fuel") in ("electric", "jet") or r.get("class") in ("electric", "turbine"): continue
            if r.get("layout") in ("rotary", "opposed-piston"): continue   # different cycle geometry
            cr = num(r.get("compression_ratio"))
            vd = num(r.get("displacement_cc"))
            b, s, n = num(r.get("bore_mm")), num(r.get("stroke_mm")), num(r.get("cylinders"))
            if not vd and b and s and n: vd = math.pi / 4 * b * b * s * n / 1000
            t = num(r.get("torque_nm"))
            if not t and r.get("power_kw") and r.get("power_rpm"):
                t = r["power_kw"] * 1000 / (r["power_rpm"] * 2 * math.pi / 60)   # rated torque, exact
            if r["id"] in DROP: continue
            t = TFIX.get(r["id"], t)
            if not (cr and vd and t): continue
            kind = "CI" if r["fuel"] in ("diesel", "multifuel") else "SI"
            out.append(dict(id=r["id"], name=r["name"], kind=kind, cr=cr, vd=vd / 1e6, t=t,
                            asp=r.get("aspiration") or "NA", valves=num(r.get("valves_per_cyl")),
                            carb=r.get("fuel_delivery") == "carburettor",
                            ic=r.get("intercooler") is not False,   # unknown -> intercooled (estimated)
                            boost=BOOST.get(r["id"], num(r.get("boost_bar_gauge"))),
                            hold=r["id"] in HOLDOUT))
    # P2d: NA diesels with sourced compression (diesel_p2d.verified.json). Boosted P2d rows have no
    # usable boost basis yet, so only NA rows that were not rejected join the calibration.
    for r in json.load(open(os.path.join(RES, "diesel_p2d.verified.json"), encoding="utf-8"))["rows"]:
        if r.get("aspiration") != "NA" or r.get("verify", {}).get("status") == "rejected": continue
        if not (r.get("compression_ratio") and r.get("displacement_cc") and r.get("torque_nm")): continue
        out.append(dict(id=r["id"], name=r["name"], kind="CI", cr=r["compression_ratio"], vd=r["displacement_cc"] / 1e6,
                        t=r["torque_nm"], asp="NA", valves=num(r.get("valves_per_cyl")), carb=False,
                        ic=False, boost=None, hold=False))
    return out


def eta_v(r):
    ev = {2: 0.85, 3: 0.875, 4: 0.90, 5: 0.90}.get(r["valves"], 0.875)   # inside 0.80-0.90 (figure 33); split estimated
    return ev - (0.03 if r["carb"] else 0)                 # carb lower VE (figure 38); size estimated


def rho_i(r, boost):
    if r["asp"] == "NA" or not boost: return RHO_AMB
    pr = 1 + boost / 1.01325
    t2 = T_AMB * (1 + (pr ** ((GAMMA_AIR - 1) / GAMMA_AIR) - 1) / ETA_C)
    if r["ic"]: t2 -= ETA_IC * (t2 - T_AMB)
    return RHO_AMB * pr * T_AMB / t2


def torque(r, c, boost=None):
    eta_b = c[r["kind"]] * (1 - r["cr"] ** -(GAMMA_AIR - 1))
    return eta_b * eta_v(r) * rho_i(r, boost) * r["vd"] * Q_HV[r["kind"]] * FA[r["kind"]] / (4 * math.pi)


def implied_boost(r, c):
    lo, hi = 0.0, 6.0
    for _ in range(60):
        mid = (lo + hi) / 2
        if torque(r, c, mid) < r["t"]: lo = mid
        else: hi = mid
    return (lo + hi) / 2


def main():
    R = rows()
    cal_na = [r for r in R if not r["hold"] and r["asp"] == "NA"]
    c = {}
    for k in ("SI", "CI"):
        ks = [r for r in cal_na if r["kind"] == k]
        # Least squares in log space: the ratio real/model with C = 1, geometric mean.
        c[k] = math.exp(sum(math.log(r["t"] / torque(r, {k: 1.0})) for r in ks) / len(ks)) if ks else None
    L = ["# P5 fit: peak torque from the BMEP relation", "",
         "Generated by `docs/engines/tools/p5_fit.py`. Calibration = NA rows not in the hold-out set.", ""]
    for k in ("SI", "CI"):
        if c[k] is None: L.append(f"- C_{k}: no NA calibration rows"); continue
        best = c[k] * (1 - 12 ** -0.4)
        L.append(f"- C_{k} = {c[k]:.3f} (n = {sum(r['kind'] == k for r in cal_na)}); brake efficiency at CR 12: {best:.3f}")
    L += ["", "Sourced brake-efficiency ranges: SI best 0.36, diesel best 0.406, car diesel up to 0.43,",
          "truck up to 0.45 (figures 22-25). A fitted efficiency outside these is a model failure.", "",
          "| Set | Engine | Asp | CR | Real Nm | Model Nm | Error | Implied boost bar(g) |", "|---|---|---|---|---|---|---|---|"]
    for r in sorted(R, key=lambda r: (not r["hold"], r["asp"] != "NA", r["kind"], r["id"])):
        if c[r["kind"]] is None: continue
        if r["asp"] == "NA":
            m = torque(r, c); err = f"{(m / r['t'] - 1) * 100:+.0f} %"; ib = ""
        else:
            m = torque(r, c, r["boost"]) if r["boost"] else None
            err = f"{(m / r['t'] - 1) * 100:+.0f} %" if m else "needs boost"
            ib = f"{implied_boost(r, c):.2f}" + (f" (sourced {r['boost']:.2f})" if r["boost"] else "")
        L.append(f"| {'HOLD' if r['hold'] else 'cal'} | {r['name'][:46]} | {r['asp']} | {r['cr']:g} | {r['t']:.0f} | "
                 f"{(f'{m:.0f}' if m else '-')} | {err} | {ib} |")
    open(os.path.join(ROOT, "p5_fit.md"), "w", encoding="utf-8", newline="\n").write("\n".join(L) + "\n")
    print("\n".join(L))


if __name__ == "__main__":
    main()
