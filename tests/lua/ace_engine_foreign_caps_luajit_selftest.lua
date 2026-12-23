-- Checks foreign-engine caps (lua/ace/shared/mobility/engine_spec.lua):
-- foreign definitions (Def.foreign, loaded through the legacy acf/shared path) are capped to
-- the edge of ACE's own custom-engine design space, so a foreign engine can be exactly as
-- strong as the strongest custom ACE allows, never stronger. The last section remeasures the
-- piston envelope: if a legitimate buff to the piston parameter space pushes the envelope past
-- the caps, this test fails and the caps need a conscious update.
local root = assert(arg[1], "usage: ace_engine_foreign_caps_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_spec.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_layout.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_piston.lua"))()

local function near(A, B, Tol) return math.abs(A / B - 1) <= (Tol or 1e-6) end

-- 1. Excessive torque per litre is capped, originals preserved in Spec.real.
--    Numbers from ACF-Extra's 20.3-V10HVY: 8544 Nm on a 20.3L petrol, 421 Nm/L.
local Heavy = ACE.EngineSpec.Resolve({
	foreign = true, id = "20.3-V10HVY", enginetype = "GenericPetrol",
	torque = 8544, weight = 2200, peakpower = 400,
}, nil)
assert(near(Heavy.displacement, 20.3, 1e-3), "ACE-style id displacement not parsed, got " .. tostring(Heavy.displacement))
assert(Heavy.torque < 8544, "excessive foreign torque was not capped")
assert(near(Heavy.torque / Heavy.displacement, 245, 1e-3), "capped torque does not sit at the limit: " .. Heavy.torque / Heavy.displacement)
assert(Heavy.real and Heavy.real.torque == 8544, "Spec.real lost the original torque")
assert(type(Heavy.capped) == "table" and #Heavy.capped > 0, "cap application was not recorded")
assert(Heavy.peakpower < 400, "peakpower did not scale down with torque")

-- 2. Both id formats parse: ACE "3.8-B8" leads, ACF-Extra "B8-3.8" trails.
local Trail = ACE.EngineSpec.Resolve({ foreign = true, id = "B8-3.8", torque = 100, weight = 500 }, nil)
assert(near(Trail.displacement, 3.8, 1e-3), "extra-style id displacement not parsed, got " .. tostring(Trail.displacement))

-- 3. A foreign engine inside the envelope passes through unchanged.
local Mild = ACE.EngineSpec.Resolve({
	foreign = true, id = "B8-3.8", enginetype = "GenericPetrol",
	torque = 300, weight = 200, peakpower = 150,
}, nil)
assert(Mild.torque == 300 and Mild.peakpower == 150, "in-envelope foreign engine was capped")
assert(Mild.capped == nil, "in-envelope foreign engine gained cap records")

-- 4. Power per weight is capped for light strong engines.
local Dense = ACE.EngineSpec.Resolve({
	foreign = true, id = "B2-1.2", enginetype = "GenericPetrol",
	torque = 100, weight = 10, peakpower = 200,
}, nil)
assert(near(Dense.peakpower / Dense.weight, 8.3, 1e-3), "kW/kg cap did not land on the limit: " .. Dense.peakpower / Dense.weight)

-- 5. An enginetype-specific entry overrides the Foreign fallback.
ACE.EngineCaps.GenericPetrol = { NmPerDispL = 100 }
local Specific = ACE.EngineSpec.Resolve({
	foreign = true, id = "B8-3.8", enginetype = "GenericPetrol",
	torque = 500, weight = 200, peakpower = 150,
}, nil)
assert(near(Specific.torque, 380, 1e-3), "enginetype-specific cap ignored: " .. Specific.torque)
ACE.EngineCaps.GenericPetrol = nil

-- 6. ACE's own definitions are never capped, whatever their stats.
local Stock = ACE.EngineSpec.Resolve({ id = "20.3-V10HVY", torque = 8544, weight = 2200 }, nil)
assert(Stock.torque == 8544, "a non-foreign definition was capped")

-- 7. The caps still cover ACE's own piston envelope: scan the combustion and size space and
--    require the strongest legal custom to fit under the Foreign caps. Fails when a piston
--    buff outgrows the caps, forcing a conscious decision.
local MaxNmL, MaxKWKg = 0, 0
local function Scan(Params)
	local Ok, Spec = pcall(ACE.EngineSpec.Resolve, nil, Params)
	if not Ok or not Spec.displacement or Spec.displacement <= 0 then return end
	MaxNmL = math.max(MaxNmL, Spec.torque / Spec.displacement)
	if Spec.peakpower and Spec.weight and Spec.weight > 0 then
		MaxKWKg = math.max(MaxKWKg, Spec.peakpower / Spec.weight)
	end
end

for _, Fuel in ipairs({ "Petrol", "Diesel", "Multifuel" }) do
	for _, Asp in ipairs({ "NA", "Turbo", "Supercharged" }) do
		for _, Strokes in ipairs({ 2, 4 }) do
			for _, Boost in ipairs({ 0, 1.5, 3 }) do
				for _, CR in ipairs({ 5, 10, 15, 24 }) do
					Scan({
						Type = "Piston", Layout = "I", Cylinders = 4, Bore = 86, Stroke = 86,
						Strokes = Strokes, Fuel = Fuel, Compression = CR,
						Aspiration = Asp, Boost = Boost, Block = "Aluminium",
					})
				end
			end
		end
	end
end
for _, Bore in ipairs({ 30, 86 }) do
	for _, Stroke in ipairs({ 30, 50 }) do
		for _, Cyl in ipairs({ 1, 12 }) do
			Scan({
				Type = "Piston", Layout = Cyl == 1 and "Single" or "I", Cylinders = Cyl,
				Bore = Bore, Stroke = Stroke, Fuel = "Petrol", Compression = 24,
				Aspiration = "Turbo", Boost = 3, Block = "Aluminium",
			})
		end
	end
end

local Caps = ACE.EngineCaps.Foreign
assert(MaxNmL <= Caps.NmPerDispL + 1e-6, string.format(
	"piston envelope torque %.1f Nm/L outgrew the foreign cap %.1f", MaxNmL, Caps.NmPerDispL))
assert(MaxKWKg <= Caps.KWPerKg + 1e-6, string.format(
	"piston envelope density %.2f kW/kg outgrew the foreign cap %.2f", MaxKWKg, Caps.KWPerKg))

print(string.format("ace_engine_foreign_caps_luajit_selftest: OK (envelope %.1f Nm/L, %.2f kW/kg vs caps %.1f, %.2f)",
	MaxNmL, MaxKWKg, Caps.NmPerDispL, Caps.KWPerKg))
