--[[
	The Turbine motor type: a free power turbine turboshaft built from its shaft power class.
	Contract: docs/engines/contracts.md sections 2-4. The gas generator thermodynamics stay inside
	the mobility model (engine_model.lua kinds.turbine: spool time constant, idle spool fraction,
	free power turbine behaviour); this file only sizes the machine.

	Pure: shared realm, no entities, no net, no GMod globals beyond ACE.*, so it loads in plain
	LuaJIT for tests (tests/lua/ace_motor_turbine_luajit_selftest.lua). Everything marked "est." has
	no source yet and is a named constant for that reason.

	Torque curve: a free power turbine's output torque falls about linearly with output speed at
	fixed gas-generator power (the same assumption engine_model.lua makes when it extends the curve
	below idle). The curve is anchored so that the rated power arrives at the rated rpm:
		T(w) / T_rated = StallRatio - (StallRatio - 1) * w / w_rated
	which the scan in Engine.Build then reads back as the peak figures. StallRatio anchors:
	Honeywell AGT1500 peak torque 5,355 N·m vs 3,501 N·m rated (1,100 kW at 3,000 rpm), ratio 1.53
	(Forecast International; Gas Turbine World, cited in engine_model.lua). Ground turbines keep the
	higher stall backup of ACE's stock ground turbines (est.).

	Mass: power law in log space over helicopter turboshafts:
		Rolls-Royce M250-C30      ~485 kW (650 shp class), 115 kg  (EASA TCDS IM.E.109)
		GE T700-GE-700           1,210 kW, 198 kg  (Wikipedia, citing FAA TCDS E8NE)
		Safran RTM322-01/1       1,611 kW, 255 kg  (Wikipedia / EASA TCDS E.009)
		kg = 1.11 * kW ^ 0.75    (aero duty; passes through M250 exactly, +15% T700, +10% RTM322)
	Ground duty multiplies by GroundMassK: the AGT1500 is 1,100 kg where the aero fit gives 211 kg
	(5.2x), but that figure includes the reduction gearbox and heavy-duty ancillaries, and in ACE
	the gearbox is a separate entity — the factor here is half the ratio (est.).
]]

ACE = ACE or {}

-- Curve anchors (est., see the header)
local StallRatio   = { Aero = 1.6, Ground = 2.0 }
local RatedFrac    = 1.0    -- turboshafts are rated at maximum output speed (AGT1500: 1,100 kW at its 3,000 rpm max)
local IdleFrac     = 0.15   -- output idle as a fraction of the limit; the gas generator idles, not the output shaft (game convention, follows the stock turbines)

-- Mass fit (see the header)
local MassAero     = 1.11
local MassExp      = 0.75
local GroundMassK  = 2.5    -- est., see the header

-- Flywheel mass: linear fit over the stock ACE turbines, 2.3 / 3.4 / 8.4 at 660 / 975 / 2,388 N·m (exact).
local FlywheelK    = 0.0035

-- Model sizing: geometric scale (P / P_ref) ^ (1/3) per size class, clamped like the piston models.
local Classes = {
	{ Model = "models/engines/gasturbine_s.mdl", TransModel = "models/engines/turbine_s.mdl", RefKW = 150,
		Mins = { -21.31, -9.5, -8.447 }, Maxs = { 25.44, 9.5, 16.58 }, Sound = "acf_engines/turbine_small.wav" },
	{ Model = "models/engines/gasturbine_m.mdl", TransModel = "models/engines/turbine_m.mdl", RefKW = 600,
		Mins = { -31.84, -14.25, -12.67 }, Maxs = { 38.16, 14.25, 24.74 }, Sound = "acf_engines/turbine_medium.wav" },
	{ Model = "models/engines/gasturbine_l.mdl", TransModel = "models/engines/turbine_l.mdl", RefKW = 1400,
		Mins = { -42.37, -19, -16.89 }, Maxs = { 50.88, 19, 32.91 }, Sound = "acf_engines/turbine_large.wav" },
}
local ClassEdges = { 350, 900 } -- kW: below the first is small, below the second medium, else large
local MinScale, MaxScale = 0.5, 3 -- the same clamp ACE.EngineModel.Scale applies to piston engines
local HullFill     = 0.6  -- the bare machine's share of its bounding hull, a cylinder in a box (est.)

local function Clamp( V, Lo, Hi ) return V < Lo and Lo or ( V > Hi and Hi or V ) end
local function Round( V ) return math.floor( V + 0.5 ) end

local function ClassOf( KW )
	for I, Edge in ipairs( ClassEdges ) do
		if KW < Edge then return Classes[I] end
	end
	return Classes[#Classes]
end

--- Torque at an output rpm, unnormalised, from the linear torque-speed characteristic.
-- T(w) = T_rated * (StallRatio - (StallRatio - 1) * w / w_rated).
local function TorqueAt( Tr, Sr, Wr, W )
	return Tr * ( Sr - ( Sr - 1 ) * W / Wr )
end

--- The model parts and hull of a turbine of a given power class and output layout.
-- Sized geometrically: volume proportional to power, clamped like the piston models.
-- @param KW number Shaft power in kW.
-- @param Side boolean Whether the output points to the side (transaxial).
-- @return table Parts, table Hull, number Size applied scale, number SizeRaw before clamping, table Class
local function PartsFor( KW, Side )
	local Class   = ClassOf( KW )
	local SizeRaw = ( KW / Class.RefKW ) ^ ( 1 / 3 )
	local Size    = Clamp( SizeRaw, MinScale, MaxScale )

	local Parts = { {
		Model     = Side and Class.TransModel or Class.Model,
		Pos       = { x = 0, y = 0, z = 0 },
		Ang       = { p = 0, y = 0, r = 0 },
		Scale     = { x = Size, y = Size, z = Size },
		SizeScale = Size,
		SizeRaw   = SizeRaw,
	} }

	local Hull = { Mins = {}, Maxs = {} }
	for I, K in ipairs( { "x", "y", "z" } ) do
		Hull.Mins[K] = Class.Mins[I] * Size
		Hull.Maxs[K] = Class.Maxs[I] * Size
	end

	return Parts, Hull, Size, SizeRaw, Class
end

local function Resolve( P )
	local Ground = P.Duty == "Ground"
	local Sr     = StallRatio[P.Duty] or StallRatio.Ground
	local KW     = P.Power
	local Limit  = P.MaxRpm
	local Idle   = Round( IdleFrac * Limit )
	local Wr     = RatedFrac * Limit
	local Tr     = KW * 1000 / ( Wr * math.pi / 30 ) -- rated torque, N·m
	local TIdle  = TorqueAt( Tr, Sr, Wr, Idle )

	-- The 13-point curve over idle..limit, normalised to its in-band peak at idle. Linear in
	-- speed, so the model's below-idle extension lands exactly on the stall torque.
	local Curve = {}
	for I = 1, 13 do
		local Pos = ( I - 1 ) / 12
		Curve[I] = TorqueAt( Tr, Sr, Wr, Idle + Pos * ( Limit - Idle ) ) / TIdle
	end

	-- Peak power of T(w) * w is at half the no-load speed; outside the band the peak is the band end.
	local Wnl   = Sr / ( Sr - 1 ) * Wr
	local Wstar = math.min( math.max( Wnl / 2, Idle ), Limit )
	local PeakPower = TorqueAt( Tr, Sr, Wr, Wstar ) * ( Wstar * math.pi / 30 ) / 1000 -- kW

	local Class    = ClassOf( KW )
	local Size, SizeRaw
	local Mass     = MassAero * KW ^ MassExp * ( Ground and GroundMassK or 1 )
	local PeakTorque = TIdle -- the in-band peak; the spec field is the curve's normalisation

	local Parts, Hull, Size2, SizeRaw2 = PartsFor( KW, P.Output == "Side" )
	Size, SizeRaw = Size2, SizeRaw2

	local Notes = {}
	if Size ~= SizeRaw then
		Notes[#Notes + 1] = string.format(
			"The turbine's model can only be drawn between %g and %g times its reference size: this %d kW turbine is shown at %g.",
			MinScale, MaxScale, Round( KW ), Size )
	end

	local HullIn3 = ( Class.Maxs[1] - Class.Mins[1] ) * ( Class.Maxs[2] - Class.Mins[2] ) * ( Class.Maxs[3] - Class.Mins[3] )

	local Spec = {
		name         = string.format( "%d kW %s turbine", Round( KW ), Ground and "ground" or "aero" ),
		model        = Parts[1].Model,
		parts        = Parts,
		hull         = Hull,
		weight       = Mass,
		torque       = PeakTorque,
		peakpower    = PeakPower,
		peakpowerrpm = Round( Wstar ),
		peaktqrpm    = Idle,
		idlerpm      = Idle,
		peakminrpm   = Idle,
		peakmaxrpm   = Limit,
		limitrpm     = Limit,
		flywheelmass = FlywheelK * PeakTorque,
		iselec       = true, -- wide-band torque delivery, as the stock turbines carry
		istrans      = P.Output == "Side",
		fuel         = "Multifuel",
		enginetype   = Ground and "GroundTurbine" or "Turbine",
		category     = "Turbine",
		sound        = Class.Sound,
		pitch        = 100,
		CoolingArea  = 0.02 * ( KW / 400 ) ^ ( 2 / 3 ), -- little coolant heat: it leaves with the exhaust (est. scaling)
		motorvolume  = HullIn3 * HullFill, -- in³ at reference size; spawn scales it by the clamp ratio
		notes        = Notes,
	}

	local Copy = {}
	for I, V in ipairs( Curve ) do Copy[I] = V end
	Spec.torquecurve = Copy

	return Spec
end

local function Field( Name, Kind, Default, Extra )
	local F = { Name = Name, Kind = Kind, Default = Default }
	for K, V in pairs( Extra or {} ) do F[K] = V end
	return F
end

-- The real machines the Turbine test checks against. Params not listed are defaults.
local Presets = {
	{ Name = "Small aero turboshaft", Params = { Power = 400, Duty = "Aero" } },
	{ Name = "RTM322 class - aero", Params = { Power = 1611, Duty = "Aero", MaxRpm = 20900 } },
	{ Name = "AGT1500 class - ground", Params = { Power = 1100, Duty = "Ground", MaxRpm = 3000 } },
	{ Name = "M250-C30 class - light aero", Params = { Power = 485, Duty = "Aero", MaxRpm = 6000 } },
}

ACE.DefineMotorType( "Turbine", {
	Name   = "Gas turbine",
	Output = "Shaft",
	Params = {
		Field( "Power", "number", 400, { Group = "Output", Min = 30, Max = 2000, Step = 5, Unit = "kW",
			Desc = "Shaft power the turbine is built for, at its rated rpm",
			Help = "A free power turbine keeps making torque as the output shaft slows down, so it pulls hardest at low speed and cannot stall." } ),
		Field( "MaxRpm", "number", 3000, { Title = "Maximum output rpm", Group = "Output", Min = 1500, Max = 20000, Step = 100, Unit = "rpm",
			Desc = "Highest output shaft speed the governor allows",
			Help = "The rated power arrives at this speed; below it the torque multiplies. Tank turbines run a slow output shaft, helicopter turbines a fast one." } ),
		Field( "Duty", "enum", "Ground", { Group = "Build", Labels = { Aero = "Aero", Ground = "Ground" },
			Options = { "Aero", "Ground" },
			Desc = "What the turbine is built for",
			Help = "Aero turbines are built light. Ground turbines carry filters and heavy-duty parts: heavier, but with stronger torque backup at low speed." } ),
		Field( "Output", "enum", "Rear", { Group = "Build", Labels = { Rear = "Rear", Side = "Side (transaxial)" },
			Options = { "Rear", "Side" },
			Desc = "Where the output shaft points",
			Help = "A side output suits a transaxle layout, with the gearbox beside the engine." } ),
	},
	GroupHelp = {
		Output = "The power the turbine makes and how fast its output shaft turns. Turbines cannot stall: torque rises as the shaft slows.",
		Build = "What the turbine is built for and where its output points. Aero is light, ground is tough and torque-rich.",
	},
	Presets = Presets,
	Resolve = Resolve,
	-- Design-mode seeds (contracts section 7): the power target maps onto the Power parameter
	-- one to one, so the choice the solver actually makes is the duty and the output speed.
	-- Both duties are offered because the tradeoff is real: aero is lighter, ground pulls
	-- harder at low shaft speed. A slow and a fast output shaft cover the torque/rpm spread.
	Design = {
		Options = function( Targets )
			local function Snap( Value, Step, Lo, Hi )
				return math.max( Lo, math.min( Hi, math.floor( Value / Step + 0.5 ) * Step ) )
			end

			local KW = Snap( Targets.PowerKW or 400, 5, 30, 2000 )
			local Rpms
			if Targets.RPMMax then
				Rpms = { Snap( Targets.RPMMax, 100, 1500, 20000 ) }
			else
				Rpms = { 3000, 6000 }
			end

			local Out = {}
			for _, Duty in ipairs( { "Ground", "Aero" } ) do
				for _, Rpm in ipairs( Rpms ) do
					Out[#Out + 1] = { Params = { Type = "Turbine", Power = KW, MaxRpm = Rpm, Duty = Duty, Output = "Rear" } }
				end
			end
			return Out
		end,
	},
	Model = function( P )
		local Parts, Hull = PartsFor( P.Power or 400, P.Output == "Side" )
		return Parts, Hull
	end,
	-- Highest real figure in the data (RTM322-01/9, 1,611 kW at 232 kg = 6.9 kW/kg, Wikipedia /
	-- EASA TCDS E.009) plus 20 %.
	Caps = { KWPerKg = 8.3 },
} )
