-- Checks the Electric motor type (lua/ace/shared/mobility/motor_electric.lua): mass follows the
-- torque-capacity fit, the torque curve is flat to the corner then constant-power, results are
-- deterministic and ClampParams keeps inputs in range.
local root = assert(arg[1], "usage: ace_motor_electric_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_spec.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_electric.lua"))()

local Electric = assert(ACE.MotorTypes.Electric, "Electric motor type not registered")
assert(Electric.Output == "Shaft")
assert(Electric.Caps and Electric.Caps.KWPerKg == 8.3, "KWPerKg cap must be 8.3")

local function resolve(Params)
	Params.Type = "Electric"
	return ACE.EngineSpec.Resolve(nil, Params)
end

local function near(A, B, Tol) return math.abs(A / B - 1) <= Tol end

-- Mass against the reference machines (sources in the motor file header). The constant is
-- system-level against motor-only real figures, and quality spans 10-15 N·m/kg: 25 %.
-- YASA 400: 165 kW, 360 N·m, 7,500 rpm, 24 kg. Corner = P / T = 4,375 rpm.
local Yasa = resolve({ Power = 165, RatedRpm = 4400, MaxRpm = 7500 })
assert(near(Yasa.torque, 358, 0.02), "YASA-class torque " .. Yasa.torque)
assert(near(Yasa.weight, 24, 0.25), "YASA-class mass " .. Yasa.weight .. " vs real 24")

-- CRRC tDriver-MD31: 150 kW, 2,500 N·m, 2,400 rpm, 247 kg. Corner = P / T = 573 rpm.
local Crrc = resolve({ Power = 150, RatedRpm = 600, MaxRpm = 2400, Cooling = "Air" })
assert(near(Crrc.torque, 2387, 0.02), "CRRC-class torque " .. Crrc.torque)
assert(near(Crrc.weight, 247, 0.25), "CRRC-class mass " .. Crrc.weight .. " vs real 247")

-- A stock-style Spec comes out whole.
local S = resolve({ Power = 150 })
for _, F in ipairs({ "name", "model", "weight", "torque", "peakpower", "peakpowerrpm", "peaktqrpm", "idlerpm", "peakminrpm",
	"peakmaxrpm", "limitrpm", "flywheelmass", "fuel", "enginetype", "sound", "CoolingArea", "motorvolume" }) do
	assert(S[F] ~= nil, "Spec." .. F .. " missing")
end
assert(#S.torquecurve == 13, "torquecurve must have 13 points")
assert(S.fuel == "Electric" and S.iselec == true and S.motortype == "Electric" and S.output == "Shaft" and S.params.Type == "Electric")
assert(S.enginetype == "Electric" and S.parts and S.parts[1].Model and S.hull, "type fields, parts or hull missing")
assert(S.idlerpm == 0, "a motor has no idle")

-- Peak power is the target exactly, arriving at the corner rpm.
assert(near(S.peakpower, 150, 0.02), "peak power " .. S.peakpower .. " should be the 150 kW target")
assert(near(S.peakpowerrpm, S.params.RatedRpm, 0.02), "power should peak at the corner")

-- Curve shape: flat to the corner, constant power past it. Positions map rpm = pos * limit (idle 0).
local CornerPos = S.params.RatedRpm / S.limitrpm
for I = 1, 13 do
	local Pos = ( I - 1 ) / 12
	local Rpm = Pos * S.limitrpm
	local Expect = Rpm <= S.params.RatedRpm and 1 or S.params.RatedRpm / math.max( Rpm, 1 )
	assert(near(S.torquecurve[I], Expect, 1e-9), "curve point " .. I .. " off the flat-then-constant-power shape")
end
-- Power is constant above the corner: torque x rpm is flat.
for I = 1, 13 do
	local Rpm = ( I - 1 ) / 12 * S.limitrpm
	if Rpm > S.params.RatedRpm * 1.01 then
		assert(near(S.torquecurve[I] * Rpm, 1 * S.params.RatedRpm, 0.02), "power must be constant above the corner")
	end
end

-- Torque capacity sets mass, not power: doubling max rpm at equal power and corner changes nothing.
local A = resolve({ Power = 150, MaxRpm = 8000 })
local B = resolve({ Power = 150, MaxRpm = 16000 })
assert(A.weight == B.weight and A.torque == B.torque, "mass and torque must not depend on max rpm")
-- A higher corner at equal power means less torque and less mass.
local C = resolve({ Power = 150, RatedRpm = 7000 })
assert(C.torque < A.torque and C.weight < A.weight, "a higher corner must mean less torque and mass")

-- Cooling: liquid cools harder, so it is lighter at equal torque.
local Air = resolve({ Power = 150, Cooling = "Air" })
assert(Air.weight > A.weight, "air cooling must be heavier at equal torque")

-- Voltage: 800 V trims some mass.
local V800 = resolve({ Power = 150, Voltage = 800 })
assert(V800.weight < A.weight, "800 V must trim some mass")

-- Sizing: more torque draws a physically bigger motor (classes switch, so compare hull volumes).
local function hullVol(S)
	return (S.hull.Maxs.x - S.hull.Mins.x) * (S.hull.Maxs.y - S.hull.Mins.y) * (S.hull.Maxs.z - S.hull.Mins.z)
end
local Small = resolve({ Power = 50 })
local Big = resolve({ Power = 450 })
assert(hullVol(Small) < hullVol(Big), "more torque must draw bigger")

-- MaxRpm can never sit below the corner: the Limits rule feeds ClampParams.
local Clamped = ACE.EngineSpec.ClampParams({ Type = "Electric", RatedRpm = 6000, MaxRpm = 4000 })
assert(Clamped.MaxRpm >= Clamped.RatedRpm, "ClampParams must keep max rpm at or above the corner")

-- Determinism and range clamping.
local Again = resolve({ Power = 150 })
assert(Again.torque == S.torque and Again.weight == S.weight, "resolution must be deterministic")
local Out = ACE.EngineSpec.ClampParams({ Type = "Electric", Power = 99999, MaxRpm = 100 })
assert(Out.Power == 500, "power must clamp to the range")

print("ace_motor_electric_luajit_selftest: ok")
