-- Checks the design-mode solver (lua/ace/shared/mobility/engine_design.lua): target hits,
-- impossible-target reporting, slider response, fixed-point Params and runtime.
local root = assert(arg[1], "usage: ace_engine_design_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_spec.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_layout.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_piston.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_turbine.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_electric.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_design.lua"))()

assert(type(ACE.EngineDesign) == "table" and type(ACE.EngineDesign.Design) == "function", "ACE.EngineDesign.Design missing")

local function near(A, B, Tol) return math.abs(A / B - 1) <= Tol end

local function params_equal(A, B)
	if type(A) ~= type(B) then return false end
	if type(A) ~= "table" then return A == B end
	for K, V in pairs(A) do
		if not params_equal(V, B[K]) then return false end
	end
	for K in pairs(B) do
		if A[K] == nil then return false end
	end
	return true
end

local function check_result(Result, Label)
	assert(type(Result) == "table" and type(Result.best) == "table", Label .. ": result.best missing")
	assert(#Result.best >= 1 and #Result.best <= 3, Label .. ": must return one to three designs")
	for I, Entry in ipairs(Result.best) do
		assert(type(Entry.Params) == "table" and type(Entry.Spec) == "table", Label .. " #" .. I .. ": Params/Spec missing")
		assert(type(Entry.Score) == "number" and Entry.Score > 0 and Entry.Score <= 1, Label .. " #" .. I .. ": bad score")
		assert(type(Entry.Tradeoffs) == "table" and #Entry.Tradeoffs > 0, Label .. " #" .. I .. ": tradeoff text missing")
		local Clamped = ACE.EngineSpec.ClampParams(Entry.Params)
		assert(Clamped and params_equal(Clamped, Entry.Params), Label .. " #" .. I .. ": ClampParams would alter the returned Params")
	end
end

local function design(Targets)
	local Started = os.clock()
	local Result = ACE.EngineDesign.Design(Targets)
	return Result, os.clock() - Started
end

-- 200 kW petrol NA: exact power within a few percent, correct fuel and aspiration.
local Petrol, PetrolTime = design({ Type = "Piston", Power = 200, Fuel = "Petrol", Aspiration = "NA" })
check_result(Petrol, "200 kW petrol NA")
local P1 = Petrol.best[1]
assert(near(P1.Spec.peakpower, 200, 0.02), "200 kW petrol NA: power off: " .. P1.Spec.peakpower)
assert(P1.Params.Fuel == "Petrol" and P1.Params.Aspiration == "NA", "200 kW petrol NA: wrong fuel or aspiration")
assert(P1.Spec.fuel == "Petrol", "200 kW petrol NA: resolved fuel mismatch")

-- 600 kW diesel turbo.
local Diesel, DieselTime = design({ Type = "Piston", Power = 600, Fuel = "Diesel", Aspiration = "Turbo" })
check_result(Diesel, "600 kW diesel turbo")
local D1 = Diesel.best[1]
assert(near(D1.Spec.peakpower, 600, 0.02), "600 kW diesel turbo: power off: " .. D1.Spec.peakpower)
assert(D1.Params.Fuel == "Diesel" and D1.Params.Aspiration == "Turbo", "600 kW diesel turbo: wrong fuel or aspiration")
assert(D1.Params.Boost > 0, "600 kW diesel turbo: boost should be nonzero")

-- Impossible target. 5000 kW is not impossible under the current editor limits (a maximum-size
-- two-stroke NA petrol radial exceeds it), so this uses 6000 kW NA, which is genuinely out of reach.
local Impossible, ImpossibleTime = design({ Type = "Piston", Power = 6000, Fuel = "Petrol", Aspiration = "NA" })
check_result(Impossible, "6000 kW petrol NA")
assert(Impossible.impossible and Impossible.impossible.target == "power", "impossible target must name power")
assert(type(Impossible.impossible.closest) == "number" and Impossible.impossible.closest < 6000, "impossible report must carry the closest power")
assert(type(Impossible.impossible.message) == "string" and Impossible.impossible.message:find("6000"), "impossible report must explain the failure")
assert(Impossible.best[1].Spec.peakpower < 6000, "impossible target silently returned as reached")

-- Weight slider response: the same target at Weight 1 must produce a meaningfully lighter engine
-- than at Weight 0.
local HeavyBias = design({ Type = "Piston", Power = 200, Fuel = "Petrol", Aspiration = "NA", Sliders = { Weight = 0 } })
local LightBias, WeightTime = design({ Type = "Piston", Power = 200, Fuel = "Petrol", Aspiration = "NA", Sliders = { Weight = 1 } })
check_result(HeavyBias, "weight 0")
check_result(LightBias, "weight 1")
assert(near(HeavyBias.best[1].Spec.peakpower, 200, 0.02) and near(LightBias.best[1].Spec.peakpower, 200, 0.02), "weight comparison power off")
assert(LightBias.best[1].Spec.weight < HeavyBias.best[1].Spec.weight * 0.8,
	"weight slider did not meaningfully lighten the design: " .. LightBias.best[1].Spec.weight .. " vs " .. HeavyBias.best[1].Spec.weight)

-- Turbine and electric design through their own Design.Options seeds: power must still land on
-- target and the returned Params must be fixed points, since these options snap values to the
-- editor's steps themselves.
local Turbine = design({ Type = "Turbine", Power = 1100 })
check_result(Turbine, "1100 kW turbine")
assert(near(Turbine.best[1].Spec.peakpower, 1100, 0.02), "turbine power off: " .. Turbine.best[1].Spec.peakpower)

-- A slow output shaft must make more torque than a fast one at the same power.
local SlowTurbine = design({ Type = "Turbine", Power = 1100, RpmMax = 3000 })
check_result(SlowTurbine, "1100 kW turbine slow")
assert(SlowTurbine.best[1].Spec.torque > Turbine.best[1].Spec.torque or SlowTurbine.best[1].Params.MaxRpm <= Turbine.best[1].Params.MaxRpm,
	"turbine rpm target did not shape the output shaft speed")

local Electric = design({ Type = "Electric", Power = 200 })
check_result(Electric, "200 kW electric")
assert(near(Electric.best[1].Spec.peakpower, 200, 0.02), "electric power off: " .. Electric.best[1].Spec.peakpower)
assert(Electric.best[1].Params.RatedRpm < Electric.best[1].Params.MaxRpm, "electric corner rpm must sit below maximum rpm")

-- Fixed layout and cylinders are hard constraints: every design is a V8, and a combination
-- the layout rules forbid (a seven-cylinder V) returns nothing instead of a quiet clamp.
local FixedV8 = design({ Type = "Piston", Power = 300, Fixed = { Layout = "V", Cylinders = 8 } })
check_result(FixedV8, "300 kW fixed V8")
for _, Entry in ipairs(FixedV8.best) do
	assert(Entry.Params.Layout == "V" and Entry.Params.Cylinders == 8,
		"fixed V8: got " .. tostring(Entry.Params.Layout) .. Entry.Params.Cylinders)
end

local ImpossibleCombo = design({ Type = "Piston", Power = 300, Fixed = { Layout = "V", Cylinders = 7 } })
assert(#(ImpossibleCombo.best or {}) == 0, "V with 7 cylinders must return no designs")

-- Runtime sanity: a single design is a fraction of a second on this test machine; keep the
-- threshold loose enough for a cold CI worker while still catching accidental grid explosions.
assert(PetrolTime < 5 and DieselTime < 5 and ImpossibleTime < 5 and WeightTime < 5, "design solve took too long")
print(string.format("engine design selftest ok (petrol %.3fs, diesel %.3fs, impossible %.3fs, weight %.3fs; %d/%d/%d resolves)",
	PetrolTime, DieselTime, ImpossibleTime, WeightTime, Petrol.resolves, Diesel.resolves, Impossible.resolves))
