-- Checks the Turbine motor type (lua/ace/shared/mobility/motor_turbine.lua): mass matches the
-- turboshaft fit, the torque curve is linear and falls with speed, rated power arrives at rated
-- rpm, results are deterministic and ClampParams keeps inputs in range.
local root = assert(arg[1], "usage: ace_motor_turbine_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_spec.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_turbine.lua"))()

local Turbine = assert(ACE.MotorTypes.Turbine, "Turbine motor type not registered")
assert(Turbine.Output == "Shaft")
assert(Turbine.Caps and Turbine.Caps.KWPerKg == 8.3, "KWPerKg cap must be 8.3")

local function resolve(Params)
	Params.Type = "Turbine"
	return ACE.EngineSpec.Resolve(nil, Params)
end

local function near(A, B, Tol) return math.abs(A / B - 1) <= Tol end

-- Mass against the fit's real machines: M250-C30 485 kW/115 kg, T700 1,210 kW/198 kg,
-- RTM322 1,611 kW/255 kg (sources in the motor file header). Aero duty; ground is heavier by design.
-- The fit is least squares in log space, so singles scatter: 20 %.
local MassRows = {
	{ "M250-C30", 485, 115 },
	{ "T700", 1210, 198 },
	{ "RTM322", 1611, 255 },
}
for _, Row in ipairs(MassRows) do
	local Spec = resolve({ Power = Row[2], Duty = "Aero" })
	assert(near(Spec.weight, Row[3], 0.2), Row[1] .. ": mass " .. Spec.weight .. " vs real " .. Row[3])
	assert(not Spec.capped, Row[1] .. ": no cap should apply")
end

-- A stock-style Spec comes out whole.
local S = resolve({ Power = 400 })
for _, F in ipairs({ "name", "model", "weight", "torque", "peakpower", "peakpowerrpm", "peaktqrpm", "idlerpm", "peakminrpm",
	"peakmaxrpm", "limitrpm", "flywheelmass", "fuel", "enginetype", "sound", "CoolingArea", "motorvolume" }) do
	assert(S[F] ~= nil, "Spec." .. F .. " missing")
end
assert(#S.torquecurve == 13 and S.torquecurve[1] == 1, "torquecurve must have 13 points, peaking first")
assert(S.fuel == "Multifuel" and S.motortype == "Turbine" and S.output == "Shaft" and S.params.Type == "Turbine")
assert(S.parts and S.parts[1].Model and S.hull and S.hull.Mins and S.hull.Maxs, "parts and hull missing")
assert(S.enginetype == "GroundTurbine", "the default duty is ground")
assert(resolve({ Power = 400, Duty = "Aero" }).enginetype == "Turbine", "aero duty is the plain enginetype")

-- Rpm conventions: idle 15 % of the limit, rated at the limit.
assert(near(S.idlerpm / S.limitrpm, 0.15, 1e-9), "idle must be 15% of the limit")
assert(S.idlerpm < S.peakpowerrpm and S.peakpowerrpm <= S.limitrpm, "rpm figures out of order")

-- Power: torque is linear in speed and equals the rated torque at the limit, so power peaks at
-- the limit at exactly the target power for both duties (the anchor is exact arithmetic).
assert(near(S.peakpower, 400, 0.02), "peak power " .. S.peakpower .. " should be the 400 kW target")
assert(near(S.peakpowerrpm / S.limitrpm, 1.0, 0.02), "power should peak at the limit")

-- Torque falls linearly with speed across the band.
local C = S.torquecurve
for I = 1, 12 do
	assert(C[I] > C[I + 1], "curve must fall monotonically")
	local Step1 = C[math.max(I - 1, 1)] - C[I]
	local Step2 = C[I] - C[I + 1]
	if I > 1 then assert(near(Step1, Step2, 0.02), "curve must be linear") end
end

-- Stall backup: extending the curve's first segment down to 0 rpm the way engine_model.lua does
-- lands on the stall ratio times the rated torque. Ground 2.0, aero 1.6.
local function stallTorque(P)
	local R = resolve(P)
	local Count = #R.torquecurve
	local Perc = -R.idlerpm / (R.limitrpm - R.idlerpm) -- 0 rpm as a curve position
	local Frac = R.torquecurve[1] + (R.torquecurve[1] - R.torquecurve[2]) * -Perc * (Count - 1)
	return Frac * R.real.torque, R
end
local StallG, RG = stallTorque({ Power = 400 })
local RatedG = 400000 / (RG.limitrpm * math.pi / 30)
assert(near(StallG / RatedG, 2.0, 0.02), "ground stall torque should be 2x rated, got " .. StallG / RatedG)
local StallA, RA = stallTorque({ Power = 400, Duty = "Aero" })
local RatedA = 400000 / (RA.limitrpm * math.pi / 30)
assert(near(StallA / RatedA, 1.6, 0.02), "aero stall torque should be 1.6x rated, got " .. StallA / RatedA)

-- Duty: ground is heavier than aero at equal power; aero peaks past rated rpm (flatter torque slope).
local Aero = resolve({ Power = 400, Duty = "Aero" })
assert(RG.weight > Aero.weight, "ground must be heavier than aero")
assert(near(Aero.peakpower, 400, 0.02), "aero peak power should be the target too")

-- Output: side picks the transaxial model and istrans.
local Side = resolve({ Power = 400, Output = "Side" })
assert(Side.istrans == true and Side.model:find("turbine_m"), "side output must use the transaxial model")
assert(not resolve({ Power = 400 }).istrans, "rear output is not transaxial")

-- Sizing: a bigger turbine draws a bigger model; the clamp notes extreme sizes.
local Small = resolve({ Power = 100 })
local Big = resolve({ Power = 1000 })
assert(Small.parts[1].Scale.x < Big.parts[1].Scale.x, "more power must draw bigger")
assert(Small.parts[1].Model == "models/engines/gasturbine_s.mdl", "100 kW should be the small model")
assert(Big.parts[1].Model == "models/engines/gasturbine_l.mdl", "1000 kW should be the large model")

-- Determinism and clamping.
local Again = resolve({ Power = 400 })
assert(Again.torque == S.torque and Again.weight == S.weight, "resolution must be deterministic")
local Clamped = ACE.EngineSpec.ClampParams({ Type = "Turbine", Power = 99999, MaxRpm = 5 })
assert(Clamped.Power == 2000 and Clamped.MaxRpm == 1500, "ClampParams must pull values into range")
assert(ACE.EngineSpec.ClampParams({ Type = "Turbine", Power = -1 }).Power == 30, "negative power must clamp to the minimum")

print("ace_motor_turbine_luajit_selftest: ok")
