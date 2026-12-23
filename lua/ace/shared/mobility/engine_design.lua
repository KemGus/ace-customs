--[[
	Design-mode solver: picks motor Params for a player's performance targets instead of making
	the player understand bore, stroke and valve counts. Contract: docs/engines/contracts.md
	section 7; behaviour: docs/custom-engine-plan.md section 3, "Simple design mode".

	Pure: shared realm, no entities, no net, no GMod globals beyond ACE.*, so it loads in plain
	LuaJIT for tests. The solver never calculates engine statistics itself: every candidate is
	resolved by ACE.EngineSpec.Resolve, exactly as the advanced editor's output is.

	Search strategy
	---------------
	The piston parameter space is far too large for a grid search (Bore and Stroke alone have
	thousands of positions each). The search uses the structure of the piston model instead:

	1. Coarse pass: enumerate layout x cylinder count and a coarse set of technology enums
	   (fuel system, valves, aspiration and boost). At each leaf, bore is solved directly for
	   the power target. Power is very nearly proportional to bore squared at fixed technology:
	   torque is proportional to displacement, and rpm scales inverse to stroke. One reference
	   Resolve therefore gives the bore scale. Stroke is only coarse-stepped through a few
	   bore/stroke ratios, plus the stroke implied by an rpm-range target when one is present.
	2. Refinement: the best coarse candidates, plus the best of each layout/fuel/aspiration
	   family, are polished by deterministic coordinate descent. Enum neighbours are tried
	   exhaustively; Bore, Stroke, Compression and Boost are moved in shrinking steps. After a
	   thermodynamic change bore is re-solved for the power target, so the search does not waste
	   time walking through thousands of power-mismatched engines.
	3. The best three unique fixed-point Params are returned. Fixed point means
	   ACE.EngineSpec.ClampParams( Params ) makes no change, so the menu, dupe paste and server
	   see exactly the same values.

	Rpm-range targets are interpreted as the desired centre of the 90 percent powerband
	(Spec.peakminrpm .. Spec.peakmaxrpm). The width of that band is a property of the torque-curve
	template and cannot be designed independently with the current Piston model.

	Price, efficiency and reliability are estimates. P7 will replace price with the real bill of
	materials; until then the solver uses transparent complexity proxies documented in Tuning.
	No proxy changes the resolved Spec, and no candidate can exceed the advanced editor's limits.
]]

ACE = ACE or {}

local EngineDesign = ACE.EngineDesign or {}
ACE.EngineDesign = EngineDesign

-- All solver tuning lives in this one table. Values marked est. are heuristic proxies, not
-- sourced physical constants; they exist only to rank designs and never alter a Spec.
EngineDesign.Tuning = {
	Targets = {
		PowerWeight    = 10,  -- required target: dominates all slider terms
		TorqueWeight   = 3,
		RPMWeight      = 2,
		PowerTolerance = 0.02, -- relative; within this the target counts as reached
		TorqueTolerance = 0.03,
		RPMTolerance   = 0.05, -- natural-log ratio error, approximately relative error near zero
	},
	Search = {
		StrokeRatios       = { 0.8, 1.0, 1.25 }, -- coarse stroke / bore ratios (est. practical range)
		TorqueStrokeRatios = { 1.5, 1.8 },       -- added only when a torque target asks for leverage
		CoarseBoosts       = { 0.5, 1.5, 3.0 },  -- bar; the endpoints let feasibility be seen early
		CoarseValves       = { 2, 4 },           -- simple and breathing endpoints; 3/5 are refinement moves
		CompressionSeed    = { Petrol = 11, Diesel = 18, Multifuel = 18 }, -- est. starting points only
		RefineSeeds        = 12,
		DiversitySeeds     = 18,
		RefineRounds       = 4,
		ResultPool         = 100, -- highest-scoring non-dominated entries considered for the best three
		ScoreEpsilon       = 1e-7,
		StrokeMoveFactors  = { 0.85, 0.92, 1.08, 1.18 },
		BoostMoves         = { -0.5, -0.2, -0.05, 0.05, 0.2, 0.5 },
		CompressionMoves   = { -1.5, -0.5, -0.1, 0, 0.1, 0.5, 1.5 },
		BoreMoves          = { -0.5, -0.1, 0.1, 0.5 },
	},
	References = {
		-- Normalisation points for slider penalties. They are ranking references, not caps.
		SizeGoodLPerKW  = 0.45, -- est.; a compact boosted petrol engine is near this
		SizeBadLPerKW   = 2.2,  -- est.; a slow NA diesel is near this
		MassGoodKgPerKW = 0.35, -- est.
		MassBadKgPerKW  = 2.0,  -- est.
	},
	Sliders = {
		Size        = 0.55,
		Weight      = 0.55,
		Price       = 0.45,
		Efficiency  = 0.45,
		Reliability = 0.45,
	},
	-- Small even when every slider is zero: breaks otherwise exact ties towards plausible,
	-- serviceable engines instead of extreme parameter corners. Kept small enough that moving
	-- a slider always dominates it.
	Baseline = {
		Price       = 0.010,
		Efficiency  = 0.005,
		Reliability = 0.005,
		Weight      = 0.015,
		Size        = 0.010,
		Geometry    = 0.020,
		RPM         = 0.025, -- soft plausibility centre, used only when the player gives no rpm target
	},
	ReferenceRPM = { -- the redlines of the torque-curve templates in motor_piston.lua
		PetrolNA       = 6500,
		PetrolBoosted  = 7500,
		DieselNA       = 3800,
		DieselBoosted  = 4000,
	},
	Price = { -- est. complexity index, roughly 1-5; replaced by the P7 bill of materials later
		Base             = 1.0,
		PerCylinder      = 0.06,
		PerValveCylinder = 0.015,
		Layout           = { Single = -0.2, I = 0, B = 0.1, V = 0.2, W = 0.5, R = 0.4 },
		Delivery         = { Carburettor = 0, PortInjection = 0.15, DirectInjection = 0.3,
			Indirect = 0.05, Direct = 0.2, CommonRail = 0.4 },
		Aspiration       = { NA = 0, Turbo = 0.45, Supercharged = 0.35 },
		Intercooler      = 0.12,
		Block            = { Iron = 0, Aluminium = 0.18 },
		Cooling          = { Fins = 0, Air = 0.08, Liquid = 0.22 },
		FuelGradeSpan    = 0.18, -- over 87..100 octane
		CompressionSpan  = 0.15, -- over ratios 8..24
		Min              = 0.8,
		Max              = 5.0,
	},
	Efficiency = { -- est. penalty in 0..1; there is no fuel-consumption field in the Piston Spec yet
		PetrolBase       = 0.10,
		MultifuelBase    = 0.05,
		CompressionTerm  = 0.35,
		CompressionGamma = 0.4,  -- same thermodynamic exponent as the piston torque model
		CompressionMin   = 5,
		CompressionMax   = 24,
		TwoStroke        = 0.18,
		Delivery         = { Carburettor = 0.08, PortInjection = 0.03, DirectInjection = 0,
			Indirect = 0.10, Direct = 0.03, CommonRail = 0 },
		TurboPerBar      = 0.01,
		Supercharger     = 0.08,
		IntercoolerGain  = 0.02,
	},
	Reliability = { -- est. heat/stress penalty in 0..1
		SpecificPowerLow  = 40,  -- kW/L and below: unstressed
		SpecificPowerHigh = 130, -- kW/L and above: highly stressed
		SpecificPowerTerm = 0.45,
		BoostTerm         = 0.20,
		Supercharger      = 0.05,
		TwoStroke         = 0.10,
		CompressionTerm   = 0.10,
		ValveTerm         = 0.05,
		CylinderTerm      = 0.08,
		Cooling           = { Liquid = 0, Air = 0.08, Fins = 0.18 },
	},
	Geometry = { -- est. plausibility tie-break, not a rule: bore/stroke ratios outside this range
		RatioLow  = 0.75,
		RatioHigh = 1.4,
	},
}

local abs   = math.abs
local max   = math.max
local min   = math.min
local sqrt  = math.sqrt
local floor = math.floor
local log   = math.log
local huge  = math.huge

local function IsNumber( Value )
	return type( Value ) == "number" and Value == Value and Value ~= huge and Value ~= -huge
end

local function Clamp( Value, Lo, Hi )
	if Value < Lo then return Lo end
	if Value > Hi then return Hi end
	return Value
end

local function Copy( Source )
	local Out = {}
	for Key, Value in pairs( Source ) do Out[Key] = Value end
	return Out
end

local function Normalize01( Value, Good, Bad )
	if Bad == Good then return 0 end
	return Clamp( ( Value - Good ) / ( Bad - Good ), 0, 1 )
end

local function StepDecimals( Step )
	local Decimals = 0
	while Decimals < 6 and abs( Step * 10 ^ Decimals - floor( Step * 10 ^ Decimals + 0.5 ) ) > 1e-6 do
		Decimals = Decimals + 1
	end
	return Decimals
end

-- Snap to the same grid the editor exposes. ClampParams intentionally enforces only dynamic
-- grids today, so design mode applies the declared static Steps itself.
local function SnapNumber( Value, Min, Max, Step )
	if IsNumber( Min ) then Value = max( Value, Min ) end
	if IsNumber( Max ) then Value = min( Value, Max ) end

	if IsNumber( Step ) and Step > 0 then
		local Base = IsNumber( Min ) and Min or 0
		Value = Base + floor( ( Value - Base ) / Step + 0.5 ) * Step
		if IsNumber( Max ) and Value > Max + 1e-9 then Value = Value - Step end
		local Power = 10 ^ StepDecimals( Step )
		Value = floor( Value * Power + 0.5 ) / Power
	end
	return Value
end

local function SameNumber( A, B )
	if not IsNumber( A ) or not IsNumber( B ) then return A == B end
	return abs( A - B ) <= 1e-7 * max( 1, max( abs( A ), abs( B ) ) )
end

local function HullLitres( Hull )
	if type( Hull ) ~= "table" or type( Hull.Mins ) ~= "table" or type( Hull.Maxs ) ~= "table" then return nil end
	local X = abs( ( Hull.Maxs.x or 0 ) - ( Hull.Mins.x or 0 ) )
	local Y = abs( ( Hull.Maxs.y or 0 ) - ( Hull.Mins.y or 0 ) )
	local Z = abs( ( Hull.Maxs.z or 0 ) - ( Hull.Mins.z or 0 ) )
	return X * Y * Z * 0.016387064
end

local function BandCentre( Spec )
	if IsNumber( Spec.peakminrpm ) and IsNumber( Spec.peakmaxrpm ) and Spec.peakminrpm > 0 and Spec.peakmaxrpm > 0 then
		return sqrt( Spec.peakminrpm * Spec.peakmaxrpm )
	end
	return Spec.peakpowerrpm
end

local function FieldMap( TypeDef )
	local ByName = {}
	for _, Field in ipairs( TypeDef.Params ) do ByName[Field.Name] = Field end
	return ByName
end

local function FieldState( Field, Params )
	if not ACE.EngineSpec or not ACE.EngineSpec.FieldState then return {} end
	return ACE.EngineSpec.FieldState( Field, Params )
end

-- Numeric limits after a field's dynamic Limits function. A hidden field returns nil.
local function NumberRule( Field, Params )
	local State = FieldState( Field, Params )
	if State == nil then return nil end
	return {
		Min  = State.Min or Field.Min,
		Max  = State.Max or Field.Max,
		Step = State.Step or Field.Step,
	}
end

local function EnumOptions( Field, Params )
	local State = FieldState( Field, Params )
	if State == nil then return nil end
	return State.Options or Field.Options or {}
end

local function ValuesEqual( A, B )
	if type( A ) == "number" or type( B ) == "number" then return SameNumber( A, B ) end
	return A == B
end

local function ValueIn( Value, List )
	for _, Item in ipairs( List ) do
		if ValuesEqual( Item, Value ) then return true end
	end
	return false
end

local function PushUnique( List, Seen, Value )
	local Key = tostring( Value )
	if Seen[Key] then return end
	Seen[Key] = true
	List[#List + 1] = Value
end

-- Target input compatibility: the implementation accepts the concise names from the menu brief
-- (Power, RpmMin, Sliders.Weight) and the contract names (PowerKW, RPMMin, Weights.Mass).
local function ReadTargets( Input )
	if type( Input ) ~= "table" then error( "ACE.EngineDesign.Design: Targets must be a table", 3 ) end

	local Power = Input.Power or Input.PowerKW
	if not IsNumber( Power ) or Power <= 0 then
		error( "ACE.EngineDesign.Design: a positive Power target in kW is required", 3 )
	end

	local RpmMin = Input.RpmMin or Input.RPMMin
	local RpmMax = Input.RpmMax or Input.RPMMax
	local Range  = Input.RpmRange or Input.RPMRange
	if type( Range ) == "table" then
		RpmMin = RpmMin or Range.Min or Range[1]
		RpmMax = RpmMax or Range.Max or Range[2]
	end

	local RawSliders = Input.Sliders or Input.Weights or {}
	local function Slider( ... )
		for _, Name in ipairs( { ... } ) do
			if IsNumber( RawSliders[Name] ) then return Clamp( RawSliders[Name], 0, 1 ) end
		end
		return 0
	end

	local Fixed = {}
	for Key, Value in pairs( Input.Fixed or {} ) do Fixed[Key] = Value end

	local Out = {
		Type       = Input.Type or "Piston",
		PowerKW    = Power,
		Torque     = Input.Torque or Input.TorqueNm,
		RPMMin     = RpmMin,
		RPMMax     = RpmMax,
		Fuel       = Input.Fuel,
		Aspiration = Input.Aspiration,
		Sliders    = {
			Size        = Slider( "Size" ),
			Weight      = Slider( "Weight", "Mass" ),
			Price       = Slider( "Price" ),
			Efficiency  = Slider( "Efficiency" ),
			Reliability = Slider( "Reliability", "Heat" ),
		},
		Fixed = Fixed,
	}

	if Out.Fuel ~= nil then
		if Fixed.Fuel ~= nil and Fixed.Fuel ~= Out.Fuel then
			error( "ACE.EngineDesign.Design: Fuel and Fixed.Fuel disagree", 3 )
		end
		Fixed.Fuel = Out.Fuel
	end
	if Out.Aspiration ~= nil then
		if Fixed.Aspiration ~= nil and Fixed.Aspiration ~= Out.Aspiration then
			error( "ACE.EngineDesign.Design: Aspiration and Fixed.Aspiration disagree", 3 )
		end
		Fixed.Aspiration = Out.Aspiration
	end

	if IsNumber( Out.Torque ) and Out.Torque <= 0 then Out.Torque = nil end
	if IsNumber( Out.RPMMin ) and Out.RPMMin <= 0 then Out.RPMMin = nil end
	if IsNumber( Out.RPMMax ) and Out.RPMMax <= 0 then Out.RPMMax = nil end
	if IsNumber( Out.RPMMin ) and IsNumber( Out.RPMMax ) and Out.RPMMax < Out.RPMMin then
		Out.RPMMin, Out.RPMMax = Out.RPMMax, Out.RPMMin
	end

	return Out
end

local function ValidateFixed( Fixed, Fields )
	for Name in pairs( Fixed ) do
		if not Fields[Name] then
			error( "ACE.EngineDesign.Design: Fixed." .. tostring( Name ) .. " is not a parameter of this motor type", 3 )
		end
	end
end

local function PriceProxy( Params, ActualCylinders )
	local Cost  = EngineDesign.Tuning.Price
	local Valves = IsNumber( Params.Valves ) and Params.Valves or 4
	local Cyl    = max( 1, ActualCylinders or Params.Cylinders or 1 )
	local Grade  = IsNumber( Params.FuelGrade ) and Params.FuelGrade or 87
	local Comp   = IsNumber( Params.Compression ) and Params.Compression or 8

	local Price = Cost.Base + Cost.PerCylinder * Cyl + Cost.PerValveCylinder * Valves * Cyl
	Price = Price + ( Cost.Layout[Params.Layout] or 0 )
	Price = Price + ( Cost.Delivery[Params.Delivery] or 0.2 )
	Price = Price + ( Cost.Aspiration[Params.Aspiration] or 0 )
	if Params.Intercooler then Price = Price + Cost.Intercooler end
	Price = Price + ( Cost.Block[Params.Block] or 0 )
	Price = Price + ( Cost.Cooling[Params.Cooling] or 0 )
	Price = Price + Clamp( ( Grade - 87 ) / 13, 0, 1 ) * Cost.FuelGradeSpan
	Price = Price + Clamp( ( Comp - 8 ) / 16, 0, 1 ) * Cost.CompressionSpan
	return Price
end

-- The piston resolver retards knock-limited petrol instead of changing the input parameter.
-- Its note carries the effective ratio; proxies that represent heat or fuel use must use that
-- effective ratio, not credit the engine for compression it cannot actually run.
local function EffectiveCompression( Params, Spec )
	local Compression = Params.Compression or 10
	if type( Spec.notes ) ~= "table" then return Compression end
	for _, Note in ipairs( Spec.notes ) do
		local Retarded = Note:match( "the engine retards to (%d+%.?%d*)" )
		if Retarded then return tonumber( Retarded ) or Compression end
	end
	return Compression
end

local function EfficiencyPenalty( Params, Compression )
	local Efficiency = EngineDesign.Tuning.Efficiency
	local Fuel       = Params.Fuel or "Petrol"
	local Penalty    = Fuel == "Petrol" and Efficiency.PetrolBase or ( Fuel == "Multifuel" and Efficiency.MultifuelBase or 0 )
	local Comp       = IsNumber( Compression ) and Compression or Params.Compression or Efficiency.CompressionMin

	-- Thermal efficiency in the piston model rises as 1 - CR^-0.4. Normalise that rise over
	-- the editor's compression range instead of treating every ratio past an arbitrary "ideal"
	-- as equally good.
	local function Thermal( Ratio ) return 1 - Ratio ^ -Efficiency.CompressionGamma end
	local Lo = Thermal( Efficiency.CompressionMin )
	local Hi = Thermal( Efficiency.CompressionMax )
	Penalty = Penalty + Clamp( ( Hi - Thermal( Clamp( Comp, Efficiency.CompressionMin, Efficiency.CompressionMax ) ) ) / ( Hi - Lo ), 0, 1 ) * Efficiency.CompressionTerm
	if Params.Strokes == 2 then Penalty = Penalty + Efficiency.TwoStroke end
	Penalty = Penalty + ( Efficiency.Delivery[Params.Delivery] or 0.03 )
	if Params.Aspiration == "Supercharged" then Penalty = Penalty + Efficiency.Supercharger end
	if Params.Aspiration ~= "NA" then Penalty = Penalty + ( Params.Boost or 0 ) * Efficiency.TurboPerBar end
	if Params.Intercooler then Penalty = Penalty - Efficiency.IntercoolerGain end
	return Clamp( Penalty, 0, 1 )
end

local function ReliabilityPenalty( Params, Spec, Compression )
	local Reliability = EngineDesign.Tuning.Reliability
	local Disp        = IsNumber( Spec.displacement ) and max( Spec.displacement, 0.001 ) or 1
	local Specific    = ( Spec.peakpower or 0 ) / Disp
	local Penalty     = Normalize01( Specific, Reliability.SpecificPowerLow, Reliability.SpecificPowerHigh ) * Reliability.SpecificPowerTerm

	if Params.Aspiration ~= "NA" then
		Penalty = Penalty + Clamp( ( Params.Boost or 0 ) / 3, 0, 1 ) * Reliability.BoostTerm
		if Params.Aspiration == "Supercharged" then Penalty = Penalty + Reliability.Supercharger end
	end
	if Params.Strokes == 2 then Penalty = Penalty + Reliability.TwoStroke end
	Penalty = Penalty + Clamp( ( ( Compression or Params.Compression or 10 ) - 10 ) / 8, 0, 1 ) * Reliability.CompressionTerm
	Penalty = Penalty + Clamp( ( ( Params.Valves or 4 ) - 2 ) / 3, 0, 1 ) * Reliability.ValveTerm
	Penalty = Penalty + Clamp( ( Spec.cylinders or Params.Cylinders or 1 ) / 27, 0, 1 ) * Reliability.CylinderTerm
	Penalty = Penalty + ( Reliability.Cooling[Params.Cooling] or 0 )
	return Clamp( Penalty, 0, 1 )
end

local function GeometryPenalty( Params )
	if not IsNumber( Params.Bore ) or Params.Bore <= 0 or not IsNumber( Params.Stroke ) then return 0 end
	local Ratio = Params.Stroke / Params.Bore
	local Geo   = EngineDesign.Tuning.Geometry
	if Ratio < Geo.RatioLow then return Clamp( ( Geo.RatioLow - Ratio ) / ( Geo.RatioLow * 0.5 ), 0, 1 ) end
	if Ratio > Geo.RatioHigh then return Normalize01( Ratio, Geo.RatioHigh, Geo.RatioHigh * 2 ) end
	return 0
end

local function TargetErrors( Spec, Targets )
	local Errors = {}

	Errors.Power = abs( Spec.peakpower / Targets.PowerKW - 1 )

	if IsNumber( Targets.Torque ) and IsNumber( Spec.torque ) and Spec.torque > 0 then
		Errors.Torque = abs( Spec.torque / Targets.Torque - 1 )
	end

	local Actual, Wanted
	if IsNumber( Targets.RPMMin ) and IsNumber( Targets.RPMMax ) then
		Actual, Wanted = BandCentre( Spec ), sqrt( Targets.RPMMin * Targets.RPMMax )
	elseif IsNumber( Targets.RPMMin ) then
		Actual, Wanted = Spec.peakminrpm, Targets.RPMMin
	elseif IsNumber( Targets.RPMMax ) then
		Actual, Wanted = Spec.peakmaxrpm, Targets.RPMMax
	end
	if IsNumber( Actual ) and IsNumber( Wanted ) and Actual > 0 and Wanted > 0 then
		Errors.RPM = abs( log( Actual / Wanted ) )
	end

	return Errors
end

local function ScoreCandidate( Spec, Params, Metrics, Errors, Targets )
	local T = EngineDesign.Tuning.Targets
	local S = EngineDesign.Tuning.Sliders
	local R = EngineDesign.Tuning.References
	local B = EngineDesign.Tuning.Baseline
	local Slider = Targets.Sliders

	local Cost = Errors.Power * T.PowerWeight
	if Errors.Torque then Cost = Cost + Errors.Torque * T.TorqueWeight end
	if Errors.RPM then Cost = Cost + Errors.RPM * T.RPMWeight end

	local SizePenalty = Normalize01( Metrics.SizePerKW, R.SizeGoodLPerKW, R.SizeBadLPerKW )
	local MassPenalty = Normalize01( Metrics.MassPerKW, R.MassGoodKgPerKW, R.MassBadKgPerKW )
	local PricePenalty = Normalize01( Metrics.Price, EngineDesign.Tuning.Price.Min, EngineDesign.Tuning.Price.Max )

	Metrics.SizePenalty        = SizePenalty
	Metrics.MassPenalty        = MassPenalty
	Metrics.PricePenalty       = PricePenalty
	Metrics.GeometryPenalty    = GeometryPenalty( Params )

	Cost = Cost + Slider.Size * S.Size * SizePenalty
	Cost = Cost + Slider.Weight * S.Weight * MassPenalty
	Cost = Cost + Slider.Price * S.Price * PricePenalty
	Cost = Cost + Slider.Efficiency * S.Efficiency * Metrics.EfficiencyPenalty
	Cost = Cost + Slider.Reliability * S.Reliability * Metrics.ReliabilityPenalty

	-- Deterministic tie-breaks towards ordinary, serviceable engines. With no rpm target the
	-- stroke dimension is otherwise free to exploit the shortest redline geometry the editor
	-- allows, so use the redline of the matching torque-curve template as a soft centre. It is
	-- deliberately weak: a real rpm target or a slider benefit can move the design away from it.
	Cost = Cost + B.Price * PricePenalty + B.Efficiency * Metrics.EfficiencyPenalty
	Cost = Cost + B.Reliability * Metrics.ReliabilityPenalty + B.Geometry * Metrics.GeometryPenalty
	Cost = Cost + B.Weight * MassPenalty + B.Size * SizePenalty
	if not ( IsNumber( Targets.RPMMin ) or IsNumber( Targets.RPMMax ) ) then
		local Diesel = Params.Fuel ~= "Petrol"
		local Key = ( Diesel and "Diesel" or "Petrol" ) .. ( Params.Aspiration == "NA" and "NA" or "Boosted" )
		local Reference = EngineDesign.Tuning.ReferenceRPM[Key]
		if IsNumber( Reference ) and IsNumber( Spec.limitrpm ) and Spec.limitrpm > 0 then
			Cost = Cost + B.RPM * abs( log( Spec.limitrpm / Reference ) )
		end
	end

	return 1 / ( 1 + Cost )
end

local function MissesFor( Errors )
	local T = EngineDesign.Tuning.Targets
	local Misses = {}
	if Errors.Power > T.PowerTolerance then Misses[#Misses + 1] = "PowerKW" end
	if Errors.Torque and Errors.Torque > T.TorqueTolerance then Misses[#Misses + 1] = "Torque" end
	if Errors.RPM and Errors.RPM > T.RPMTolerance then Misses[#Misses + 1] = "RPM" end
	return Misses
end

local function MakeContext( TypeDef, Targets )
	local Defaults = ACE.EngineSpec.ClampParams( { Type = Targets.Type } )
	assert( Defaults, "ACE.EngineDesign.Design: ClampParams returned nil for " .. tostring( Targets.Type ) )

	return {
		TypeDef  = TypeDef,
		Fields   = FieldMap( TypeDef ),
		Defaults = Defaults,
		Hard     = Targets.Fixed,
	}
end

local function ParamsMatch( A, B, TypeDef )
	if not A or not B then return false end
	if A.Type ~= B.Type then return false end
	for _, Field in ipairs( TypeDef.Params ) do
		if not ValuesEqual( A[Field.Name], B[Field.Name] ) then return false end
	end
	return true
end

local function NormalizeParams( Ctx, Params )
	if type( Params ) ~= "table" then return nil end

	local Work = Copy( Params )
	Work.Type = Ctx.TypeDef.Id

	-- Quantize declared number steps, then repeat the dynamic clamp. Four passes are enough for
	-- the same dependency chains ClampParams itself uses.
	for _ = 1, 4 do
		local Clean = ACE.EngineSpec.ClampParams( Work )
		if not Clean then return nil end

		local Changed = false
		for _, Field in ipairs( Ctx.TypeDef.Params ) do
			if Field.Kind == "number" then
				local Rule = NumberRule( Field, Clean )
				if Rule then
					local Snapped = SnapNumber( Clean[Field.Name], Rule.Min, Rule.Max, Rule.Step )
					if not ValuesEqual( Snapped, Clean[Field.Name] ) then
						Clean[Field.Name] = Snapped
						Changed = true
					end
				end
			end
		end

		Work = Clean
		if not Changed then break end
	end

	local Final = ACE.EngineSpec.ClampParams( Work )
	if not ParamsMatch( Work, Final, Ctx.TypeDef ) then return nil end

	for Name, Wanted in pairs( Ctx.Hard ) do
		if not ValuesEqual( Final[Name], Wanted ) then return nil end
	end

	return Final
end

local function NumberKey( Value )
	return string.format( "%.4f", Value )
end

local function ParamsKey( Params, TypeDef )
	local Parts = { tostring( Params.Type ) }
	for _, Field in ipairs( TypeDef.Params ) do
		local Value = Params[Field.Name]
		if type( Value ) == "number" then Value = NumberKey( Value ) else Value = tostring( Value ) end
		Parts[#Parts + 1] = Field.Name .. "=" .. Value
	end
	return table.concat( Parts, ";" )
end

local function MetricsFor( Spec, Params )
	local Hull = HullLitres( Spec.hull ) or 0
	local Power = max( Spec.peakpower or 0, 1e-9 )
	local Cylinders = Spec.cylinders or Params.Cylinders
	local Compression = EffectiveCompression( Params, Spec )

	return {
		HullLitres         = Hull,
		SizePerKW          = Hull / Power,
		MassPerKW          = ( Spec.weight or 0 ) / Power,
		Price              = PriceProxy( Params, Cylinders ),
		EffectiveCompression = Compression,
		EfficiencyPenalty  = EfficiencyPenalty( Params, Compression ),
		ReliabilityPenalty = ReliabilityPenalty( Params, Spec, Compression ),
	}
end

local function NewEvaluator( Ctx, Targets )
	local Evaluator = {
		Cache   = {},
		All     = {},
		Resolves = 0,
		Closest = {
			Power  = { Error = huge },
			Torque = { Error = huge },
			RPM    = { Error = huge },
		},
	}

	function Evaluator.Evaluate( Params )
		local Clean = NormalizeParams( Ctx, Params )
		if not Clean then return nil end

		local Key = ParamsKey( Clean, Ctx.TypeDef )
		local Cached = Evaluator.Cache[Key]
		if Cached then return Cached end

		-- In-game a full design is thousands of resolves of several hundred microseconds
		-- each - far too much for one server tick. Run inside a coroutine the search yields
		-- every few resolves, so a driver can spread it across ticks; outside one (the menu,
		-- the locked tests) the coroutine check costs nothing and the run is synchronous.
		Evaluator.Resolves = Evaluator.Resolves + 1
		if coroutine and coroutine.running and coroutine.running() and Evaluator.Resolves % 8 == 0 then
			coroutine.yield()
		end

		local Spec = ACE.EngineSpec.Resolve( nil, Copy( Clean ) )

		local Metrics = MetricsFor( Spec, Clean )
		local Errors  = TargetErrors( Spec, Targets )
		local Entry   = {
			Params   = Clean,
			Spec     = Spec,
			Metrics  = Metrics,
			Errors   = Errors,
			Score    = ScoreCandidate( Spec, Clean, Metrics, Errors, Targets ),
			Misses   = MissesFor( Errors ),
			Key      = Key,
		}

		Evaluator.Cache[Key] = Entry
		Evaluator.All[#Evaluator.All + 1] = Entry

		local Closest = Evaluator.Closest.Power
		if Errors.Power < Closest.Error then
			Closest.Error, Closest.Entry, Closest.Value = Errors.Power, Entry, Spec.peakpower
		end
		if Errors.Torque and Errors.Torque < Evaluator.Closest.Torque.Error then
			Closest = Evaluator.Closest.Torque
			Closest.Error, Closest.Entry, Closest.Value = Errors.Torque, Entry, Spec.torque
		end
		if Errors.RPM and Errors.RPM < Evaluator.Closest.RPM.Error then
			Closest = Evaluator.Closest.RPM
			Closest.Error, Closest.Entry, Closest.Value = Errors.RPM, Entry, BandCentre( Spec )
		end

		return Entry
	end

	-- Evaluates Params, then rescales bore so peakpower lands on the target. The one-step scale
	-- is exact in the Piston model because torque and the Nm/L cap both scale with displacement.
	function Evaluator.FitPower( Params )
		local First = Evaluator.Evaluate( Params )
		if not First then return nil end
		if Ctx.Hard.Bore ~= nil then return First end

		local Power = First.Spec.peakpower
		if not IsNumber( Power ) or Power <= 0 then return First end

		local BoreField = Ctx.Fields.Bore
		if not BoreField then return First end
		local Rule = NumberRule( BoreField, First.Params ) or { Min = BoreField.Min, Max = BoreField.Max, Step = BoreField.Step }
		local Bore = SnapNumber( First.Params.Bore * sqrt( Targets.PowerKW / Power ), Rule.Min, Rule.Max, Rule.Step )

		if ValuesEqual( Bore, First.Params.Bore ) then return First end

		local Adjusted = Copy( First.Params )
		Adjusted.Bore = Bore
		local Second = Evaluator.Evaluate( Adjusted )
		if not Second then return First end

		-- The grid can make the snapped bore marginally worse than an unsnapped boundary value;
		-- keep whichever really is closer rather than trusting the algebra blindly.
		if Second.Errors.Power <= First.Errors.Power then return Second end
		return First
	end

	return Evaluator
end

local function GridNumbers( Min, Max, Step )
	local Out = {}
	if not IsNumber( Min ) or not IsNumber( Max ) or not IsNumber( Step ) or Step <= 0 then return Out end
	for Value = Min, Max + Step * 0.5, Step do
		if Value <= Max + 1e-9 then Out[#Out + 1] = SnapNumber( Value, Min, Max, Step ) end
	end
	return Out
end

local function CylinderValues( Ctx, Params )
	local Field = Ctx.Fields.Cylinders
	if not Field then return { 1 } end
	local Rule = NumberRule( Field, Params )
	if not Rule then return { Field.Default } end -- hidden (Single): only the default survives ClampParams
	return GridNumbers( Rule.Min or 1, Rule.Max or 1, Rule.Step or 1 )
end

local function HardValue( Ctx, Name )
	return Ctx.Hard[Name]
end

local function EnumValues( Ctx, Params, Name )
	local Fixed = HardValue( Ctx, Name )
	if Fixed ~= nil then return { Fixed } end

	local Field = Ctx.Fields[Name]
	if not Field then return {} end
	if Field.Kind == "bool" then
		local State = FieldState( Field, Params )
		if State == nil then return { Field.Default } end
		return { false, true }
	end

	local Options = EnumOptions( Field, Params )
	if not Options then return { Field.Default } end
	local Out = {}
	for _, Option in ipairs( Options ) do Out[#Out + 1] = Option end
	return Out
end

local function OnlyPreferred( Options, Preferred )
	local Out = {}
	for _, Want in ipairs( Preferred ) do
		for _, Option in ipairs( Options ) do
			if ValuesEqual( Option, Want ) then Out[#Out + 1] = Option break end
		end
	end
	if #Out == 0 then
		for _, Option in ipairs( Options ) do Out[#Out + 1] = Option end
	end
	return Out
end

local function PreferredDelivery( Options, Fuel )
	local Preferred
	if Fuel == "Petrol" then Preferred = { "DirectInjection", "PortInjection", "Carburettor" }
	else Preferred = { "CommonRail", "Direct", "Indirect" } end

	for _, Want in ipairs( Preferred ) do
		for _, Option in ipairs( Options ) do
			if Option == Want then return { Want } end
		end
	end
	return Options[1] ~= nil and { Options[1] } or {}
end

local function CoarseValues( Ctx, Params, Name )
	local Fixed = HardValue( Ctx, Name )
	if Fixed ~= nil then return { Fixed } end

	local Field = Ctx.Fields[Name]
	if not Field then return {} end

	if Name == "Cylinders" then return CylinderValues( Ctx, Params ) end

	if Name == "Delivery" then
		return PreferredDelivery( EnumOptions( Field, Params ) or {}, Params.Fuel )
	end

	if Name == "FuelGrade" then
		local State = FieldState( Field, Params )
		if State == nil then return { Field.Default } end
		return { Field.Default }
	end

	if Name == "Compression" then
		local Rule = NumberRule( Field, Params ) or { Min = Field.Min, Max = Field.Max, Step = Field.Step }
		local Seed = EngineDesign.Tuning.Search.CompressionSeed[Params.Fuel] or Field.Default
		return { SnapNumber( Seed, Rule.Min, Rule.Max, Rule.Step ) }
	end

	if Name == "Valves" then
		return OnlyPreferred( EnumOptions( Field, Params ) or {}, EngineDesign.Tuning.Search.CoarseValves )
	end

	if Name == "Strokes" then
		local Options = EnumOptions( Field, Params ) or {}
		return OnlyPreferred( Options, { 4 } )
	end

	if Name == "Boost" then
		local Rule = NumberRule( Field, Params )
		if not Rule then return { Field.Default } end
		if Params.Aspiration == "NA" then return { 0 } end
		local Out, Seen = {}, {}
		for _, Boost in ipairs( EngineDesign.Tuning.Search.CoarseBoosts ) do
			PushUnique( Out, Seen, SnapNumber( Boost, Rule.Min, Rule.Max, Rule.Step ) )
		end
		return Out
	end

	if Name == "Intercooler" then
		local State = FieldState( Field, Params )
		if State == nil then return { Field.Default } end
		return { true }
	end

	if Name == "Block" or Name == "Cooling" then
		return { Field.Default }
	end

	return EnumValues( Ctx, Params, Name )
end

local function StrokeChoices( Ctx, Targets, Fitted )
	local Field = Ctx.Fields.Stroke
	if not Field then return { Fitted.Params.Stroke } end
	if HardValue( Ctx, "Stroke" ) ~= nil then return { Fitted.Params.Stroke } end

	local Rule = NumberRule( Field, Fitted.Params ) or { Min = Field.Min, Max = Field.Max, Step = Field.Step }
	local Out, Seen = {}, {}
	local Bore = Fitted.Params.Bore

	for _, Ratio in ipairs( EngineDesign.Tuning.Search.StrokeRatios ) do
		PushUnique( Out, Seen, SnapNumber( Bore * Ratio, Rule.Min, Rule.Max, Rule.Step ) )
	end

	if IsNumber( Targets.Torque ) then
		for _, Ratio in ipairs( EngineDesign.Tuning.Search.TorqueStrokeRatios ) do
			PushUnique( Out, Seen, SnapNumber( Bore * Ratio, Rule.Min, Rule.Max, Rule.Step ) )
		end
	end

	-- Rpm scales as constant / stroke. One reference resolve therefore gives the stroke that
	-- centres the 90 percent powerband on the requested range.
	if IsNumber( Targets.RPMMin ) or IsNumber( Targets.RPMMax ) then
		local Wanted
		if IsNumber( Targets.RPMMin ) and IsNumber( Targets.RPMMax ) then
			Wanted = sqrt( Targets.RPMMin * Targets.RPMMax )
		else
			Wanted = Targets.RPMMin or Targets.RPMMax
		end

		local Actual = BandCentre( Fitted.Spec )
		local Stroke = Fitted.Params.Stroke
		if IsNumber( Wanted ) and IsNumber( Actual ) and Actual > 0 and IsNumber( Stroke ) and Stroke > 0 then
			PushUnique( Out, Seen, SnapNumber( Stroke * Actual / Wanted, Rule.Min, Rule.Max, Rule.Step ) )
		end
	end

	return Out
end

local function GenerateCoarse( Ctx, Targets, Evaluator )
	local Order = { "Layout", "Cylinders", "Fuel", "Delivery", "FuelGrade", "Compression", "Valves", "Strokes",
		"Aspiration", "Boost", "Intercooler", "Block", "Cooling" }
	local Out = {}

	local function Emit( Params )
		Params.Bore  = HardValue( Ctx, "Bore" ) or Ctx.Defaults.Bore
		Params.Stroke = HardValue( Ctx, "Stroke" ) or Ctx.Defaults.Stroke

		local Fitted = Evaluator.FitPower( Params )
		if not Fitted then return end

		for _, Stroke in ipairs( StrokeChoices( Ctx, Targets, Fitted ) ) do
			local Candidate = Copy( Fitted.Params )
			Candidate.Stroke = Stroke
			local Entry = Evaluator.Evaluate( Candidate )
			if Entry then Out[#Out + 1] = Entry end
		end
	end

	local function Expand( Index, Params )
		if Index > #Order then
			Emit( Params )
			return
		end

		local Name = Order[Index]
		if not Ctx.Fields[Name] then
			Expand( Index + 1, Params )
			return
		end

		for _, Value in ipairs( CoarseValues( Ctx, Params, Name ) ) do
			local Next = Copy( Params )
			Next[Name] = Value
			Expand( Index + 1, Next )
		end
	end

	Expand( 1, { Type = Ctx.TypeDef.Id } )
	return Out
end

local function SortEntries( Entries )
	table.sort( Entries, function( A, B )
		if A.Score ~= B.Score then return A.Score > B.Score end
		return A.Key < B.Key
	end )
end

local function SeedKey( Entry )
	local P = Entry.Params
	return table.concat( {
		tostring( P.Layout ), tostring( P.Cylinders ), tostring( P.Fuel ), tostring( P.Delivery ),
		tostring( P.FuelGrade ), tostring( P.Compression ), tostring( P.Valves ), tostring( P.Strokes ),
		tostring( P.Aspiration ), tostring( P.Boost ), tostring( P.Intercooler ),
	}, "|" )
end

local function SelectSeeds( Coarse )
	local Sorted = {}
	for _, Entry in ipairs( Coarse ) do Sorted[#Sorted + 1] = Entry end
	SortEntries( Sorted )

	local Seeds, Added, Groups = {}, {}, {}
	local Search = EngineDesign.Tuning.Search

	local function Add( Entry )
		if not Entry or Added[Entry.Key] or #Seeds >= Search.DiversitySeeds then return end
		Added[Entry.Key] = true
		Seeds[#Seeds + 1] = Entry
	end

	for I = 1, min( 4, #Sorted ) do Add( Sorted[I] ) end

	-- Keep the best of every layout/fuel/aspiration family. Otherwise a coarse turbo winner can
	-- starve a simpler NA design that refinement would prefer when the price slider is high.
	for _, Entry in ipairs( Sorted ) do
		if #Seeds >= Search.DiversitySeeds then break end
		local P = Entry.Params
		local Group = tostring( P.Layout ) .. "|" .. tostring( P.Fuel ) .. "|" .. tostring( P.Aspiration )
		if not Groups[Group] then
			Groups[Group] = true
			Add( Entry )
		end
	end

	local SeenSeed = {}
	for _, Entry in ipairs( Seeds ) do SeenSeed[SeedKey( Entry )] = true end
	for _, Entry in ipairs( Sorted ) do
		if #Seeds >= Search.RefineSeeds then break end
		local Key = SeedKey( Entry )
		if not SeenSeed[Key] then
			SeenSeed[Key] = true
			Add( Entry )
		end
	end

	return Seeds
end

local function NumericNeighbours( Ctx, Params, Name, Moves, RefitPower )
	if HardValue( Ctx, Name ) ~= nil then return {} end
	local Field = Ctx.Fields[Name]
	if not Field then return {} end
	local Rule = NumberRule( Field, Params )
	if not Rule then return {} end

	local Out, Seen = {}, {}
	for _, Move in ipairs( Moves ) do
		local Value
		if Name == "Stroke" then Value = Params[Name] * Move else Value = Params[Name] + Move end
		Value = SnapNumber( Value, Rule.Min, Rule.Max, Rule.Step )
		if not ValuesEqual( Value, Params[Name] ) then
			local Key = NumberKey( Value )
			if not Seen[Key] then
				Seen[Key] = true
				local Next = Copy( Params )
				Next[Name] = Value
				Out[#Out + 1] = { Params = Next, RefitPower = RefitPower }
			end
		end
	end
	return Out
end

local function EnumNeighbours( Ctx, Params, Name, RefitPower )
	if HardValue( Ctx, Name ) ~= nil then return {} end
	local Field = Ctx.Fields[Name]
	if not Field then return {} end

	local Options
	if Field.Kind == "bool" then
		local State = FieldState( Field, Params )
		if State == nil then return {} end
		Options = { false, true }
	else
		Options = EnumOptions( Field, Params )
	end
	if not Options then return {} end

	local Out = {}
	for _, Option in ipairs( Options ) do
		if not ValuesEqual( Option, Params[Name] ) then
			local Next = Copy( Params )
			Next[Name] = Option
			Out[#Out + 1] = { Params = Next, RefitPower = RefitPower }
		end
	end
	return Out
end

local function CompressionNeighbours( Ctx, Params )
	if HardValue( Ctx, "Compression" ) ~= nil and HardValue( Ctx, "FuelGrade" ) ~= nil then return {} end

	local CompressionField = Ctx.Fields.Compression
	if not CompressionField then return {} end
	local Rule = NumberRule( CompressionField, Params )
	if not Rule then return {} end

	local Compressions, Seen = {}, {}
	if HardValue( Ctx, "Compression" ) ~= nil then
		PushUnique( Compressions, Seen, Params.Compression )
	else
		for _, Move in ipairs( EngineDesign.Tuning.Search.CompressionMoves ) do
			PushUnique( Compressions, Seen, SnapNumber( Params.Compression + Move, Rule.Min, Rule.Max, Rule.Step ) )
		end
	end

	local Grades = { Params.FuelGrade }
	if HardValue( Ctx, "FuelGrade" ) == nil and Ctx.Fields.FuelGrade then
		local GradeOptions = EnumOptions( Ctx.Fields.FuelGrade, Params )
		if GradeOptions and #GradeOptions > 0 then Grades = GradeOptions end
	end

	local Out = {}
	for _, Compression in ipairs( Compressions ) do
		for _, Grade in ipairs( Grades ) do
			if not ValuesEqual( Compression, Params.Compression ) or not ValuesEqual( Grade, Params.FuelGrade ) then
				local Next = Copy( Params )
				Next.Compression = Compression
				Next.FuelGrade = Grade
				Out[#Out + 1] = { Params = Next, RefitPower = true }
			end
		end
	end
	return Out
end

local function AspirationNeighbours( Ctx, Params )
	if HardValue( Ctx, "Aspiration" ) ~= nil then return {} end
	local Field = Ctx.Fields.Aspiration
	if not Field then return {} end

	local Out = {}
	for _, Option in ipairs( EnumOptions( Field, Params ) or {} ) do
		if Option ~= Params.Aspiration then
			local Next = Copy( Params )
			Next.Aspiration = Option
			if Option == "NA" then
				Next.Boost, Next.Intercooler = 0, false
			else
				-- Enter forced induction at a useful middle pressure; the boost coordinate move can
				-- then walk up or down. Entering at zero would make turbo look identical to NA.
				Next.Boost = max( Params.Boost or 0, 1 )
				if Params.Aspiration == "NA" then Next.Intercooler = true end
			end
			Out[#Out + 1] = { Params = Next, RefitPower = true }
		end
	end
	return Out
end

local function FuelNeighbours( Ctx, Params )
	if HardValue( Ctx, "Fuel" ) ~= nil then return {} end
	local Field = Ctx.Fields.Fuel
	if not Field then return {} end

	local Out = {}
	for _, Fuel in ipairs( EnumOptions( Field, Params ) or {} ) do
		if Fuel ~= Params.Fuel then
			local Next = Copy( Params )
			Next.Fuel = Fuel

			-- A fuel switch implies its own fuel system and a sensible compression starting point.
			-- ClampParams would repair a mismatched delivery anyway; choosing the performance option
			-- immediately keeps the coordinate descent out of a needless two-move valley.
			local DeliveryField = Ctx.Fields.Delivery
			if DeliveryField then
				local Options = PreferredDelivery( EnumOptions( DeliveryField, Next ) or {}, Fuel )
				if Options[1] ~= nil then Next.Delivery = Options[1] end
			end
			if HardValue( Ctx, "Compression" ) == nil then
				local CompressionField = Ctx.Fields.Compression
				local Rule = CompressionField and NumberRule( CompressionField, Next )
				if Rule then
					Next.Compression = SnapNumber( EngineDesign.Tuning.Search.CompressionSeed[Fuel] or CompressionField.Default,
						Rule.Min, Rule.Max, Rule.Step )
				end
			end
			Out[#Out + 1] = { Params = Next, RefitPower = true }
		end
	end
	return Out
end

local function NearestIndex( Values, Value )
	local Best, BestDistance = 1, huge
	for Index, Candidate in ipairs( Values ) do
		local Distance = abs( Candidate - Value )
		if Distance < BestDistance then Best, BestDistance = Index, Distance end
	end
	return Best
end

local function CylinderLayoutNeighbours( Ctx, Params )
	local Out = {}

	if HardValue( Ctx, "Cylinders" ) == nil then
		local Values = CylinderValues( Ctx, Params )
		local Index = NearestIndex( Values, Params.Cylinders or Values[1] or 1 )
		for _, Offset in ipairs( { -1, 1 } ) do
			local Value = Values[Index + Offset]
			if Value ~= nil then
				local Next = Copy( Params )
				Next.Cylinders = Value
				Out[#Out + 1] = { Params = Next, RefitPower = true }
			end
		end
	end

	if HardValue( Ctx, "Layout" ) == nil and Ctx.Fields.Layout then
		for _, Layout in ipairs( EnumOptions( Ctx.Fields.Layout, Params ) or {} ) do
			if Layout ~= Params.Layout then
				local Next = Copy( Params )
				Next.Layout = Layout
				local Values = CylinderValues( Ctx, Next )
				if Values[1] ~= nil then
					if HardValue( Ctx, "Cylinders" ) ~= nil then
						Next.Cylinders = HardValue( Ctx, "Cylinders" )
					else
						Next.Cylinders = Values[NearestIndex( Values, Params.Cylinders or Values[1] )]
					end
					Out[#Out + 1] = { Params = Next, RefitPower = true }
				end
			end
		end
	end

	return Out
end

local function TryMoves( Evaluator, Current, Moves )
	local Best = Current
	for _, Move in ipairs( Moves ) do
		local Entry
		if Move.RefitPower then Entry = Evaluator.FitPower( Move.Params ) else Entry = Evaluator.Evaluate( Move.Params ) end
		if Entry and Entry.Score > Best.Score + EngineDesign.Tuning.Search.ScoreEpsilon then Best = Entry end
	end
	return Best
end

-- Coordinate descent over one seed. Every thermodynamic move re-solves bore for the power
-- target; geometry/build moves do not need that second evaluation because they do not change power.
local function RefineEntry( Ctx, Evaluator, Seed )
	local Current = Seed

	for _ = 1, EngineDesign.Tuning.Search.RefineRounds do
		local Improved = false
		local MoveGenerators = {
			function( P ) return NumericNeighbours( Ctx, P, "Stroke", EngineDesign.Tuning.Search.StrokeMoveFactors, false ) end,
			function( P ) return NumericNeighbours( Ctx, P, "Boost", EngineDesign.Tuning.Search.BoostMoves, true ) end,
			function( P ) return CompressionNeighbours( Ctx, P ) end,
			function( P ) return EnumNeighbours( Ctx, P, "Delivery", true ) end,
			function( P ) return EnumNeighbours( Ctx, P, "Valves", true ) end,
			function( P ) return EnumNeighbours( Ctx, P, "Strokes", true ) end,
			function( P ) return AspirationNeighbours( Ctx, P ) end,
			function( P ) return EnumNeighbours( Ctx, P, "Intercooler", true ) end,
			function( P ) return EnumNeighbours( Ctx, P, "Block", false ) end,
			function( P ) return EnumNeighbours( Ctx, P, "Cooling", false ) end,
			function( P ) return FuelNeighbours( Ctx, P ) end,
			function( P ) return CylinderLayoutNeighbours( Ctx, P ) end,
			function( P ) return NumericNeighbours( Ctx, P, "Bore", EngineDesign.Tuning.Search.BoreMoves, false ) end,
		}

		for _, Generate in ipairs( MoveGenerators ) do
			-- Neighbours are generated after every accepted move, not once per round: a move
			-- starts from the current coordinate and must not silently undo an improvement in
			-- another dimension (fuel and delivery, or layout and cylinder count, are coupled).
			local Best = TryMoves( Evaluator, Current, Generate( Current.Params ) )
			if Best ~= Current then
				Current = Best
				Improved = true
			end
		end

		if not Improved then break end
	end

	return Current
end

local function PercentText( Fraction )
	local Percent = Fraction * 100
	if abs( Percent ) >= 10 then return string.format( "%.0f", Percent ) end
	return string.format( "%.1f", Percent )
end

local function AddTargetLines( Lines, Entry, Targets )
	local Spec = Entry.Spec
	local PowerOff = Spec.peakpower / Targets.PowerKW - 1
	if abs( PowerOff ) > 0.005 then
		Lines[#Lines + 1] = PercentText( abs( PowerOff ) ) .. ( PowerOff < 0 and "% short on power" or "% over target power" )
	else
		Lines[#Lines + 1] = "on target power"
	end

	if IsNumber( Targets.Torque ) then
		local TorqueOff = Spec.torque / Targets.Torque - 1
		if abs( TorqueOff ) > 0.01 then
			Lines[#Lines + 1] = PercentText( abs( TorqueOff ) ) .. ( TorqueOff < 0 and "% short on torque" or "% over target torque" )
		else
			Lines[#Lines + 1] = "on target torque"
		end
	end

	if IsNumber( Targets.RPMMin ) or IsNumber( Targets.RPMMax ) then
		local Wanted
		if IsNumber( Targets.RPMMin ) and IsNumber( Targets.RPMMax ) then Wanted = sqrt( Targets.RPMMin * Targets.RPMMax )
		else Wanted = Targets.RPMMin or Targets.RPMMax end
		local Actual = BandCentre( Spec )
		if IsNumber( Wanted ) and IsNumber( Actual ) and Wanted > 0 then
			local RpmOff = Actual / Wanted - 1
			if abs( RpmOff ) > 0.02 then
				Lines[#Lines + 1] = "powerband centre " .. PercentText( abs( RpmOff ) ) .. ( RpmOff < 0 and "% low" or "% high" )
			else
				Lines[#Lines + 1] = "powerband in the requested rpm range"
			end
		end
	end
end

local function Extreme( Entries, Metric, WantMin )
	local Best, BestValue
	for _, Entry in ipairs( Entries ) do
		local Value = Entry.Spec[Metric]
		if IsNumber( Value ) and ( not Best or ( WantMin and Value < BestValue ) or ( not WantMin and Value > BestValue ) ) then
			Best, BestValue = Entry, Value
		end
	end
	return Best, BestValue
end

local function AddComparisonLines( Lines, Entry, Entries )
	if #Entries < 2 then return end

	local Lightest, LightestWeight = Extreme( Entries, "weight", true )
	local Heaviest, HeaviestWeight = Extreme( Entries, "weight", false )
	if Lightest and Heaviest and HeaviestWeight > LightestWeight * 1.08 then
		if Entry == Lightest then
			Lines[#Lines + 1] = PercentText( 1 - LightestWeight / HeaviestWeight ) .. "% lighter than the heaviest pick"
		elseif Entry == Heaviest then
			Lines[#Lines + 1] = PercentText( HeaviestWeight / LightestWeight - 1 ) .. "% heavier than the lightest pick"
		end
	end

	local function HullOf( Item ) return Item.Metrics.HullLitres or 0 end
	local Smallest, Largest = Entries[1], Entries[1]
	for _, Item in ipairs( Entries ) do
		if HullOf( Item ) < HullOf( Smallest ) then Smallest = Item end
		if HullOf( Item ) > HullOf( Largest ) then Largest = Item end
	end
	if HullOf( Largest ) > HullOf( Smallest ) * 1.08 and HullOf( Smallest ) > 0 then
		if Entry == Smallest then
			Lines[#Lines + 1] = PercentText( 1 - HullOf( Smallest ) / HullOf( Largest ) ) .. "% smaller than the largest pick"
		elseif Entry == Largest then
			Lines[#Lines + 1] = PercentText( HullOf( Largest ) / HullOf( Smallest ) - 1 ) .. "% larger than the smallest pick"
		end
	end

	local Cheapest, Priciest, Efficient, Thirsty, Calmest, Hottest = Entries[1], Entries[1], Entries[1], Entries[1], Entries[1], Entries[1]
	for _, Item in ipairs( Entries ) do
		if Item.Metrics.Price < Cheapest.Metrics.Price then Cheapest = Item end
		if Item.Metrics.Price > Priciest.Metrics.Price then Priciest = Item end
		if Item.Metrics.EfficiencyPenalty < Efficient.Metrics.EfficiencyPenalty then Efficient = Item end
		if Item.Metrics.EfficiencyPenalty > Thirsty.Metrics.EfficiencyPenalty then Thirsty = Item end
		if Item.Metrics.ReliabilityPenalty < Calmest.Metrics.ReliabilityPenalty then Calmest = Item end
		if Item.Metrics.ReliabilityPenalty > Hottest.Metrics.ReliabilityPenalty then Hottest = Item end
	end

	if Entry == Cheapest and Priciest.Metrics.Price > Cheapest.Metrics.Price * 1.05 then
		Lines[#Lines + 1] = "simplest, cheapest technology of the picks (estimated)"
	elseif Entry == Priciest and Priciest.Metrics.Price > Cheapest.Metrics.Price * 1.05 then
		Lines[#Lines + 1] = "costliest technology of the picks (estimated)"
	end
	if Entry == Efficient and Thirsty.Metrics.EfficiencyPenalty > Efficient.Metrics.EfficiencyPenalty + 0.05 then
		Lines[#Lines + 1] = "best estimated fuel efficiency of the picks"
	end
	if Entry == Calmest and Hottest.Metrics.ReliabilityPenalty > Calmest.Metrics.ReliabilityPenalty + 0.05 then
		Lines[#Lines + 1] = "lowest estimated heat and stress of the picks"
	end
end

local function TradeoffsFor( Entry, Entries, Targets )
	local Lines = {}
	AddTargetLines( Lines, Entry, Targets )
	AddComparisonLines( Lines, Entry, Entries )

	if Entry.Spec.capped and #Entry.Spec.capped > 0 then
		Lines[#Lines + 1] = "torque capped by ACE's torque-per-litre rule"
	end

	return Lines
end

local function GapMessage( Targets, Target, Closest )
	if Target == "power" then
		local Direction = Closest.Value < Targets.PowerKW and "short" or "above it"
		return string.format( "No %s engine within the parameter limits reaches %.6g kW with these fixed choices; the closest design found makes %.6g kW (%s%% %s).",
			Targets.Type, Targets.PowerKW, Closest.Value, PercentText( Closest.Error ), Direction )
	end
	if Target == "torque" then
		local Direction = Closest.Value < Targets.Torque and "short" or "above it"
		return string.format( "No %s engine within the parameter limits reaches %.6g Nm with these fixed choices; the closest design found makes %.6g Nm (%s%% %s).",
			Targets.Type, Targets.Torque, Closest.Value, PercentText( Closest.Error ), Direction )
	end

	return string.format( "No %s engine within the parameter limits centres its powerband on the requested rpm range; the closest centre found is %.0f rpm (%s%% off).",
		Targets.Type, Closest.Value or 0, PercentText( Closest.Error ) )
end

local function ImpossibleReport( Targets, Evaluator )
	local T = EngineDesign.Tuning.Targets
	local Power = Evaluator.Closest.Power
	if Power.Entry and Power.Error > T.PowerTolerance then
		return { target = "power", closest = Power.Value, message = GapMessage( Targets, "power", Power ) }
	end

	if IsNumber( Targets.Torque ) then
		local Torque = Evaluator.Closest.Torque
		if Torque.Entry and Torque.Error > T.TorqueTolerance then
			return { target = "torque", closest = Torque.Value, message = GapMessage( Targets, "torque", Torque ) }
		end
	end

	if IsNumber( Targets.RPMMin ) or IsNumber( Targets.RPMMax ) then
		local RPM = Evaluator.Closest.RPM
		if RPM.Entry and RPM.Error > T.RPMTolerance then
			return { target = "rpm", closest = RPM.Value, message = GapMessage( Targets, "rpm", RPM ) }
		end
	end

	return nil
end

-- True when A is no worse than B on every target and every slider metric, and better in at
-- least one. Dominated params (for example compression above the knock limit, which costs more
-- but runs exactly like the lower ratio) are never useful as one of the three answers.
local function Dominates( A, B )
	local Eps = 1e-9
	local Better = false

	local function Pair( Av, Bv )
		if not IsNumber( Av ) or not IsNumber( Bv ) then return true end
		if Av > Bv + Eps then return false end
		if Av < Bv - Eps then Better = true end
		return true
	end

	if not Pair( A.Errors.Power, B.Errors.Power ) then return false end
	if A.Errors.Torque or B.Errors.Torque then
		if not Pair( A.Errors.Torque or huge, B.Errors.Torque or huge ) then return false end
	end
	if A.Errors.RPM or B.Errors.RPM then
		if not Pair( A.Errors.RPM or huge, B.Errors.RPM or huge ) then return false end
	end

	if not Pair( A.Spec.weight or huge, B.Spec.weight or huge ) then return false end
	if not Pair( A.Metrics.HullLitres or huge, B.Metrics.HullLitres or huge ) then return false end
	if not Pair( A.Metrics.Price, B.Metrics.Price ) then return false end
	if not Pair( A.Metrics.EfficiencyPenalty, B.Metrics.EfficiencyPenalty ) then return false end
	if not Pair( A.Metrics.ReliabilityPenalty, B.Metrics.ReliabilityPenalty ) then return false end
	return Better
end

local function CloseEnough( A, B, Tolerance )
	if not IsNumber( A ) or not IsNumber( B ) then return A == B end
	return abs( A / max( B, 1e-9 ) - 1 ) <= Tolerance
end

-- The menu's three answers are alternatives, not three copies of one engine with a different
-- cooling checkbox or an ineffective octane/compression combination. Entries this close in both
-- concept and resolved outcome are collapsed; the lower-scored one is only a fallback.
local function SameDesign( A, B )
	local P, Q = A.Params, B.Params
	if P.Layout ~= Q.Layout or P.Cylinders ~= Q.Cylinders or P.Fuel ~= Q.Fuel or P.Aspiration ~= Q.Aspiration or P.Strokes ~= Q.Strokes then
		return false
	end
	return CloseEnough( A.Spec.weight, B.Spec.weight, 0.05 )
		and CloseEnough( A.Metrics.HullLitres, B.Metrics.HullLitres, 0.05 )
		and CloseEnough( A.Spec.limitrpm, B.Spec.limitrpm, 0.03 )
end

local function FinishDesign( Targets, Evaluator )
	local Sorted = {}
	for _, Entry in ipairs( Evaluator.All ) do Sorted[#Sorted + 1] = Entry end
	SortEntries( Sorted )

	local Pool = {}
	for _, Entry in ipairs( Sorted ) do
		if #Pool >= EngineDesign.Tuning.Search.ResultPool then break end

		local Dominated = false
		for _, Other in ipairs( Pool ) do
			if Dominates( Other, Entry ) then
				Dominated = true
				break
			end
		end

		if not Dominated then Pool[#Pool + 1] = Entry end
	end

	local Best, Deferred = {}, {}
	for _, Entry in ipairs( Pool ) do
		if #Best >= 3 then break end

		local Duplicate = false
		for _, Chosen in ipairs( Best ) do
			if SameDesign( Entry, Chosen ) then
				Duplicate = true
				break
			end
		end

		if Duplicate then Deferred[#Deferred + 1] = Entry else Best[#Best + 1] = Entry end
	end

	-- A narrow parameter space (many Fixed values) may not contain three distinct designs.
	-- Then the close copies are better than returning fewer answers.
	for _, Entry in ipairs( Deferred ) do
		if #Best >= 3 then break end
		Best[#Best + 1] = Entry
	end

	local Results = {}
	for _, Entry in ipairs( Best ) do
		Results[#Results + 1] = {
			Params    = Entry.Params,
			Spec      = Entry.Spec,
			Score     = Entry.Score,
			Tradeoffs = TradeoffsFor( Entry, Best, Targets ),
			Misses    = Entry.Misses,
			Metrics   = Entry.Metrics,
		}
	end

	local Result = {
		best       = Results,
		impossible = ImpossibleReport( Targets, Evaluator ),
		candidates = #Evaluator.All,
		resolves   = Evaluator.Resolves,
	}

	if #Results == 0 then
		Result.impossible = Result.impossible or {
			target = "params",
			closest = nil,
			message = "No parameter combination satisfies the fixed choices within this motor type's limits.",
		}
	end

	return Result
end

-- A motor type that knows how to seed itself (contracts section 3) uses those options directly.
-- The shared scoring, impossible-target reporting and best-three output stay the same.
local function DesignFromTypeOptions( TypeDef, Targets )
	local Ctx = MakeContext( TypeDef, Targets )
	local Evaluator = NewEvaluator( Ctx, Targets )
	local Ok, Options = pcall( TypeDef.Design.Options, Targets )
	if not Ok then error( "ACE.EngineDesign.Design: " .. Targets.Type .. " Design.Options failed: " .. tostring( Options ), 3 ) end

	for _, Item in ipairs( type( Options ) == "table" and Options or {} ) do
		local Params = type( Item ) == "table" and ( Item.Params or Item ) or nil
		if type( Params ) == "table" then
			local Candidate = Copy( Params )
			Candidate.Type = Candidate.Type or Targets.Type
			Evaluator.Evaluate( Candidate )
		end
	end

	return FinishDesign( Targets, Evaluator )
end

--- Designs an engine from performance targets.
-- The returned table has `best` (up to three entries, each with Params, Spec, Score, Tradeoffs,
-- Misses and solver Metrics) and `impossible` (nil, or { target, closest, message }). Power is
-- required; torque, rpm band, fuel, aspiration and sliders are optional. `Fixed` locks Params.
-- @param Targets table Player targets (see the module header and contracts section 7).
-- @return table Design result.
function EngineDesign.Design( Targets )
	Targets = ReadTargets( Targets )

	local TypeDef = ACE.MotorTypes and ACE.MotorTypes[Targets.Type]
	if not TypeDef then error( "ACE.EngineDesign.Design: unknown motor type " .. tostring( Targets.Type ), 2 ) end
	ValidateFixed( Targets.Fixed, FieldMap( TypeDef ) )

	if TypeDef.Design and type( TypeDef.Design.Options ) == "function" then
		return DesignFromTypeOptions( TypeDef, Targets )
	end

	if Targets.Type ~= "Piston" then
		error( "ACE.EngineDesign.Design: motor type " .. tostring( Targets.Type ) .. " has no Design.Options and no built-in solver", 2 )
	end

	local Ctx = MakeContext( TypeDef, Targets )
	local Evaluator = NewEvaluator( Ctx, Targets )
	local Coarse = GenerateCoarse( Ctx, Targets, Evaluator )

	for _, Seed in ipairs( SelectSeeds( Coarse ) ) do
		RefineEntry( Ctx, Evaluator, Seed )
	end

	return FinishDesign( Targets, Evaluator )
end

--- Compatibility spelling for the draft contract. It returns the full result table, not only
-- the best-list, because impossible-target reporting is part of the solver's required output.
-- @param Targets table Player targets.
-- @return table Design result, as for ACE.EngineDesign.Design.
function EngineDesign.Solve( Targets )
	return EngineDesign.Design( Targets )
end
