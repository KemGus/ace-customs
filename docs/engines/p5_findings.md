# P5 first fit: what the real-engine data says

Data: `research/real_engines_*.v2.verified.json` (confirmed and partial rows whose core figures
were confirmed). Hold-out rows (only the orchestrator runs them): K20C2, B57, G16E, Rotax 916,
AVDS-1790, Scania DC13, Merlin 61, O-360, S65, V-92S2. Design era per row is *estimated* (not
sourced) and still needs a source column.

Peak BMEP = 4π·T/Vd (4-stroke). Aircraft rows: rated torque = P/ω at rated rpm (exact).

| Group | Fit | Calibration | Hold-out |
|---|---|---|---|
| Petrol, NA | 9.5 bar (1940) → 13.6 bar (2020), linear in era | within ±8 % | +16, +4, +4 % |
| Diesel, turbo, road/truck | ≈ 26–28 bar (2010s) | within ±12 % | +3, −13 % |
| Diesel, turbo, tank | breaks the era line | MB 873 −2 % | AVDS-1790 −45 %, V-92S2 +60 % |
| Petrol, boosted | 15 → 20 bar | ±28 % | −33 … +11 % |

Rated mean piston speed: petrol car 14–23 m/s, diesel car/truck 10.7–12 m/s, tank diesel ≈ 12,
aero 10–15 m/s.

Dry mass per litre: aluminium aero/tank (Merlin, R-2800, V-92, Meteor) 27–31 kg/L, Coyote 40,
iron truck diesels 84–93, AVDS-1790 72, HL230 52, small Rotax 42–64 (includes gearbox).

## Conclusions

1. Three fixed numbers per fuel can't fit real engines. The spread is explained by **technology
   level** (era), **boost pressure** (a design choice, ±30 % scatter otherwise) and **block
   material** (2–3× in mass).
2. With an era input, NA petrol engines from 1942 to 2024 fit within about ±16 % on rows the
   fit never saw.
3. Tank diesels need era as *design lineage* (V-92 is a 1939 V-2 descendant) and more vintage
   diesel rows (V-2, early AVDS, Detroit 8V71, Cummins VT-903).
4. Boosted engines need their boost pressure in the data to be tested properly; that ties to P14.

## Second fit: physics, no era (2026-10-17)

`tools/p5_fit.py` → `p5_fit.md`. Peak torque from T = η_b·η_v·ρ_i·Vd·Q_HV·(F/A)/4π with the
sourced constants in `research/engine_physics.verified.json`. Two fitted constants, both on NA
calibration rows only:

- C_SI = 0.583 → brake efficiency 0.367 at CR 12 (sourced SI best 0.36: at the edge).
- C_CI = 0.582 → 0.39 at CR 16 (sourced diesel best 0.406). Fitted on one row (V-2-34).

Results:
1. **NA petrol works.** Hold-out: S65 +2 %, K20C2 +6 %, O-360 +12 %. Calibration within ±14 %
   (Meteor +14, Coyote −10). No era input.
2. **Merlin 61 at its sourced boost: +7 %.** The only boosted row with a sourced boost.
3. **Boosted rows can't be scored yet**: P2b found no sourced boost. The boost the model needs
   is plausible for petrol turbos (0.4–1.8 bar g) and tank diesels (AVDS 0.6, V-92 1.1), but
   high for modern road/truck diesels (3–4.7 bar g), so C_CI from one 1939 engine is probably
   low. Needs sourced boost figures and a modern NA diesel row.
4. **Data issue:** Austro AE300/AE330 torque (512/550 N·m, 32 bar BMEP) is likely at the
   propeller, after the gearbox. Exclude until checked.
5. Estimated, not sourced: SI λ 0.9 at full load, η_v split 0.90 (4-valve) / 0.85 (2-valve),
   carburettor −0.03, intercooler effectiveness 0.70, unknown intercooler = present.

### With P2c boost figures

Sourced boost (all P2c *partial*: no source says gauge or absolute) on hold-out rows:
Rotax 916 −2 % (0.68 bar), G16E −0 % (1.81 bar), Merlin 61 +7 % (1.03 bar). Calibration:
LSA +12 % at 0.62 bar (supercharger drive power, figure 94, is not modelled yet, which would
lower it); B58 +45 % at "1.8 bar" from an enthusiast site, which only fits if that figure is
absolute (0.8 bar g; the model needs 0.81). Austro AE300 now uses its 340 N·m crank torque
(ust-media); AE330 dropped. The diesel constant is still from one row: the NA diesels P2c found
have no sourced compression ratio.
