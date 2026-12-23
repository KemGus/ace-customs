--[[
	The Electric motor type: a traction motor built from its power class.
	Contract: docs/engines/contracts.md sections 2-4. The loss model stays inside the mobility
	model (engine_model.lua kinds.electric: copper/inverter/iron losses fitted to the ORNL LEAF
	motor+inverter map, regen fade); this file only sizes the machine.

	Pure: shared realm, no entities, no net, no GMod globals beyond ACE.*, so it loads in plain
	LuaJIT for tests (tests/lua/ace_motor_electric_luajit_selftest.lua). Everything marked "est."
	has no source yet and is a named constant for that reason.

	Torque curve: a permanent-magnet traction motor is current-limited at low speed, so torque is
	flat up to the corner (rated) rpm; past the corner the inverter is voltage-limited and the
	motor runs constant power, torque falling as 1/speed. The corner sits where rated power and
	rated speed meet, so peak power is the target power exactly.

	Mass: motor mass scales with torque capacity, not power (power is torque times speed, and a
	faster motor of the same torque is barely heavier). Torque per kilogram over the reference
	machines, peak figures, motor-only unless noted:
		YASA 400 axial flux      360 N·m / 24 kg   = 15.0 N·m/kg  (docs/engines/research real_engines_heavy)
		CRRC tDriver-MD31 bus   2500 N·m / 247 kg  = 10.1 N·m/kg  (same)
		Tesla Model 3 rear       ~420 N·m / ~30 kg = ~14  N·m/kg  (est.; motor-only masses are not published)
	The constant here is system-level (motor plus inverter allowance, since ACE does not model a
	separate inverter): 12 N·m/kg liquid-cooled, 8 air-cooled (est. split; air cooling derates the
	same iron).
]]

ACE = ACE or {}

-- Torque-per-mass by cooling, system-level (see the header).
local NmPerKg = { Liquid = 12, Air = 8 }

-- High voltage trims a little copper and cabling mass at high power (est.; the effect is small
-- next to the torque scaling, but 800 V class hardware is genuinely lighter per kW).
local VoltageMass = { [400] = 1.0, [800] = 0.95 }

-- Rotor inertia proxy for the legacy flywheel capacity: motor rotors are light (est.).
local FlywheelK = 0.001

-- Model sizing: geometric scale (T / T_ref) ^ (1/3) per size class, clamped like the piston models.
local Classes = {
	{ Model = "models/ace/engines/emotor-standalone-tiny.mdl", RefTorque = 100,
		Mins = { -9.902, -7.462, -5.805 }, Maxs = { 9.012, 7.451, 7.386 }, Sound = "acf_engines/electric_small.wav" },
	{ Model = "models/engines/emotor-standalone-sml.mdl", RefTorque = 300,
		Mins = { -3.816, -11.19, -8.281 }, Maxs = { 22.6, 11.18, 11.08 }, Sound = "acf_engines/electric_small.wav" },
	{ Model = "models/engines/emotor-standalone-mid.mdl", RefTorque = 800,
		Mins = { -5.088, -14.92, -11.04 }, Maxs = { 30.13, 14.9, 14.77 }, Sound = "acf_engines/electric_medium.wav" },
	{ Model = "models/engines/emotor-standalone-big.mdl", RefTorque = 2000,
		Mins = { -6.36, -18.66, -13.8 }, Maxs = { 37.66, 18.63, 18.46 }, Sound = "acf_engines/electric_large.wav" },
}
local ClassEdges = { 150, 450, 1200 } -- N·m: below the first is tiny, then small, mid, else big
local MinScale, MaxScale = 0.5, 3 -- the same clamp ACE.EngineModel.Scale applies to piston engines
local HullFill     = 0.6  -- the bare machine's share of its bounding hull, a cylinder in a box (est.)

local function Clamp( V, Lo, Hi ) return V < Lo and Lo or ( V > Hi and Hi or V ) end
local function Round( V ) return math.floor( V + 0.5 ) end

local function ClassOf( Torque )
	for I, Edge in ipairs( ClassEdges ) do
		if Torque < Edge then return Classes[I] end
	end
	return Classes[#Classes]
end

--- The model parts and hull of a motor of a given peak torque.
-- Sized geometrically: volume proportional to torque capacity, clamped like the piston models.
-- @param Torque number Peak torque in N·m.
-- @return table Parts, table Hull, number Size applied scale, number SizeRaw before clamping, table Class
local function PartsFor( Torque )
	local Class   = ClassOf( Torque )
	local SizeRaw = ( Torque / Class.RefTorque ) ^ ( 1 / 3 )
	local Size    = Clamp( SizeRaw, MinScale, MaxScale )

	local Parts = { {
		Model     = Class.Model,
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
	local KW     = P.Power
	local Rated  = math.min( P.RatedRpm, P.MaxRpm )
	local Limit  = P.MaxRpm
	local Torque = KW * 1000 / ( Rated * math.pi / 30 ) -- peak torque at the corner, N·m

	-- Flat torque to the corner, constant power past it. The curve spans idle..limit and idle
	-- is 0 (a motor makes full torque at standstill), so the position is just rpm / limit.
	local Curve = {}
	for I = 1, 13 do
		local Pos = ( I - 1 ) / 12
		local Rpm = Pos * Limit
		Curve[I] = Rpm <= Rated and 1 or Rated / math.max( Rpm, 1 )
	end

	local MassK    = NmPerKg[P.Cooling] or NmPerKg.Liquid
	local Mass     = Torque / MassK * ( VoltageMass[P.Voltage] or 1 )
	local PeakPower = Torque * math.min( Rated, Limit ) * math.pi / 30 / 1000 -- kW at the corner

	local Parts, Hull, Size, SizeRaw, Class = PartsFor( Torque )

	local Notes = {}
	if Size ~= SizeRaw then
		Notes[#Notes + 1] = string.format(
			"The motor's model can only be drawn between %g and %g times its reference size: this %d kW motor is shown at %g.",
			MinScale, MaxScale, Round( KW ), Size )
	end

	local HullIn3 = ( Class.Maxs[1] - Class.Mins[1] ) * ( Class.Maxs[2] - Class.Mins[2] ) * ( Class.Maxs[3] - Class.Mins[3] )

	local Spec = {
		name         = string.format( "%d kW electric motor", Round( KW ) ),
		model        = Parts[1].Model,
		parts        = Parts,
		hull         = Hull,
		weight       = Mass,
		torque       = Torque,
		peakpower    = PeakPower,
		peakpowerrpm = Round( Rated ),
		peaktqrpm    = 0,
		idlerpm      = 0,
		peakminrpm   = 0,
		peakmaxrpm   = Round( Rated ),
		limitrpm     = Limit,
		flywheelmass = FlywheelK * Torque,
		iselec       = true,
		istrans      = false,
		fuel         = "Electric",
		enginetype   = "Electric",
		category     = "Electric",
		sound        = Class.Sound,
		pitch        = 100,
		CoolingArea  = 0.02 * ( KW / 150 ) ^ ( 2 / 3 ), -- motor windings shed little through coolant (est. scaling)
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

-- The real machines the Electric test checks against. Params not listed are defaults.
local Presets = {
	{ Name = "Small car motor", Params = {} },
	{ Name = "YASA 400 class - axial flux", Params = { Power = 165, RatedRpm = 4400, MaxRpm = 7500 } },
	{ Name = "CRRC class - bus motor", Params = { Power = 150, RatedRpm = 600, MaxRpm = 2400, Cooling = "Air" } },
	{ Name = "Lucid class - 800V performance", Params = { Power = 450, RatedRpm = 5000, MaxRpm = 20000, Voltage = 800 } },
}

ACE.DefineMotorType( "Electric", {
	Name   = "Electric motor",
	Output = "Shaft",
	Params = {
		Field( "Power", "number", 150, { Group = "Output", Min = 20, Max = 500, Step = 5, Unit = "kW",
			Desc = "Peak power the motor is built for",
			Help = "A traction motor makes its full torque from standstill up to the corner rpm, then holds constant power as torque fades." } ),
		Field( "RatedRpm", "number", 3500, { Title = "Corner rpm", Group = "Output", Min = 500, Max = 8000, Step = 100, Unit = "rpm",
			Desc = "The speed where torque stops being flat and constant power begins",
			Help = "Below the corner the inverter is current-limited and torque is flat. Above it the inverter runs out of voltage, so power stays flat and torque falls. A low corner means a torquey motor, a high corner a revvy one." } ),
		Field( "MaxRpm", "number", 12000, { Title = "Maximum rpm", Group = "Output", Min = 3000, Max = 22000, Step = 100, Unit = "rpm",
			Desc = "Highest speed the rotor and bearings allow",
			Help = "Past the corner power is constant, so a higher maximum rpm widens the driving band but adds nothing to power.",
			Limits = function( P ) return { Min = math.max( 3000, P.RatedRpm or 0 ) } end } ),
		Field( "Voltage", "enum", 400, { Group = "Build", Labels = { [400] = "400 V class", [800] = "800 V class" },
			Options = { 400, 800 },
			Desc = "The system voltage the motor is wound for",
			Help = "Higher voltage trims some copper and cabling mass. The pack voltage has to match what the batteries provide." } ),
		Field( "Cooling", "enum", "Liquid", { Group = "Build", Labels = { Air = "Air", Liquid = "Liquid" },
			Options = { "Air", "Liquid" },
			Desc = "How the windings are cooled",
			Help = "Liquid cooling keeps the same iron working harder, so the motor is lighter for the same torque." } ),
	},
	GroupHelp = {
		Output = "The power the motor makes and the shape of its torque curve: flat to the corner rpm, constant power past it.",
		Build = "What the motor is made for and how it keeps cool. This changes weight, not the torque curve.",
	},
	Presets = Presets,
	Resolve = Resolve,
	-- Design-mode seeds (contracts section 7): power maps onto the Power parameter one to one,
	-- so the choice the solver actually makes is the torque character. A low corner rpm means
	-- more torque but a heavier motor; a high corner is light but gutless off the line. Both
	-- coolings are offered because liquid cooling is lighter where air cooling is simpler.
	Design = {
		Options = function( Targets )
			local function Snap( Value, Step, Lo, Hi )
				return math.max( Lo, math.min( Hi, math.floor( Value / Step + 0.5 ) * Step ) )
			end

			local KW = Snap( Targets.PowerKW or 150, 5, 20, 500 )
			local Corners
			if Targets.RPMMin then
				-- The corner sits below the band, so the band rides the constant-power plateau.
				Corners = { Snap( math.max( 500, Targets.RPMMin * 0.8 ), 100, 500, 8000 ) }
			else
				Corners = { 1000, 3500 }
			end

			local Top = Targets.RPMMax and Snap( Targets.RPMMax, 100, 3000, 22000 ) or 12000

			local Out = {}
			for _, Cooling in ipairs( { "Liquid", "Air" } ) do
				for _, Corner in ipairs( Corners ) do
					if Corner < Top then
						Out[#Out + 1] = { Params = {
							Type = "Electric", Power = KW,
							RatedRpm = Corner, MaxRpm = Top,
							Voltage = 400, Cooling = Cooling,
						} }
					end
				end
			end
			return Out
		end,
	},
	Model = function( P )
		local KW    = P.Power or 150
		local Rated = math.min( P.RatedRpm or 3500, P.MaxRpm or 12000 )
		local Parts, Hull = PartsFor( KW * 1000 / ( Rated * math.pi / 30 ) )
		return Parts, Hull
	end,
	-- Highest real figure in the data (YASA 400, 165 kW at 24 kg = 6.9 kW/kg motor-only,
	-- docs/engines/research real_engines_heavy) plus 20 %.
	Caps = { KWPerKg = 8.3 },
} )
