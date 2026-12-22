-- Checks the Piston motor type (lua/ace/shared/mobility/motor_piston.lua) against docs/engines/piston_spec.md:
-- torque matches the model in docs/engines/tools/p5_fit.py for real engines, the technologies move torque
-- the right way, the knock limit holds, results are deterministic and ClampParams keeps inputs in range.
local root = assert(arg[1], "usage: ace_motor_piston_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_spec.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_layout.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_piston.lua"))()

local Piston = assert(ACE.MotorTypes.Piston, "Piston motor type not registered")
assert(Piston.Output == "Shaft")
assert(Piston.Caps and Piston.Caps.NmPerDispL == 290, "NmPerDispL cap must be 290")

local function resolve(Params)
	Params.Type = "Piston"
	return ACE.EngineSpec.Resolve(nil, Params)
end

local function near(A, B, Tol) return math.abs(A / B - 1) <= Tol end

-- p5_fit.py torque() for each row (python, C_SI 0.583, C_CI 0.615 as rounded in the Lua, the row's own inputs).
local Rows = {
	{ "S65B40", 408.5083, 0.01, { Layout = "V", Cylinders = 8, Bore = 92, Stroke = 75.2, Compression = 12, Valves = 4,
		FuelGrade = 98, Delivery = "PortInjection" } },
	{ "K20C2", 198.7397, 0.01, { Layout = "I", Cylinders = 4, Bore = 86, Stroke = 85.9, Compression = 10.8, Valves = 4,
		FuelGrade = 87, Delivery = "PortInjection" } },
	{ "G16E", 388.9821, 0.01, { Layout = "I", Cylinders = 3, Bore = 87.5, Stroke = 89.7, Compression = 10.5, Valves = 4,
		FuelGrade = 95, Delivery = "DirectInjection", Aspiration = "Turbo", Boost = 1.81, Intercooler = true } },
	{ "Rotax 916", 189.8391, 0.01, { Layout = "B", Cylinders = 4, Bore = 84, Stroke = 61, Compression = 8.2, Valves = 3,
		FuelGrade = 95, Delivery = "PortInjection", Aspiration = "Turbo", Boost = 0.68, Intercooler = true } },
	-- p5_fit takes 38.8 L; bore x stroke x 12 gives 38.2 L.
	{ "V-2-34", 2280.8, 0.02, { Layout = "V", Cylinders = 12, Bore = 150, Stroke = 180, Compression = 15, Valves = 4,
		Fuel = "Diesel", Delivery = "Direct" } },
}
for _, Row in ipairs(Rows) do
	local Spec = resolve(Row[4])
	assert(near(Spec.real.torque, Row[2], Row[3]), Row[1] .. ": torque " .. Spec.real.torque .. " vs p5_fit " .. Row[2])
	assert(not Spec.capped, Row[1] .. ": no cap should apply")
	for _, N in ipairs(Spec.notes) do assert(not N:find("knock"), Row[1] .. ": hit the knock limit: " .. N) end
end

-- A stock-style Spec comes out whole.
local S = resolve({ Layout = "V", Cylinders = 8, Bore = 101.6, Stroke = 92 })
for _, F in ipairs({ "name", "model", "weight", "torque", "peakpower", "peakpowerrpm", "peaktqrpm", "idlerpm", "peakminrpm",
	"peakmaxrpm", "limitrpm", "flywheelmass", "fuel", "enginetype", "sound", "CoolingArea", "motorvolume", "displacement" }) do
	assert(S[F] ~= nil, "Spec." .. F .. " missing")
end
assert(#S.torquecurve == 13 and S.torquecurve[9] > 0, "torquecurve must have 13 points")
assert(S.enginetype == "V8" and S.motortype == "Piston" and S.output == "Shaft" and S.params.Type == "Piston")
assert(S.idlerpm < S.peakminrpm and S.peakminrpm <= S.peakpowerrpm and S.peakpowerrpm <= S.peakmaxrpm and S.peakmaxrpm <= S.limitrpm, "rpm figures out of order")
assert(S.peakpower > 0 and near(S.peakpower, S.torque * S.peakpowerrpm / 9548.8, 0.3), "peak power is not near torque x rpm")
assert(S.parts and S.parts[1].Model and S.hull, "parts and hull missing")
assert(near(S.displacement, math.pi / 4 * 101.6 ^ 2 * 92 * 8 / 1e6, 1e-9))

-- Piston speed sets the limit: 4-valve petrol 20 m/s, 2-valve 16 m/s, diesel 12 m/s.
local function limit(P) return resolve(P).limitrpm end
assert(near(limit({ Stroke = 80 }), 20 * 60 / 0.16, 0.001))
assert(near(limit({ Stroke = 80, Valves = 2 }), 16 * 60 / 0.16, 0.001))
assert(near(limit({ Stroke = 80, Fuel = "Diesel", Delivery = "Direct" }), 12 * 60 / 0.16, 0.001))

-- More boost -> more torque; Carburettor < Port; supercharged < turbo at the same boost.
local Base = { Layout = "I", Cylinders = 4, Aspiration = "Turbo", Intercooler = true, Compression = 9 }
local function with(Extra)
	local P = {}
	for K, V in pairs(Base) do P[K] = V end
	for K, V in pairs(Extra) do P[K] = V end
	return resolve(P).real.torque
end
assert(with({ Boost = 0.5 }) < with({ Boost = 1.0 }) and with({ Boost = 1.0 }) < with({ Boost = 1.5 }), "more boost must give more torque")
assert(with({ Boost = 0.8, Intercooler = false }) < with({ Boost = 0.8 }), "an intercooler must add torque")
assert(with({ Delivery = "Carburettor", Aspiration = "NA" }) < with({ Delivery = "PortInjection", Aspiration = "NA" }), "carburettor must be below port injection")
assert(with({ Aspiration = "Supercharged", Boost = 1 }) < with({ Aspiration = "Turbo", Boost = 1 }), "supercharged must be below turbo at equal boost")
assert(with({ Aspiration = "NA", Boost = 2 }) == with({ Aspiration = "NA", Boost = 0 }), "boost must be ignored when NA")
assert(with({ Strokes = 2, Aspiration = "NA" }) < 2 * with({ Strokes = 4, Aspiration = "NA" }), "a 2-stroke fires every revolution but scavenges badly")

-- Diesel fuel systems and fuel types.
local function diesel(Delivery, Fuel)
	local P = { Layout = "I", Cylinders = 6, Bore = 120, Stroke = 140, Compression = 17, Aspiration = "Turbo", Boost = 1,
		Intercooler = true, Fuel = Fuel or "Diesel", Delivery = Delivery }
	return resolve(P).real.torque
end
assert(diesel("Indirect") == diesel("Direct") and diesel("Direct") < diesel("CommonRail"), "indirect = direct < common rail")
assert(diesel("Direct", "Multifuel") < diesel("Direct"), "multifuel must be below diesel")
-- A delivery from the wrong fuel is replaced, not an error: ClampParams does it (Field.Limits), and Resolve
-- still does it, with a note, for Params that didn't come through ClampParams.
local Wrong = resolve({ Fuel = "Petrol", Delivery = "CommonRail" })
assert(Wrong.params.Delivery == "PortInjection" and Wrong.torque == resolve({ Fuel = "Petrol" }).torque, "a wrong delivery must be replaced")
local Raw = ACE.EngineSpec.ClampParams({ Type = "Piston" })
Raw.Delivery = "CommonRail"
assert(#ACE.MotorTypes.Piston.Resolve(Raw).notes > 0, "a wrong delivery must be noted")

-- Knock limit: compression above it gives no more torque; the note says so; direct injection and boost move it.
local function petrol(Extra)
	local P = { Layout = "I", Cylinders = 4, FuelGrade = 91, Compression = 11.5 }
	for K, V in pairs(Extra) do P[K] = V end
	return resolve(P)
end
local At, Above, Way = petrol({}), petrol({ Compression = 14 }), petrol({ Compression = 20 })
assert(near(At.real.torque, Above.real.torque, 1e-9), "grade 91 allows 11.5: that is the limit")
assert(petrol({ Compression = 10 }).real.torque < At.real.torque, "compression below the limit adds torque")
assert(near(Above.real.torque, Way.real.torque, 1e-9), "compression above the knock limit must stop adding torque")
local Noted = false
for _, N in ipairs(Way.notes) do if N:find("knock") then Noted = true end end
assert(Noted, "the knock limit must be listed in notes")
assert(petrol({ Compression = 14, FuelGrade = 100 }).real.torque > Above.real.torque, "higher octane must raise the limit")
assert(petrol({ Compression = 14, Delivery = "DirectInjection" }).real.torque > Above.real.torque, "direct injection must raise the limit")
assert(petrol({ Compression = 14, Aspiration = "Turbo", Boost = 0.0 }).real.torque == Above.real.torque, "no boost, no limit change")
-- Diesel never knocks.
for _, N in ipairs(resolve({ Fuel = "Diesel", Delivery = "Direct", Compression = 24 }).notes) do assert(not N:find("knock")) end

-- Block, mass.
local Alu = resolve({ Cylinders = 6, Bore = 90, Stroke = 90 })
local Iron = resolve({ Cylinders = 6, Bore = 90, Stroke = 90, Block = "Iron" })
assert(Iron.weight > Alu.weight, "iron must be heavier")
assert(resolve({ Cylinders = 6, Bore = 90, Stroke = 90, Aspiration = "Turbo", Boost = 1 }).weight > Alu.weight, "a turbo adds mass")

-- Layout rules: radials are odd, Single is one cylinder.
local R = resolve({ Layout = "R", Cylinders = 8, Bore = 100, Stroke = 100 })
assert(R.cylinders == 9 and R.enginetype == "Radial", "a radial rounds up to odd")
local One = resolve({ Layout = "Single", Cylinders = 6 })
assert(One.cylinders == 1 and One.enginetype == "Single", "Single is one cylinder")
assert(resolve({ Layout = "V", Cylinders = 12 }).enginetype == "V12")

-- Cooling: air-cooled engines say so; Air has a fan, Fins do not.
assert(resolve({ Cooling = "Liquid" }).cooling == nil)
assert(resolve({ Cooling = "Air" }).cooling == "air" and resolve({ Cooling = "Air" }).blower == true)
assert(resolve({ Cooling = "Fins" }).cooling == "air" and resolve({ Cooling = "Fins" }).blower == false)

-- NmPerDispL cap: an absurd engine is scaled down, never refused.
local Huge = resolve({ Layout = "I", Cylinders = 4, Bore = 90, Stroke = 90, Compression = 12, Valves = 4, FuelGrade = 100,
	Delivery = "DirectInjection", Aspiration = "Turbo", Boost = 3, Intercooler = true })
assert(Huge.capped and Huge.torque <= 290 * Huge.displacement + 1e-6, "NmPerDispL must cap the torque")
assert(Huge.real.torque > Huge.torque and Huge.torque / Huge.displacement > 289.9)

-- Deterministic.
local A, B = resolve({ Layout = "V", Cylinders = 10, Bore = 90, Stroke = 80 }), resolve({ Layout = "V", Cylinders = 10, Bore = 90, Stroke = 80 })
for _, F in ipairs({ "torque", "peakpower", "weight", "limitrpm", "flywheelmass", "model", "sound", "name" }) do assert(A[F] == B[F], F .. " not deterministic") end

-- ClampParams: defaults, ranges, unknown keys and enums.
local Cl = ACE.EngineSpec.ClampParams({ Type = "Piston", Cylinders = 99, Bore = 5, Stroke = 9999, Compression = 40, Boost = 9, Layout = "Z", Junk = 1, Valves = 7 })
assert(Cl.Cylinders == 12 and Cl.Bore == 30 and Cl.Stroke == 250 and Cl.Compression == 24 and Cl.Boost == 0) -- boost is hidden (reset) when NA
assert(ACE.EngineSpec.ClampParams({ Type = "Piston", Aspiration = "Turbo", Boost = 9 }).Boost == 3)
assert(Cl.Layout == "I" and Cl.Valves == 4 and Cl.Junk == nil)
local Def = ACE.EngineSpec.ClampParams({ Type = "Piston" })
assert(Def.Layout == "I" and Def.Cylinders == 4 and Def.Bore == 86 and Def.Stroke == 86 and Def.Strokes == 4 and Def.Fuel == "Petrol"
	and Def.FuelGrade == 95 and Def.Compression == 10 and Def.Valves == 4 and Def.Delivery == "PortInjection" and Def.Aspiration == "NA"
	and Def.Boost == 0 and Def.Intercooler == false and Def.Block == "Aluminium" and Def.Cooling == "Liquid", "defaults")
assert(Piston.Params[1].Name == "Layout")
for _, L in ipairs(Piston.Params) do assert(L.Name and L.Kind and L.Default ~= nil, "every field needs a name, kind and default") end
-- Hostile numbers resolve to a sane engine, not an error and not 1e9 torque.
local Hostile = resolve({ Cylinders = 1e9, Bore = 1e9, Stroke = 1e9, Compression = 1e9, Boost = 1e9, Valves = 1e9 })
assert(Hostile.torque > 0 and Hostile.torque < 1e6 and Hostile.weight < 1e5)
-- The wrong layout for the fuel/sound never leaves nil.
for _, L in ipairs({ "I", "V", "B", "W", "R", "Single" }) do
	for _, F in ipairs({ "Petrol", "Diesel", "Multifuel" }) do
		for _, Cy in ipairs({ 1, 2, 3, 4, 5, 6, 8, 10, 12, 16 }) do
			local X = resolve({ Layout = L, Fuel = F, Cylinders = Cy, Delivery = F == "Petrol" and "PortInjection" or "Direct" })
			assert(X.sound and X.enginetype and X.model and X.torque > 0, L .. F .. Cy)
		end
	end
end

print("piston motor selftest ok (" .. #Rows .. " real-engine rows)")
