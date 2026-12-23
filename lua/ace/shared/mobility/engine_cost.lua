--[[
	Manufacturing price of a custom engine: a bill of materials, labour and bought-in parts.
	Contract: docs/engines/contracts.md section 6. This is what the engine costs to BUILD, in
	dollars; it has nothing to do with combat points. A motor type's own Cost function, when it
	carries one, wins over the generic bill here (contract section 4).

	Pure: shared realm, no entities, no net, no GMod globals beyond ACE.*, so it loads in plain
	LuaJIT for tests (tests/lua/ace_engine_cost_luajit_selftest.lua).

	Every constant traces to docs/engines/research cost_materials_labour.v2 / cost_parts_units.v2
	(figure ids in comments) or is marked est. The figures are manufacturing costs, not retail:
	car-engine turbos at $365-547 (f22/f23) are OEM direct costs, the Holset truck turbos at
	$390-799 (f24-f26) are retail and only bounds.
]]

ACE = ACE or {}

local EngineCost = ACE.EngineCost or {}
ACE.EngineCost = EngineCost

-- All money in 2024-ish US dollars. Sources: cost_materials_labour.v2.verified.json (F-ids),
-- cost_parts_units.v2.verified.json (f-ids). est. = no figure, a reasoned guess.
EngineCost.Constants = {
	-- Finished materials, $/kg. Castings are ex-factory finished parts; aluminium and steel are
	-- ingot/coil prices with a finished-part multiplier, since engines are not made of ingots.
	IronCastingKg    = 1.38,  -- F9 gray iron sand castings, engine block class
	AluminiumKg      = 10.0,  -- f40 $3.5/kg ingot x ~3 finished-part multiplier (est. multiplier)
	SteelKg          = 2.6,   -- f41 $0.88/kg hot-rolled coil x ~3 finished-part multiplier (est.)
	SuperalloyKg     = 135.0, -- F12 Inconel 718 finished forgings 70-200, midpoint
	CopperKg         = 9.9,   -- F1/F2 COMEX ~$10/kg, finished windings somewhat more (est.)

	-- Labour, $/h fully loaded. Assembly wages are ~$26/h (f43-f45) but employer compensation in
	-- goods-producing industries is $45.86/h (F15); machining bills at $75-300/h (F17).
	AssemblyHour     = 45.86, -- F15
	MachiningHour    = 150.0, -- F17 mid (est. split)

	-- Hours. Mass-production assembly is 1.84-5.1 h/engine (F18-F20, f46-f49); a low-volume
	-- custom build is nowhere near that. Machining scales with part count.
	AssemblyBaseH    = 4.0,   -- est. low-volume assembly of a simple engine
	AssemblyPerCylH  = 0.5,   -- est. per cylinder (parts count, clearancing)
	MachiningPerCylH = 2.0,   -- est. boring, honing, valvetrain fitting per cylinder
	MachiningBaseH   = 8.0,   -- est. block, crank and head work for a simple engine

	-- Bought-in parts, per technology. Turbo by boost class from the EPA direct-cost figures.
	TurboLow         = 365,   -- f22 1.8 bar I4 direct manufacturing cost
	TurboHigh        = 547,   -- f23 2.4 bar downsized direct manufacturing cost
	Supercharger     = 500,   -- est., no figure; comparable to a turbo of the same class
	Intercooler      = 150,   -- est., a heat exchanger and piping
	DirectInjection  = 400,   -- est., high-pressure pump and injectors
	CommonRail       = 600,   -- est., as DI but heavier duty
	PortInjection    = 150,   -- est., simple rail and injectors
	Carburettor      = 50,    -- est.

	-- Turbine cost structure: mass share in hot-section superalloy and precision machining.
	-- Small turboshafts cost hundreds of thousands new; the bill here is the manufacturing cost,
	-- not the price. Shares are est., the superalloy price is F12.
	TurbineSuperalloyShare = 0.35, -- est. hot section share of mass
	TurbineMachiningPerKgH = 0.8,  -- est. precision hours per kg, small parts tight tolerances

	-- Electric motor cost structure: copper windings and NdFeB magnets dominate materials,
	-- plus the inverter (power electronics) per kW. NdPr oxide is the magnet feedstock price,
	-- not the finished magnet (F8); finished sintered NdFeB is several times the oxide price.
	MotorCopperShare  = 0.15,  -- est. winding share of motor mass
	MotorMagnetShare  = 0.08,  -- est. magnet share of motor mass (PM machines)
	MagnetFinishedKg  = 200.0, -- est. finished NdFeB magnets, ~3x the F8 oxide price
	MotorLaminationKg = 3.0,   -- est. electrical steel laminations, finished
	InverterPerKW     = 12.0,  -- est. traction inverter power electronics per kW, mass production
	MotorWindingPerKgH = 0.3,  -- est. winding, stacking and potting hours per kg

	-- Production volume: custom engines are low-volume builds. The EPA learning curve takes 20%
	-- off per doubling of volume (f50); mass-production figures are at ~100k/yr. A factor of
	-- this order separates a bespoke build from the mass-production benchmarks.
	LowVolumeMul = 3.0, -- est. bespoke vs mass production
}

local C = EngineCost.Constants

--- Mass split of a piston engine into material classes, as fractions of total mass.
-- Passenger car engines are 50-59% ferrous (F21); iron-block engines more, aluminium less.
-- The remainder is aluminium, save a small copper share for wiring and windings (est.).
local function PistonMaterials( Spec )
	local Params   = Spec.params or {}
	local Iron     = Params.Block == "Iron"
	local Ferrous  = Iron and 0.8 or 0.55 -- F21 plus the block itself (est. split)
	local Copper   = 0.02                 -- est. wiring, windings, bearings overlays
	local Alu      = 1 - Ferrous - Copper
	local Mass     = Spec.weight or 0
	return {
		{ label = Iron and "Cast iron and steel" or "Steel and iron parts", dollars = Mass * Ferrous * ( Iron and C.IronCastingKg or C.SteelKg ), kg = Mass * Ferrous },
		{ label = "Aluminium", dollars = Mass * Alu * C.AluminiumKg, kg = Mass * Alu },
		{ label = "Copper", dollars = Mass * Copper * C.CopperKg, kg = Mass * Copper },
	}
end

--- Labour hours of a piston engine build: assembly plus machining, scaling with part count.
local function PistonLabour( Spec )
	local Cyl   = Spec.cylinders or 4
	local Asm   = C.AssemblyBaseH + C.AssemblyPerCylH * Cyl
	local Mach  = C.MachiningBaseH + C.MachiningPerCylH * Cyl
	return {
		{ label = "Assembly", dollars = Asm * C.AssemblyHour, hours = Asm },
		{ label = "Machining", dollars = Mach * C.MachiningHour, hours = Mach },
	}
end

--- Bought-in parts of a piston engine: the technologies the design carries.
local function PistonParts( Spec )
	local Params = Spec.params or {}
	local Out    = {}

	local Delivery = Params.Delivery
	local InjCost  = Delivery == "DirectInjection" and C.DirectInjection
		or Delivery == "CommonRail" and C.CommonRail
		or Delivery == "Carburettor" and C.Carburettor
		or C.PortInjection
	Out[#Out + 1] = { label = "Fuel system", dollars = InjCost }

	if Params.Aspiration == "Turbo" then
		local Cost = ( Params.Boost or 0 ) > 1.5 and C.TurboHigh or C.TurboLow
		Out[#Out + 1] = { label = "Turbocharger", dollars = Cost }
	elseif Params.Aspiration == "Supercharged" then
		Out[#Out + 1] = { label = "Supercharger", dollars = C.Supercharger }
	end
	if Params.Intercooler then
		Out[#Out + 1] = { label = "Intercooler", dollars = C.Intercooler }
	end
	return Out
end

--- The bill for a turbine: superalloy hot section, precision machining, little cheap material.
local function TurbineBill( Spec )
	local Mass   = Spec.weight or 0
	local Super  = Mass * C.TurbineSuperalloyShare
	local Rest   = Mass - Super
	local MachH  = Mass * C.TurbineMachiningPerKgH
	return {
		Materials = {
			{ label = "Superalloy (hot section)", dollars = Super * C.SuperalloyKg, kg = Super },
			{ label = "Steel and titanium", dollars = Rest * C.SteelKg * 3, kg = Rest }, -- est. premium alloys throughout
		},
		Labour = {
			{ label = "Assembly", dollars = C.AssemblyBaseH * C.AssemblyHour, hours = C.AssemblyBaseH },
			{ label = "Machining", dollars = MachH * C.MachiningHour, hours = MachH },
		},
		Parts = {
			{ label = "Fuel control and accessories", dollars = 2000 }, -- est., FADEC-class control
		},
	}
end

--- The bill for an electric motor: copper, magnets, laminations and the inverter.
local function ElectricBill( Spec )
	local Mass  = Spec.weight or 0
	local KW    = Spec.peakpower or 0
	local Cu    = Mass * C.MotorCopperShare
	local Mag   = Mass * C.MotorMagnetShare
	local Iron  = Mass - Cu - Mag
	local WindH = Mass * C.MotorWindingPerKgH
	return {
		Materials = {
			{ label = "Copper windings", dollars = Cu * C.CopperKg * 2, kg = Cu }, -- wound and insulated, est. 2x raw
			{ label = "NdFeB magnets", dollars = Mag * C.MagnetFinishedKg, kg = Mag },
			{ label = "Laminations and structure", dollars = Iron * C.MotorLaminationKg, kg = Iron },
		},
		Labour = {
			{ label = "Winding and assembly", dollars = WindH * C.AssemblyHour, hours = WindH },
		},
		Parts = {
			{ label = "Inverter", dollars = KW * C.InverterPerKW },
		},
	}
end

--- Sums a bill's sections into the contract shape.
local function Total( Bill, Volume )
	local Sum = { Materials = 0, Labour = 0, Parts = 0, Breakdown = {} }
	for _, Section in ipairs( { "Materials", "Labour", "Parts" } ) do
		for _, Line in ipairs( Bill[Section] or {} ) do
			Sum[Section] = Sum[Section] + Line.dollars
			Sum.Breakdown[#Sum.Breakdown + 1] = Line
		end
	end
	Sum.Volume = Volume or C.LowVolumeMul
	Sum.Total  = ( Sum.Materials + Sum.Labour + Sum.Parts ) * Sum.Volume
	return Sum
end

--- The manufacturing price of an engine spec as a bill of materials.
-- A motor type's own Cost function wins when it exists (contract section 4). The generic bill
-- covers piston engines and turbines; anything else falls back to the legacy $/hp figure.
-- @param Spec table Engine spec (fields weight, peakpower, enginetype, params).
-- @param Volume number|nil Production volume multiplier override; default the low-volume constant.
-- @return table { Materials, Labour, Parts, Volume, Total, Breakdown } in dollars.
function EngineCost.BillOfMaterials( Spec, Volume )
	if type( Spec ) ~= "table" then return { Materials = 0, Labour = 0, Parts = 0, Volume = 1, Total = 0, Breakdown = {} } end

	local Type = Spec.motortype or ( Spec.params and Spec.params.Type )
	local Def  = Type and ACE.MotorTypes and ACE.MotorTypes[Type]
	if Def and Def.Cost then return Def.Cost( Spec ) end

	local Kind = Spec.enginetype or ""
	if Kind == "Electric" then
		return Total( ElectricBill( Spec ), Volume )
	end
	if Kind == "Turbine" or Kind == "GroundTurbine" then
		return Total( TurbineBill( Spec ), Volume )
	end

	-- Piston and anything shaft-driven with a mass: the piston bill is close enough for a price.
	return Total( {
		Materials = PistonMaterials( Spec ),
		Labour    = PistonLabour( Spec ),
		Parts     = PistonParts( Spec ),
	}, Volume )
end

--- Convenience: only the total dollars of a spec.
-- @param Spec table Engine spec.
-- @return number Total manufacturing price in dollars.
function EngineCost.TotalCost( Spec )
	return EngineCost.BillOfMaterials( Spec ).Total
end
