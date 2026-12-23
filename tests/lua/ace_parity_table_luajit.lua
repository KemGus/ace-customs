-- Generates the stock-vs-custom parity table (P13) as markdown: for representative stock engines,
-- their power/weight/legacy points, then a custom design at the same power with its weight, points
-- and manufacturing price. Run: luajit tests/lua/ace_parity_table_luajit.lua <ACE repo>
local root = assert(arg[1], "usage: ace_parity_table_luajit.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
ACE.Weapons = { Engines = {} }
function ACE.DefineEngine(id, def) def.id = id; ACE.Weapons.Engines[id] = def end

for _, f in ipairs({
	"engine_spec", "engine_layout", "motor_piston", "motor_turbine", "motor_electric",
	"engine_design", "engine_cost", "engine_model",
}) do
	assert(loadfile(root .. "/lua/ace/shared/mobility/" .. f .. ".lua"))()
end
assert(loadfile(root .. "/lua/ace/shared/sh_ace_points_model.lua"))()
assert(loadfile(root .. "/lua/ace/shared/engines/ace_engine_properties.lua"))()

-- Stock engine definitions used for the comparison.
for _, f in ipairs({ "i4", "i6", "v6", "v8", "v12", "electric", "turbine" }) do
	pcall(function() assert(loadfile(root .. "/lua/ace/shared/engines/" .. f .. ".lua"))() end)
end

-- Peak power of a stock definition through the mobility curve scan, as the menu reports it.
local function stockKW(Def)
	local Curve = ACE.GetEngineTorqueCurve(Def)
	local Spec = ACE.Mobility.Engine.Build(Def, Curve)
	return Spec.RatedPower / 1000
end

local Rows = {}
local function Row(StockId, CustomType, Targets)
	local Def = ACE.Weapons.Engines[StockId]
	if not Def then return end
	local KW = stockKW(Def)
	local HP = KW / 0.7457
	local LegacyPts = ACE.Points.EngineCost(HP)

	local Line = { stock = StockId, kw = KW, kg = Def.weight, pts = LegacyPts }

	if Targets then
		Targets.Type = CustomType
		Targets.Power = KW
		local Result = ACE.EngineDesign and CustomType == "Piston" and ACE.EngineDesign.Design(Targets) or nil
		local Spec
		if Result and Result.best and Result.best[1] then
			Spec = Result.best[1].Spec
		elseif CustomType ~= "Piston" then
			Spec = ACE.EngineSpec.Resolve(nil, Targets)
		end
		if Spec then
			Line.ckw, Line.ckg = Spec.peakpower, Spec.weight
			Line.cpts = ACE.Points.EngineCost(Spec)
			Line.cusd = ACE.EngineCost.TotalCost(Spec)
		end
	end
	Rows[#Rows + 1] = Line
end

-- Representative stock engines and their custom counterparts.
Row("1.5-I4", "Piston", { Power = 100, Fuel = "Petrol", Aspiration = "NA" })
Row("5.7-V8", "Piston", { Power = 260, Fuel = "Petrol", Aspiration = "NA" })
Row("6.0-V12", "Piston", { Power = 400, Fuel = "Petrol", Aspiration = "NA" })
Row("Turbine-Medium", "Turbine", { Power = 700, Duty = "Aero", MaxRpm = 12000 })
Row("Electric-Medium-NoBatt", "Electric", { Power = 150, RatedRpm = 3500, MaxRpm = 12000 })

print("| Stock engine | kW | kg | pts (legacy) | Custom same-power | kW | kg | pts | price \\$ |")
print("|---|---|---|---|---|---|---|---|---|")
for _, R in ipairs(Rows) do
	local Custom = "-"
	local ckw, ckg, cpts, cusd = "-", "-", "-", "-"
	if R.ckw then
		Custom = R.stock:match("Turbine") and "custom turbine" or (R.stock:match("Electric") and "custom electric" or "custom piston")
		ckw, ckg = string.format("%.0f", R.ckw), string.format("%.0f", R.ckg)
		cpts, cusd = string.format("%.0f", R.cpts), string.format("%.0f", R.cusd)
	end
	print(string.format("| %s | %.0f | %.0f | %.0f | %s | %s | %s | %s | %s |",
		R.stock, R.kw, R.kg, R.pts, Custom, ckw, ckg, cpts, cusd))
end
