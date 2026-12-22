--[[
	The Piston motor type: a reciprocating engine built from its geometry and technologies.
	Contract: docs/engines/contracts.md sections 2-4. Brief: docs/engines/piston_spec.md.
	Peak torque is the formula fitted in docs/engines/tools/p5_fit.py (results p5_fit.md,
	p5_findings.md): the Lua here reproduces its torque() for the same inputs.

	Pure: shared realm, no entities, no net, no GMod globals beyond ACE.*, so it loads in plain
	LuaJIT for tests (tests/lua/ace_motor_piston_luajit_selftest.lua). Everything marked "est." has
	no source yet and is a named constant for that reason.

	Torque curve and rpm figures come from a template stock ACE engine per fuel x aspiration. The
	curve is copied and the idle / peak torque / powerband / peak power rpm are taken as fractions
	of the template's limit rpm (worked out at load by the same scan ACE.CalcEnginePerformanceData
	uses). Templates (lua/ace/shared/engines/, curves in ace_engine_properties.lua):
		Petrol NA       "5.7-V8"  5.7 L, idle 800, limit 6500, LV3V6 curve (EPA ALPHA 4.3 L LV3, NA pushrod)
		Petrol boosted  "1.5-I4"  1.5 L, idle 900, limit 7500, SkyactivI4 curve (no boosted petrol curve
		                          exists in the data; this NA one is the closest, est.)
		Diesel NA       "2.8-I3"  2.8 L, idle 600, limit 3800, D1105 curve (Kubota NA industrial diesel)
		Diesel boosted  "3.1-I4"  3.1 L, idle 500, limit 4000, N57 curve (EPA ALPHA BMW N57, turbo diesel)
	Their sound, pitch and enginetype are not copied: the sound follows layout and size (SoundFor),
	the enginetype follows layout and cylinders (EngineTypeOf).

	Flywheel mass: power law on displacement, least squares in log space over the stock ACE petrol
	(52 engines) and diesel/multifuel (39 engines) definitions with a known displacement under
	100 L, excluding Wankel, Racing, turbine and electric types:
		petrol  0.0292 * Vd_L ^ 1.409   (rms error in ln(flywheelmass) 0.62, a factor of 1.9)
		diesel  0.1847 * Vd_L ^ 1.098   (rms error 0.54, a factor of 1.7)
	The stock values scatter widely, so this is an average, not a prediction of any one engine.
]]

ACE = ACE or {}

-- Physics (sourced: docs/engines/research/engine_physics.verified.json, figures cited in p5_fit.py)
local RhoAmb, TAmb, Gamma = 1.184, 298.15, 1.4  -- 25 C, 1 atm
local PAmb       = 1.01325                       -- bar
local CompEta    = 0.70                          -- compressor isentropic efficiency (figure 93)
local ICEff      = 0.70                          -- intercooler effectiveness (est., figure 90 gives no number)
local CpAir      = 1005                          -- J/kg/K
local QHV        = { SI = 43.4e6, CI = 42.6e6 }  -- J/kg (figures 50, 52)
local FA         = { SI = 1 / ( 14.7 * 0.9 ), CI = 1 / 25 } -- SI lambda 0.9 at full load (est.); CI full-load A/F 25 (56)
local C          = { SI = 0.583, CI = 0.615 }    -- brake efficiency constants fitted in p5_fit.py (C_SI, C_CI)

-- Estimates
local CarbEtaV      = 0.03   -- carburettor volumetric efficiency loss (size est., figure 38 gives the direction)
local EtaV          = { [2] = 0.85, [3] = 0.875, [4] = 0.90, [5] = 0.90 } -- inside 0.80-0.90 (figure 33); split est.
local TwoStrokeScav = 0.55   -- 2-stroke scavenging factor (est.)
local DriveEta      = 0.9    -- supercharger drive efficiency (est.)
local MinNetFrac    = 0.05   -- a supercharger can't take more than 95 % of the gross torque (est.)
-- Indirect injection loses efficiency but runs richer at full load; the real NA diesels in p5_fit show no net
-- torque loss, so it is 1.0 here. Its higher fuel use belongs in a consumption model, not in torque.
local DeliveryK     = { Indirect = 1.0, Direct = 1.0, CommonRail = 1.03 } -- diesel delivery (CommonRail est.)
local MultifuelK    = 0.95   -- multifuel diesel (est.)
local KnockBase     = { [87] = 11, [91] = 11.5, [95] = 12, [98] = 12.5, [100] = 13 } -- max CR by grade; raised above figure 64 so no P2 engine is over
local KnockDI       = 1      -- +1 CR with direct injection (figure 58)
local KnockPerBar   = 1.0    -- -1 CR per bar of boost (est.)

-- Rated mean piston speed, m/s (figures 67-78, data in p5_findings; the split inside the ranges is est.)
local PistonSpeed = { Fast = 20, Slow = 16, Diesel = 12 }
local IdleFloor   = 400      -- rpm; below the stock engines' lowest idle (350) in practice (est.)
local IdleMaxFrac = 0.25     -- idle never above this fraction of the limit (est.)

-- Mass (est., fitted to the P2 data in p5_findings): kg/L at 5 L, then (Vd / 5) ^ -0.15
local MassBase = { Aluminium = { Petrol = 40, Diesel = 37 }, Iron = { Petrol = 65, Diesel = 100 } }
local MassExp  = -0.15
local MassTurbo, MassSuper, MassIC = 1.03, 1.06, 1.02

-- Flywheel mass fit (see header)
local Flywheel = { Petrol = { 0.0292, 1.409 }, Diesel = { 0.1847, 1.098 } }

local InToLitre = 0.016387064

local Templates = {
	PetrolNA    = { Id = "5.7-V8", Vd = 5.7, Idle = 800, Limit = 6500,
		Curve = { 0.559, 0.728, 0.775, 0.832, 0.897, 0.925, 0.933, 0.967, 1.0, 0.991, 0.973, 0.954, 0.888 } },
	PetrolBoost = { Id = "1.5-I4", Vd = 1.5, Idle = 900, Limit = 7500,
		Curve = { 0.564, 0.714, 0.789, 0.925, 0.929, 0.993, 0.971, 1.0, 0.989, 0.966, 0.942, 0.889, 0.65 } },
	DieselNA    = { Id = "2.8-I3", Vd = 2.8, Idle = 600, Limit = 3800,
		Curve = { 0.951, 0.969, 0.983, 0.991, 0.997, 1.0, 0.988, 0.972, 0.949, 0.923, 0.892, 0.858, 0.824 } },
	DieselBoost = { Id = "3.1-I4", Vd = 3.1, Idle = 500, Limit = 4000,
		Curve = { 0.539, 0.858, 0.956, 0.969, 0.991, 1.0, 0.995, 0.966, 0.928, 0.846, 0.767, 0.663, 0.544 } },
}

local function Clamp( V, Lo, Hi ) return V < Lo and Lo or ( V > Hi and Hi or V ) end
local function Round( V ) return math.floor( V + 0.5 ) end

-- Catmull-Rom position along a torque curve; the same maths as ACE.CalcCurve.
local function CalcCurve( Points, Pos )
	local Count = #Points
	if Pos <= 0 then return Points[1] end
	if Pos >= 1 then return Points[Count] end

	local T       = ( Pos * ( Count - 1 ) ) % 1
	local Current = math.floor( Pos * ( Count - 1 ) + 1 )
	local P0 = Points[Clamp( Current - 1, 1, Count - 2 )]
	local P1 = Points[Clamp( Current, 1, Count - 1 )]
	local P2 = Points[Clamp( Current + 1, 2, Count )]
	local P3 = Points[Clamp( Current + 2, 3, Count )]

	return 0.5 * ( ( 2 * P1 ) +
		( P2 - P0 ) * T +
		( 2 * P0 - 5 * P1 + 4 * P2 - P3 ) * T ^ 2 +
		( 3 * P1 - P0 - 3 * P2 + P3 ) * T ^ 3 )
end

local function CurveAt( Curve, Rpm, Idle, Limit )
	return CalcCurve( Curve, ( Rpm - Idle ) / ( Limit - Idle ) )
end

-- Idle, peak torque, powerband and peak power rpm of a template as fractions of its limit; the
-- same scan as ACE.CalcEnginePerformanceData (32 steps from 0 to the limit).
for _, T in pairs( Templates ) do
	local Res, PeakTq, PeakPower = 32, 0, 0
	local TqRpm, PowerRpm, Power = 0, 0, {}

	for I = 0, Res do
		local Rpm = I / Res * T.Limit
		local Tq  = CurveAt( T.Curve, Rpm, T.Idle, T.Limit )
		Power[I]  = Tq * Rpm

		if Power[I] > PeakPower then PeakPower, PowerRpm = Power[I], Rpm end
		if Clamp( Tq, 0, 1 ) > PeakTq then PeakTq, TqRpm = Clamp( Tq, 0, 1 ), Rpm end
	end

	local Min, Max
	for I = 0, Res do
		local Frac = Power[I] / PeakPower
		local Rpm  = I / Res * T.Limit
		if Frac > 0.9 and not Min then Min = Rpm end
		if ( Min and Frac < 0.9 and not Max ) or ( I == Res and not Max ) then Max = Rpm end
	end

	T.Frac = {
		Idle = T.Idle / T.Limit, Tq = TqRpm / T.Limit, Min = Min / T.Limit,
		Max = Max / T.Limit, Power = PowerRpm / T.Limit,
	}
end

-- enginetype (ACE.Efficiency / ACE.TorqueScale key) from layout and cylinder count.
local function EngineTypeOf( Layout, Cyl )
	if Layout == "Single" or Cyl <= 1 then return "Single" end
	if Layout == "R" then return "Radial" end
	if Layout == "B" then return Cyl <= 4 and "B4" or "B6" end
	if Layout == "I" then return "I" .. math.min( Cyl, 6 ) end
	-- V and W
	if Cyl <= 2 then return "V2" elseif Cyl <= 4 then return "V4" elseif Cyl <= 6 then return "V6"
	elseif Cyl <= 8 then return "V8" elseif Cyl <= 10 then return "V10" end
	return "V12"
end

-- Engine sound by enginetype, fuel and size class (small, medium, large). Only sounds the stock
-- engines use; a missing diesel set falls back to the petrol one.
local Sounds = {
	Single = { P = { "i1_small", "i1_medium", "i1_large" } },
	I2     = { P = { "i4_petrolsmall2", "i4_petrolmedium2", "i4_petrollarge" }, D = { "i4_diesel2", "i4_dieselmedium", "i4_diesellarge" } },
	I5     = { P = { "i5_petrolsmall", "i5_petrolmedium", "i5_petrolmedium" }, D = { "i5_dieselsmall2", "i5_dieselmedium", "i5_dieselmedium" } },
	I6     = { P = { "l6_petrolsmall2", "l6_petrolmedium", "l6_petrollarge2" }, D = { "l6_dieselsmall", "l6_dieselmedium4", "l6_diesellarge2" } },
	B4     = { P = { "b4_petrolsmall", "b4_petrolmedium", "b4_petrollarge" } },
	B6     = { P = { "b6_petrolsmall", "b6_petrolmedium", "b6_petrollarge" } },
	V2     = { P = { "vtwin_small", "vtwin_medium", "vtwin_large" } },
	V6     = { P = { "v6_petrolsmall", "v6_petrolmedium", "v6_petrollarge" }, D = { "v6_petrolsmall", "v6_petrolmedium", "v6_diesellarge" } },
	V8     = { P = { "v8_petrolsmall", "v8_petrolmedium", "v8_petrollarge" }, D = { "v8_dieselsmall", "v8_dieselmedium2", "v8_diesellarge" } },
	V10    = { P = { "v10_petrolsmall", "v10_petrolmedium", "v10_petrolmedium" }, D = { "v10_petrolsmall", "v10_petrolmedium", "v10_diesellarge" } },
	V12    = { P = { "v12_petrolsmall", "v12_petrolmedium", "v12_petrollarge" }, D = { "v12_dieselsmall", "v12_dieselmedium", "v12_diesellarge" } },
	Radial = { P = { "r7_petrolsmall", "r7_petrolmedium", "r7_petrollarge" } },
}
Sounds.I3, Sounds.I4, Sounds.V4 = Sounds.I2, Sounds.I2, Sounds.I2

local function SoundFor( EngineType, Diesel, PerCylL )
	local Set  = Sounds[EngineType] or Sounds.I2
	local Size = PerCylL < 0.8 and 1 or ( PerCylL < 2.0 and 2 or 3 ) -- class limits est.
	local List = ( Diesel and Set.D ) or Set.P
	return "acf_engines/" .. List[Size] .. ".wav"
end

local PetrolDelivery = { Carburettor = true, PortInjection = true, DirectInjection = true }
local DieselDelivery = { Indirect = true, Direct = true, CommonRail = true }

-- The params the maths runs on: cylinders rounded to what the layout allows, boost zero when NA,
-- delivery matched to the fuel. Returns the effective params and a list of notes.
local function Effective( P )
	local E, Notes = {}, {}
	for K, V in pairs( P ) do E[K] = V end

	local Cyl = Round( P.Cylinders )
	if P.Layout == "Single" then
		Cyl = 1
	elseif P.Layout == "R" then
		Cyl = Clamp( Cyl, 3, 27 )
		if Cyl % 2 == 0 then Cyl = Cyl + 1 end
	else
		Cyl = Clamp( Cyl, 1, 16 )
	end
	if Cyl ~= Round( P.Cylinders ) and P.Layout ~= "Single" then
		Notes[#Notes + 1] = "This layout can't have " .. Round( P.Cylinders ) .. " cylinders: using " .. Cyl .. "."
	end
	E.Cylinders = Cyl

	if P.Aspiration == "NA" then
		if P.Boost > 0 then Notes[#Notes + 1] = "Boost ignored: the engine is naturally aspirated." end
		E.Boost, E.Intercooler = 0, false
	end

	if P.Fuel == "Petrol" and not PetrolDelivery[P.Delivery] then
		E.Delivery = "PortInjection"
		Notes[#Notes + 1] = P.Delivery .. " is a diesel fuel system: using port injection."
	elseif P.Fuel ~= "Petrol" and not DieselDelivery[P.Delivery] then
		E.Delivery = "Direct"
		Notes[#Notes + 1] = P.Delivery .. " is a petrol fuel system: using direct diesel injection."
	end

	return E, Notes
end

-- Max compression ratio before knock, petrol only.
local function KnockLimit( Grade, Delivery, Boost )
	return ( KnockBase[Grade] or KnockBase[95] ) + ( Delivery == "DirectInjection" and KnockDI or 0 ) - KnockPerBar * Boost
end

-- Peak torque in N.m and the working that led to it, for effective params E. Mirrors p5_fit.py torque().
local function CalcTorque( E )
	local Kind   = E.Fuel == "Petrol" and "SI" or "CI"
	local Vd     = math.pi / 4 * ( E.Bore / 1000 ) ^ 2 * ( E.Stroke / 1000 ) * E.Cylinders -- m^3
	local Boost  = E.Aspiration == "NA" and 0 or E.Boost
	local Notes  = {}

	local CRe = E.Compression
	if Kind == "SI" then
		local Limit = KnockLimit( E.FuelGrade, E.Delivery, Boost )
		if CRe > Limit then
			Notes[#Notes + 1] = string.format( "Compression %.1f is above the knock limit %.1f for this fuel and boost: the engine retards to %.1f.", CRe, Limit, Limit )
			CRe = Limit
		end
	end

	local K = 1
	if Kind == "CI" then
		K = DeliveryK[E.Delivery] or 1
		if E.Fuel == "Multifuel" then K = K * MultifuelK end
	end
	local EtaB = C[Kind] * ( 1 - CRe ^ -( Gamma - 1 ) ) * K
	local EtaVol = ( EtaV[E.Valves] or 0.875 ) - ( E.Delivery == "Carburettor" and CarbEtaV or 0 )

	local Rho, T2 = RhoAmb, TAmb
	if Boost > 0 then
		local PR = 1 + Boost / PAmb
		T2 = TAmb * ( 1 + ( PR ^ ( ( Gamma - 1 ) / Gamma ) - 1 ) / CompEta )
		local Ti = T2
		if E.Intercooler then Ti = T2 - ICEff * ( T2 - TAmb ) end
		Rho = RhoAmb * PR * TAmb / Ti
	end

	local Gross
	if E.Strokes == 2 then
		Gross = EtaB * EtaVol * Rho * Vd * QHV[Kind] * FA[Kind] / ( 2 * math.pi ) * TwoStrokeScav
	else
		Gross = EtaB * EtaVol * Rho * Vd * QHV[Kind] * FA[Kind] / ( 4 * math.pi )
	end

	local Net = Gross
	if E.Aspiration == "Supercharged" and Boost > 0 then
		-- Compressor work per crank revolution: the air a 4-stroke takes in a revolution is half
		-- its displacement, a 2-stroke's is all of it.
		local PerRev = EtaVol * Rho * Vd * ( E.Strokes == 2 and 1 or 0.5 )
		local Drive  = PerRev * CpAir * ( T2 - TAmb ) / ( 2 * math.pi * DriveEta )
		Net = math.max( Gross - Drive, Gross * MinNetFrac )
		if Net == Gross * MinNetFrac and Gross - Drive < Net then
			Notes[#Notes + 1] = "The supercharger takes nearly all the engine's power at this boost."
		end
	end

	if E.Strokes == 2 then Notes[#Notes + 1] = "2-stroke: scavenging factor " .. TwoStrokeScav .. " is an estimate." end

	return Net, Vd, Notes
end

local function Weight( E, VdL )
	local Base = MassBase[E.Block][E.Fuel == "Petrol" and "Petrol" or "Diesel"]
	local W = Base * VdL * ( VdL / 5 ) ^ MassExp
	if E.Aspiration == "Turbo" then W = W * MassTurbo elseif E.Aspiration == "Supercharged" then W = W * MassSuper end
	if E.Aspiration ~= "NA" and E.Intercooler then W = W * MassIC end
	return W
end

local LayoutLabel = { I = "I", V = "V", B = "B", W = "W", R = "R" }
local function NameOf( E, VdL )
	local Build = E.Layout == "Single" and "Single" or ( LayoutLabel[E.Layout] .. E.Cylinders )
	local Name  = string.format( "%.1fL %s %s", VdL, Build, E.Fuel )
	if E.Aspiration == "Turbo" then Name = Name .. " Turbo" elseif E.Aspiration == "Supercharged" then Name = Name .. " Supercharged" end
	if E.Strokes == 2 then Name = Name .. " 2-stroke" end
	return Name
end

local function Resolve( P )
	local E, Notes = Effective( P )
	local Diesel   = E.Fuel ~= "Petrol"
	local Boosted  = E.Aspiration ~= "NA"

	local Peak, Vd, TNotes = CalcTorque( E )
	for _, N in ipairs( TNotes ) do Notes[#Notes + 1] = N end
	local VdL = Vd * 1000

	-- Rpm: piston speed at rated rpm sets the limit.
	local Speed = Diesel and PistonSpeed.Diesel or ( E.Valves >= 4 and PistonSpeed.Fast or PistonSpeed.Slow )
	local Limit = Round( Speed * 60 / ( 2 * E.Stroke / 1000 ) )

	local Template = Templates[( Diesel and "Diesel" or "Petrol" ) .. ( Boosted and "Boost" or "NA" )]
	local Frac     = Template.Frac
	local Idle     = Round( math.min( math.max( Frac.Idle * Limit, IdleFloor ), IdleMaxFrac * Limit ) )

	local PeakPowerRpm = Round( Frac.Power * Limit )
	local PeakPower = Peak * CurveAt( Template.Curve, PeakPowerRpm, Idle, Limit ) * PeakPowerRpm / 9548.8 -- kW

	local EngineType = EngineTypeOf( E.Layout, E.Cylinders )
	local Fit        = Flywheel[Diesel and "Diesel" or "Petrol"]
	local Air        = E.Cooling ~= "Liquid"

	local Parts, Hull = ACE.EngineModel.Resolve( { params = E } )

	local Spec = {
		name         = NameOf( E, VdL ),
		model        = Parts[1].Model,
		parts        = Parts,
		hull         = Hull,
		weight       = Weight( E, VdL ),
		torque       = Peak,
		peakpower    = PeakPower,
		peakpowerrpm = PeakPowerRpm,
		peaktqrpm    = Round( Frac.Tq * Limit ),
		idlerpm      = Idle,
		peakminrpm   = Round( Frac.Min * Limit ),
		peakmaxrpm   = Round( Frac.Max * Limit ),
		limitrpm     = Limit,
		flywheelmass = Fit[1] * VdL ^ Fit[2],
		iselec       = false,
		istrans      = false,
		fuel         = E.Fuel,
		enginetype   = EngineType,
		sound        = SoundFor( EngineType, Diesel, VdL / E.Cylinders ),
		pitch        = 100,
		CoolingArea  = 0.1 * VdL / Template.Vd, -- the stock default (0.1 m^2) scaled by displacement
		motorvolume  = VdL / InToLitre,
		displacement = VdL,
		-- Fields the mobility model reads from a definition (engine_model.lua Engine.Build).
		cylinders    = E.Cylinders,
		stroke       = E.Stroke / 1000,
		compression  = E.Compression,
		cooling      = Air and "air" or nil,
		blower       = E.Cooling == "Air", -- Air: fan-cooled; Fins: cooled on air flow alone (est.); only read for air-cooled engines
		notes        = Notes,
	}

	local Curve = {}
	for I, V in ipairs( Template.Curve ) do Curve[I] = V end
	Spec.torquecurve = Curve

	return Spec
end

local function Field( Name, Kind, Default, Extra )
	local F = { Name = Name, Kind = Kind, Default = Default }
	for K, V in pairs( Extra or {} ) do F[K] = V end
	return F
end

-- Cylinder counts each layout can be built with. ClampParams applies these on the server too.
local CylinderRule = {
	I = { Min = 1, Max = 12, Step = 1 },
	V = { Min = 2, Max = 16, Step = 2 }, -- two banks
	B = { Min = 2, Max = 12, Step = 2 }, -- two opposed banks
	W = { Min = 8, Max = 16, Step = 4 }, -- three or four banks
	R = { Min = 3, Max = 27, Step = 2 }, -- odd, so the firing order is even
}

local PetrolLimits = { Options = { "Carburettor", "PortInjection", "DirectInjection" }, Default = "PortInjection" }
local DieselLimits = { Options = { "Indirect", "Direct", "CommonRail" }, Default = "Direct" }

-- Boost and the intercooler only exist when something compresses the intake air.
local function Boosted( P ) return P.Aspiration ~= "NA" and {} or nil end

-- The real engines the Piston test checks against docs/engines/tools/p5_fit.py. Params not listed are defaults.
local Presets = {
	{ Name = "Small petrol I4", Params = {} },
	{ Name = "S65B40 - V8 petrol", Params = { Layout = "V", Cylinders = 8, Bore = 92, Stroke = 75.2, Compression = 12, Valves = 4,
		FuelGrade = 98, Delivery = "PortInjection" } },
	{ Name = "K20C2 - inline-4 petrol", Params = { Layout = "I", Cylinders = 4, Bore = 86, Stroke = 85.9, Compression = 10.8, Valves = 4,
		FuelGrade = 87, Delivery = "PortInjection" } },
	{ Name = "G16E - inline-3 turbo petrol", Params = { Layout = "I", Cylinders = 3, Bore = 87.5, Stroke = 89.7, Compression = 10.5, Valves = 4,
		FuelGrade = 95, Delivery = "DirectInjection", Aspiration = "Turbo", Boost = 1.81, Intercooler = true } },
	{ Name = "Rotax 916 - boxer-4 turbo petrol", Params = { Layout = "B", Cylinders = 4, Bore = 84, Stroke = 61, Compression = 8.2, Valves = 3,
		FuelGrade = 95, Delivery = "PortInjection", Aspiration = "Turbo", Boost = 0.68, Intercooler = true } },
	{ Name = "V-2-34 - V12 diesel", Params = { Layout = "V", Cylinders = 12, Bore = 150, Stroke = 180, Compression = 15, Valves = 4,
		Fuel = "Diesel", Delivery = "Direct" } },
}

ACE.DefineMotorType( "Piston", {
	Name   = "Piston engine",
	Output = "Shaft",
	-- Editor metadata. Group: the collapsible section (no Group: "Settings"). Title: the label (default the name).
	-- Labels: text for enum options. Desc: tooltip. Help: a line under the control. Limits( Params ): nil hides
	-- the field, a table narrows it (see ACE.EngineSpec.FieldState).
	Params = {
		Field( "Layout", "enum", "I", { Group = "Block", Labels = { I = "Inline", V = "V", B = "Boxer", W = "W", R = "Radial", Single = "Single cylinder" },
			Options = { "I", "V", "B", "W", "R", "Single" },
			Desc = "How the cylinders are arranged: inline, V, boxer, W, radial or a single cylinder",
			Help = "The layout decides which cylinder counts you can pick: V and boxer come in even numbers, a W in 8, 12 or 16, a radial in odd numbers." } ),
		Field( "Cylinders", "number", 4, { Group = "Block", Min = 1, Max = 27, Step = 1,
			Desc = "How many cylinders the engine has",
			Help = "More cylinders at the same bore and stroke means more displacement.",
			Limits = function( P ) return CylinderRule[P.Layout] end } ),
		Field( "Bore", "number", 86, { Group = "Block", Min = 30, Max = 200, Step = 0.1, Unit = "mm",
			Desc = "Width of each cylinder", Help = "A wider bore means more displacement and more torque." } ),
		Field( "Stroke", "number", 86, { Group = "Block", Min = 30, Max = 250, Step = 0.1, Unit = "mm",
			Desc = "How far each piston travels",
			Help = "A longer stroke adds displacement and torque, but the piston has to move faster at the same rpm, so the rev limit drops." } ),
		Field( "Strokes", "enum", 4, { Title = "Cycle", Group = "Block", Labels = { [2] = "2-stroke", [4] = "4-stroke" },
			Options = { 2, 4 },
			Desc = "Piston strokes per power cycle: 2 or 4",
			Help = "A 2-stroke fires on every turn of the crank but wastes some air on the way through, so it makes less than twice what a 4-stroke does." } ),
		Field( "Fuel", "enum", "Petrol", { Group = "Combustion", Options = { "Petrol", "Diesel", "Multifuel" },
			Desc = "What the engine burns",
			Help = "Diesel and multifuel engines have a lower rev limit. Multifuel runs on petrol or diesel but makes a little less torque." } ),
		Field( "FuelGrade", "enum", 95, { Title = "Fuel grade", Group = "Combustion", Labels = { [87] = "87 octane", [91] = "91 octane", [95] = "95 octane", [98] = "98 octane", [100] = "100 octane" },
			Options = { 87, 91, 95, 98, 100 },
			Desc = "Petrol octane rating",
			Help = "Higher octane lets the engine run a higher compression ratio before it knocks.",
			Limits = function( P ) return P.Fuel == "Petrol" and {} or nil end } ),
		Field( "Compression", "number", 10, { Title = "Compression ratio", Group = "Combustion", Min = 5, Max = 24, Step = 0.1,
			Desc = "How hard the air is squeezed before it burns",
			Help = "More compression makes more torque from the same fuel. Petrol knocks if it is too high for its octane and boost, and the result below warns you when the engine has to back off." } ),
		Field( "Delivery", "enum", "PortInjection", { Title = "Fuel system", Group = "Combustion", Labels = { Carburettor = "Carburettor", PortInjection = "Port injection", DirectInjection = "Direct injection", Indirect = "Indirect injection", Direct = "Direct injection", CommonRail = "Common rail" },
			Options = { "Carburettor", "PortInjection", "DirectInjection", "Indirect", "Direct", "CommonRail" },
			Desc = "How the fuel gets into the engine. Petrol: carburettor, port injection or direct injection. Diesel: indirect, direct or common rail",
			Help = "Petrol: a carburettor loses a little air, and direct injection allows a higher compression ratio. Diesel: common rail makes a little more torque.",
			Limits = function( P ) return P.Fuel == "Petrol" and PetrolLimits or DieselLimits end } ),
		Field( "Valves", "enum", 4, { Title = "Valves per cylinder", Group = "Combustion", Labels = { [2] = "2 valves", [3] = "3 valves", [4] = "4 valves", [5] = "5 valves" },
			Options = { 2, 3, 4, 5 },
			Desc = "Valves per cylinder",
			Help = "More valves let the engine breathe better, and on petrol 4 or more lets it rev higher." } ),
		Field( "Aspiration", "enum", "NA", { Group = "Air", Labels = { NA = "Naturally aspirated (NA)", Turbo = "Turbo", Supercharged = "Supercharged" },
			Options = { "NA", "Turbo", "Supercharged" },
			Desc = "How air gets in: naturally aspirated (NA), turbo or supercharged",
			Help = "A turbo runs off the exhaust and costs nothing from the shaft. A supercharger is driven by the crank and takes some power back." } ),
		Field( "Boost", "number", 0, { Group = "Air", Min = 0, Max = 3, Step = 0.05, Unit = "bar",
			Desc = "Boost pressure above the outside air",
			Help = "More boost means more torque, and lowers the compression ratio petrol can take.",
			Limits = Boosted } ),
		Field( "Intercooler", "bool", false, { Group = "Air",
			Desc = "Cools the compressed air so more of it fits in the cylinders",
			Limits = Boosted } ),
		Field( "Block", "enum", "Aluminium", { Title = "Block material", Group = "Build", Options = { "Iron", "Aluminium" },
			Desc = "What the engine block is made of", Help = "Iron is heavier than aluminium." } ),
		Field( "Cooling", "enum", "Liquid", { Title = "Cooling", Group = "Build", Labels = { Air = "Air, with a fan", Fins = "Fins, no fan", Liquid = "Liquid" },
			Options = { "Air", "Fins", "Liquid" },
			Desc = "How the engine is cooled",
			Help = "Liquid: coolant and radiators. Air: finned cylinders with a fan on the engine. Fins: finned cylinders cooled only by the air moving past, like a motorbike." } ),
	},
	-- The sentences at the top of each editor section.
	GroupHelp = {
		Block = "The size of the engine. A wider bore and a longer stroke mean more displacement and so more torque. A longer stroke also lowers the rev limit.",
		Combustion = "What the engine burns and how hard it squeezes it. More compression makes more torque, up to the point where petrol starts to knock.",
		Air = "How air gets into the cylinders. A turbo or supercharger packs in more air for more torque, and an intercooler cools that air so even more fits.",
		Build = "What the engine is made of and how it keeps cool. This changes weight and how much cooling it needs, not the torque.",
	},
	Presets = Presets,
	Resolve = Resolve,
	Model = function( P )
		local E = Effective( P )
		return ACE.EngineModel.Resolve( { params = E } )
	end,
	-- Highest real figure in the P2 data (Toyota G16E, 241 N.m/L) plus 20 %.
	Caps = { NmPerDispL = 290 },
} )
