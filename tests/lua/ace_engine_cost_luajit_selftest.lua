-- Checks the manufacturing cost model (lua/ace/shared/mobility/engine_cost.lua): bill shape and
-- summing, plausible anchors against real benchmarks, technology cost direction, turbine vs piston.
local root = assert(arg[1], "usage: ace_engine_cost_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_spec.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_layout.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_piston.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_turbine.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_electric.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_cost.lua"))()

local EC = assert(ACE.EngineCost, "ACE.EngineCost missing")
assert(type(EC.Constants) == "table" and type(EC.BillOfMaterials) == "function", "constants or bill function missing")

local function resolve(Type, Params)
	Params.Type = Type
	return ACE.EngineSpec.Resolve(nil, Params)
end

-- Bill shape: breakdown lines sum to the sections, sections times volume make the total.
local V8 = resolve("Piston", { Layout = "V", Cylinders = 8, Bore = 101.6, Stroke = 92 })
local Bill = EC.BillOfMaterials(V8)
for _, Key in ipairs({ "Materials", "Labour", "Parts", "Volume", "Total", "Breakdown" }) do
	assert(Bill[Key] ~= nil, "bill." .. Key .. " missing")
end
local Sum = 0
for _, Line in ipairs(Bill.Breakdown) do Sum = Sum + Line.dollars end
assert(math.abs(Sum - (Bill.Materials + Bill.Labour + Bill.Parts)) < 0.01, "breakdown must sum to the sections")
assert(math.abs(Bill.Total - Sum * Bill.Volume) < 0.01, "total must be the sections times volume")

-- Anchor: a bespoke mass-production-class V8 (5.7 L, ~300 kW) lands in the low tens of thousands,
-- the price class of a hand-built performance engine; at volume 1 (mass production) in the low
-- thousands, the price class of an OEM engine. Wide margins: the figures are orders, not quotes.
assert(Bill.Total > 5000 and Bill.Total < 60000, "V8 bespoke total implausible: " .. Bill.Total)
local Mass = EC.BillOfMaterials(V8, 1)
assert(Mass.Total > 1500 and Mass.Total < 20000, "V8 mass-production total implausible: " .. Mass.Total)

-- Technologies cost money: turbo over NA, common rail over plain direct, intercooler adds.
local NA   = EC.TotalCost(resolve("Piston", { Layout = "I", Cylinders = 4, Aspiration = "NA" }))
local Turb = EC.TotalCost(resolve("Piston", { Layout = "I", Cylinders = 4, Aspiration = "Turbo", Boost = 1, Intercooler = true }))
assert(Turb > NA, "a turbo engine must cost more than the same NA engine")
local TBill = EC.BillOfMaterials(resolve("Piston", { Layout = "I", Cylinders = 4, Aspiration = "Turbo", Boost = 1, Intercooler = true }))
local HasTurbo, HasIC = false, false
for _, Line in ipairs(TBill.Breakdown) do
	if Line.label == "Turbocharger" then HasTurbo = true end
	if Line.label == "Intercooler" then HasIC = true end
end
assert(HasTurbo and HasIC, "the bill must itemise the turbo and intercooler")

-- Iron block: cheaper casting material but more of it; direction must follow the figures.
local Alu = EC.BillOfMaterials(resolve("Piston", { Layout = "V", Cylinders = 8, Block = "Aluminium" }))
local Iron = EC.BillOfMaterials(resolve("Piston", { Layout = "V", Cylinders = 8, Block = "Iron" }))
assert(Alu.Materials ~= Iron.Materials, "block material must move the materials cost")

-- Turbines cost far more per kW than piston engines: superalloy and precision work.
local PTurb = EC.TotalCost(resolve("Turbine", { Power = 400 }))
local PPist = EC.TotalCost(V8) -- ~300 kW class
assert(PTurb / 400 > 2 * (PPist / (V8.peakpower or 300)), "turbine $/kW must far exceed piston $/kW")
assert(PTurb > 50000 and PTurb < 1500000, "turbine total implausible: " .. PTurb)

-- Determinism.
assert(EC.TotalCost(V8) == EC.TotalCost(V8), "cost must be deterministic")

print("ace_engine_cost_luajit_selftest: ok")
