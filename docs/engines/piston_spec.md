# Piston motor type: the model (P5 → P5b implementation)

Implements `ACE.DefineMotorType("Piston", ...)` (contracts §2–4) in
`lua/ace/shared/mobility/motor_piston.lua`, loaded after `engine_spec.lua` and `engine_layout.lua`.
Peak torque is the formula fitted in `tools/p5_fit.py` (results `p5_fit.md`, `p5_findings.md`).
The Lua must reproduce `p5_fit.py`'s `torque()` exactly for the same inputs. Everything marked
*est.* is an estimate with no source yet; keep each as a named constant with that comment.

## Params

As the contracts §2 table, except Layout v1 has no `Wankel` (rotary geometry isn't modelled; the
model data exists for later). Defaults: I, 4 cyl, 86 × 86 mm, 4-stroke, Petrol, FuelGrade 95,
Compression 10, Valves 4, PortInjection, NA, Boost 0, Intercooler false, Aluminium, Liquid.
Cylinders Step 1; R odd only (round up). Boost 0–3 bar, Step 0.05; forced to 0 when NA.
Compression 5–24, Step 0.1.

## Torque

```
Vd    = π/4 · Bore² · Stroke · Cylinders            (m³)
CRe   = min(Compression, knock limit)                 petrol only, see below
eta_b = C · (1 − CRe^−0.4) · k_delivery               C_SI = 0.583, C_CI = 0.615 (p5_fit, 5 NA diesels)
eta_v = {2: 0.85, 3: 0.875, 4: 0.90, 5: 0.90}[Valves] − 0.03 if Carburettor
rho_i = 1.184 · PR · 298.15 / T_i                     PR = 1 + Boost/1.01325
T2    = 298.15 · (1 + (PR^0.2857 − 1) / 0.70);  T_i = T2 − 0.70·(T2 − 298.15) if Intercooler else T2
FA    = petrol 1/(14.7·0.9);  diesel/multifuel 1/25
QHV   = petrol 43.4e6, diesel/multifuel 42.6e6
T     = eta_b · eta_v · rho_i · Vd · QHV · FA / (4π)    4-stroke
```
- 2-stroke: divide by 2π instead of 4π, times scavenging 0.55 (*est.*).
- Supercharged: subtract drive torque `(eta_v·rho_i·Vd/2)·1005·(T2 − 298.15)/(2π·0.9)`
  (compressor work, figure 91; drive efficiency 0.9 *est.*). Turbo: no subtraction.
- k_delivery: petrol all 1.0; diesel Indirect 1.0 (no net torque loss in the P2d NA rows: less efficient but runs richer; its extra fuel use belongs in a consumption model), Direct 1.0, CommonRail 1.03 (*est.*);
  Multifuel × 0.95 (*est.*).
- Knock limit (petrol): max CR 87→11, 91→11.5, 95→12, 98→12.5, 100 and avgas→13, +1 with
  DirectInjection (figure 58), −1.0 per bar of boost (*est.*). Figure 64 is the cautious lower
  bound; these are raised so that no real engine in the P2 data is over its limit (J35 11.5 on
  regular with DI, S65 12 on 98, G16E 10.5 on 95 with DI at 1.81 bar). Above the limit the
  efficiency stays at the limit (the engine retards); list it in `Spec.notes`.

## Rpm, power, curve

- Rated mean piston speed (figures 67–78; data in p5_findings): petrol 4/5-valve 20 m/s, 2/3-valve
  16 m/s, diesel 12 m/s (*est.* split inside the sourced ranges). `limitrpm = Sp·60/(2·Stroke)`.
- Torque curve and the other rpm figures come from a **template stock ACE engine** per
  fuel × aspiration (Petrol NA / Petrol boosted / Diesel NA / Diesel boosted): copy its
  `torquecurve` and its idle/peakmin/peakmax/peaktq/peakpower rpm as fractions of its limitrpm.
  Pick the templates from `lua/ace/shared/engines/` and name them in the file header.
- `peakpower` = torque × curve value at peakpowerrpm × ω (kW), the same way ACE reads curves.
- `flywheelmass`: a regression on displacement fitted from the stock ACE engines (document the fit).
- `sound`, `pitch`, `enginetype`, `CoolingArea`: from the template; CoolingArea × Vd ratio.

## Mass (*est.*, fitted to P2 data in p5_findings)

`weight = base · Vd_L · (Vd_L / 5)^−0.15`, base at 5 L: Aluminium petrol 40, Aluminium diesel 37,
Iron petrol 65, Iron diesel 100 (kg/L). Turbo +3 %, Supercharged +6 %, Intercooler +2 % (*est.*).

## Caps

`Caps = { NmPerDispL = 290 }`: highest real figure in the data (G16E, 241 N·m/L) + 20 %.

## Tests

`tests/lua/ace_motor_piston_luajit_selftest.lua`: for these rows from `p5_fit.md`, Resolve's
torque matches p5_fit's model column within 1 % (use each row's real fuel grade and delivery; none hits the knock limit): S65B40 408, K20C2 199, G16E (1.81 bar) 389,
Rotax 916 (0.68 bar) 190, V-2-34 2281 (C_CI 0.615). Plus: more boost → more torque; Carburettor < Port;
supercharged < turbo at equal boost; knock limit stops gains above it; deterministic; ClampParams
range checks.

Test-row notes: p5_fit uses 0.875 for unknown valves, so the Rotax 916 row uses Valves 3. p5_fit
takes V-2-34's stated 38.8 L, while bore × stroke (150 × 180, one bank) gives 38.2 L, so that row
gets 2 % tolerance.
