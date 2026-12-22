# ACF Customs review

Sources: https://github.com/bouletmarc/ACF_CustomMod (README, file tree via the GitHub API, and the raw files cited below). Code-level claims come from fetched summaries, not line-by-line reads, so no line numbers are given; treat them as "verify before relying on." Nothing was copied. The repo has no LICENSE file and the README has no license section.

## 1. What it is and what players get

- A GMod addon that extends ACF (README, https://github.com/bouletmarc/ACF_CustomMod). It needs original ACF installed. 137 commits (GitHub page).
- Feature list from the README: engine maker and custom engines, CVT and airplane gearboxes, VTEC and performance chips, radiators, NOS bottles, custom textures, a customised ACF menu, and extra E2 functions and sounds.
- Engine catalogue: `lua/acf/shared/customs/enginecustom.lua` has 24 fixed `ACF_DefineEngine` entries in a "Custom Engines" category, grouped I4, I6, V6, V8, V12, V-twin. Each entry is a hand-set torque, idle, peak rpm band, limit rpm, flywheel mass, model and sound.
- Engine maker: `lua/entities/acf_engine_maker.lua` and `lua/acf/client/custommenu/enginemaker/engine_create_function.lua`. The player types torque, idle, peak min and max rpm, limit rpm, flywheel mass and weight, and picks a fuel and engine type (Petrol, Diesel, Wankel, Radial, Electric, Turbine, plus Pulsejet if an unofficial extra exists). The summary says there are no layout, cylinder, bore, stroke or displacement fields, and the only check is "no letters." Electric, turbine and pulsejet get fixed presets over the typed values.
- Save and load: `engine_save.lua` writes the raw comma-separated line to `acf/custom.engines/<name>.txt`. It does no validation and silently overwrites existing files. I found no load function.
- Other parts: chips (`lua/entities/acf_chips.lua`, VTEC mode with a kick rpm, torque add 10 to 1000, rpm add 100 to 3000), 24 CVT gearbox variants (`lua/acf/shared/customs/cvt-custom.lua`), a stool with in-place replacement (`lua/weapons/gmod_tool/stools/acfcustom.lua`), and a dupe fixer (`lua/acf/client/custommenu/dupefixer/acf_dupefixer_functions.lua`).
- Popularity (guess): instant gratification. Pick a number, get an engine. Wire inputs (TqAdd, MaxRpmAdd, DisableCut) and the replace-in-place tool are the other draws.

## 2. What it does that our plan misses or does worse

- **No real-physics or real-engine check.** Their stats are typed numbers. We have a source-checked benchmark. That is our advantage, but it also means ACF Customs will feel "free" and quick where we feel slow.
- **In-place replacement with links kept.** The stool swaps an engine for a compatible one (same model, same owner), reapplies welds and asks the user to relink (`acfcustom.lua`). Our plan has no equivalent. It should.
- **Wire API on custom engines.** TqAdd, MaxRpmAdd, LimitRpmAdd, FlywheelMass, Idle and DisableCut (`acf_engine_maker.lua`, README). Our contracts (`docs/engines/contracts.md`) say nothing about E2 access to custom engines. Players who wire engines will expect this.
- **Sound browser and in-menu help.** `engine_sound_browser.lua` and `helpmenu/help_page1..3.lua`. Our plan has a Sound field but no picker, and help only in the wiki.
- **Offline dupe fixer.** `acf_dupefixer_functions.lua` rewrites a whole AD2 save into a `_FIXED` file and reports what it changed. Our plan only fixes at paste time. An offline fixer is cheap insurance.
- **Chips and fuel-tank torque.** The README says linking a fuel tank adds 25% torque and the tank's weight. Our plan's FuelLink mapping ignores this effect. Decide whether to reproduce it; I would not.

## 3. What our plan does better

- Server-side clamping and caps (contracts §2, §4). ACF Customs' chip and maker paths trust the typed numbers; the chip code says "the server-side update doesn't re-check those ranges."
- Dupes store `Params` and re-resolve, so balance changes reach old dupes. ACF Customs stores raw stats (the maker's 15-slot line).
- Real-engine validation and sourced, bounded constants. Nothing in ACF Customs is checked against real engines.
- A bill-of-materials price and a points system. ACF Customs has no price at all for maker engines.
- Save files are validated and named, with rename, duplicate and delete planned. ACF Customs overwrites silently.
- Stock engines are kept identical (P1 dump). ACF Customs adds to the stock list rather than reworking it.

## 4. Where I think the plan is wrong or will feel worse

1. **Nothing visible for too long.** Wave 4 is the first player-facing menu (plan §9, §10). Eleven packages and two research packages run first. ACF Customs gives players value on day one. Ship a thin slice early: a fixed-layout piston engine with bore, stroke and cylinders, stock models, a simple $/kW price. Refine the rest later.
2. **The advanced editor is too big.** Contracts §2 lists about 18 inputs (layout, cylinders, bore, stroke, strokes, fuel, grade, compression, valves, delivery, aspiration, boost, intercooler, block, cooling, and more). Players who do not know what bore is will bounce. Ship presets ("start from a real engine," "small petrol I4") as the default path. Design mode helps but comes late.
3. **Stretched models will look wrong.** Plan §1 admits "extreme stretches look wrong." ACF Customs ships separate models per count, and players see the difference first. Ship per-count models for the common set (I3 to I8, V6 to V12, flat-4 and flat-6) and stretch only as a labelled fallback.
4. **The realism promise conflicts with the caps.** A real small engine can fail the caps (`KWPerKg`, `NmPerDispL`), so "recreate a real engine and get believable numbers" will break for the exact engines players want. The plan shows "realistic and in-game" figures, which is honest but will read as "nerfed." Be upfront about this in the menu.
5. **The compat stand-in model is a visible downgrade.** A pasted ACF Customs V8 becomes a generic V8 with the wrong look and capped power. Players will call it a nerf. Say so in the chat notice, and say which engine it became.
6. **Permission problem in P11.** Plan §10 has Haiku "extract every engine id with its stats" from the ACF Customs clone into `acf_customs_tables.lua`. That is copying a no-license repo's data table. Stats are facts, but the table is their compiled work. Ask the user before doing this, or measure the dupe ids ourselves.
7. **Speculative `Thrust` path.** Contracts §3 and plan §6 build a `Thrust` output and a stub before any addon needs it. This is YAGNI. Add it when a pulsejet exists.
8. **Process weight.** Two agents per research row, verifier passes and objections for a feature set that has no playtest yet. Keep the verification for numbers that set caps or prices, and drop it for menu copy.

## 5. Ideas to steal, ranked by value to players

1. Day-one playable engine: a visible result early, with presets (section 4.2).
2. In-place replacement that keeps welds and links (stool `acfcustom.lua`), with a relink notice.
3. E2 and wire inputs on custom engines (TqAdd-style, DisableCut-style), read through the same clamps.
4. A sound browser in the editor (`engine_sound_browser.lua`).
5. Offline dupe fixer with a `_FIXED` output and a change report (`acf_dupefixer_functions.lua`).
6. In-menu help pages instead of wiki only (`helpmenu/`).
7. A switchable power mode with a threshold, VTEC-style (`acf_chips.lua`), as an advanced-editor option with a price, not a separate chip.
8. Radiator health reducing torque (already in ACF Customs; ACE may have a version already, check first).

## 6. Dupe format: what compatibility section 4 gets wrong or misses

- **Names do not match stats.** `enginecustom.lua` ids disagree with their names: `6.6-I6` is named 5.9 L, `6.3-I62` is named 4.0 L, and `1.2-I2R2` is named V-twin with an I2 prefix. Plan §4 maps by "layout and displacement," which means parsing the name. Map from the stats table, not the name.
- **Compat table needs more than layout, cylinders and displacement.** `acf_engine_custom` dupes save only Pos, Angle and Id (`acf_engine_custom.lua`). ACE must also get model, sound, fuel, weight and flywheel from its own table, or the spawned entity will not match. A missing id falls back to a default V8 silently (same file). ACE should fall back explicitly and notify.
- **Maker field list is incomplete.** Plan §4 lists 13 fields. The maker's stored mod table has 15 slots (`enginemaker.lua`), and the summary of the maker entity says Mod14 and Mod15 are not in the registered duplicator list (`acf_engine_maker.lua`). Plan §4 misses istrans and the flywheel override. Verify the registration before relying on it.
- **Fixer-rewritten ids.** The fixer shortens gearbox suffixes, converts air gearboxes to six-speed straight variants with fixed Gear0 to Gear6, and accepts older spellings (`acf_dupefixer_functions.lua`). Dupes may hold pre-fix or post-fix ids. The gearbox table must accept both.
- **Wire-input state is saved.** The fixer strips torque-add, rpm-add, flywheel, override, idle and disable-cutoff inputs from custom engines. So they are in the dupe. Plan §4 does not mention them. Decide whether to restore them.
- **Chips are dropped silently.** Plan §4 skips `acf_chips` with a notice. Chip settings (chip type, torque, rpm, kick rpm) are saved fields. Say which chip stats are lost.
- **Reload bug in the maker's last-engine file.** The reload skips two indices (`engine_save.lua` summary). Parse dupes tolerantly and do not index by position alone.

## Verification list

- Maker registration (15 slots, Mod14/15): read `lua/entities/acf_engine_maker.lua` and `lua/acf/shared/customs/enginemaker.lua` directly.
- Chip standard-mode RPM output may be nil (summary of `acf_chips.lua`): verify before reporting it as a bug.
- Electric and turbine "no fuel" README claim versus the fuel-link flag: confirm in `acf_engine_custom.lua`.
