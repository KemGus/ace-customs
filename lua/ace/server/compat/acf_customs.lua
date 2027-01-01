-- ACF Customs dupe compatibility (plan section 4, contracts section 8): dupes saved with ACF
-- Customs entities paste into ACE with ACF Customs not installed. ACE registers the foreign
-- entity classes with the duplicator and builds ACE entities from the saved fields.
--
-- Scope of this pass: acf_engine_custom ids convert to ACE custom engines of the matching
-- layout, cylinders and displacement, with every stat decided by ACE's formulas. The other
-- classes are registered so a paste does not fail, but spawn nothing yet: each one produces
-- a chat notice saying why. Gearbox and engine-maker conversion follow in their own passes.
--
-- The pure half (ConvertEngineId, the bore/stroke math) loads in plain LuaJIT for the locked
-- test; the duplicator registrations guard on the duplicator library existing.

ACE = ACE or {}
local Compat = ACE.AcfCustomsCompat or {}
ACE.AcfCustomsCompat = Compat

local Tables = Compat.Tables

--- Builds fixed-point piston Params for a compat table entry.
-- Bore and stroke are set equal (a square engine) and sized for the displacement; every other
-- setting is the motor type's default, so ACE's formulas decide the character of the engine.
-- @param Entry table Layout, Cylinders, Displacement (litres) and Fuel.
-- @return table|nil Params, or nil and the reason.
local function ParamsForEntry(Entry)
	local TypeDef = ACE.MotorTypes and ACE.MotorTypes.Piston
	if not TypeDef then return nil, "the piston motor type is not registered" end

	-- A square cylinder: volume = pi/4 * bore^2 * stroke, with bore == stroke.
	local PerCylinder = Entry.Displacement * 1e6 / Entry.Cylinders -- mm^3
	local Bore = ( 4 * PerCylinder / math.pi ) ^ ( 1 / 3 )
	Bore = math.floor( Bore * 10 + 0.5 ) / 10 -- the editor's 0.1 mm step

	local Params = { Type = "Piston" }
	for _, Field in ipairs( TypeDef.Params ) do
		Params[Field.Name] = Field.Default
	end
	Params.Layout    = Entry.Layout
	Params.Cylinders = Entry.Cylinders
	Params.Bore      = Bore
	Params.Stroke    = Bore
	Params.Fuel      = Entry.Fuel

	-- ClampParams decides validity: a combination the editor could not produce is a bug here,
	-- not something to silently repair.
	local Clamped = ACE.EngineSpec.ClampParams( Params )
	if not Clamped then return nil, "the piston motor type rejected the converted settings" end
	return Clamped
end

--- Converts an acf_engine_custom id to ACE custom engine Params.
-- @param Id string The ACF Customs engine id.
-- @return table|nil Params, or nil and the reason.
function Compat.ConvertEngineId( Id )
	local Entry = Tables and Tables.Engines[Id]
	if not Entry then return nil, "unknown ACF Customs engine id " .. tostring( Id ) end
	return ParamsForEntry( Entry )
end

--- Converts an acf_gearbox_manual id to the ACE legacy manual gearbox id of the same layout,
-- size and gear count. ACF Customs suffixes the size with M for manual and a further D for dual
-- clutch; ACE encodes the dual clutch in the layout letter instead (L becomes LD, T becomes TD).
-- Straight gearboxes have no dual variant in either addon.
-- @param Id string The ACF Customs gearbox id.
-- @return string|nil The ACE id, or nil and the reason.
function Compat.ConvertGearboxId( Id )
	local Gears, Family, Size, Dual = string.match( Id, "^(%d+Gear)%-([A-Z]+)%-([SML])M(D?)$" )
	if not Gears then return nil, "unknown ACF Customs gearbox id " .. tostring( Id ) end

	local Layout = Family == "L" and ( Dual == "D" and "LD" or "L" )
		or Family == "T" and ( Dual == "D" and "TD" or "T" )
		or Family == "ST" and "ST"
		or nil
	if not Layout then return nil, "unknown ACF Customs gearbox family in " .. tostring( Id ) end
	if Family == "ST" and Dual == "D" then return nil, "straight gearboxes have no dual clutch variant" end

	return Gears .. "-" .. Layout .. "-" .. Size
end

--- Converts an acf_gearbox_auto id. ACE's legacy automatics only come in 3, 5 and 7 speeds
-- while ACF Customs builds 4 and 6 speed ones, so the conversion targets the scalable gearbox:
-- the id chooses family and layout, and size, gear count and the dual setup ride the scalable
-- spawn arguments. Returns the pieces separately so tests can check them without a spawn.
-- @param Id string The ACF Customs automatic id.
-- @return string|nil The scalable ACE id, or nil and the reason.
-- @return number Scale for the size letter (small 1, medium 1.5, large 2.5, straight large 2).
-- @return number Gear count.
-- @return number Dual setup, 1 or 0.
function Compat.ConvertAutoId( Id )
	local Gears, Family, Size, Dual = string.match( Id, "^(%d+)Gear%-([IST])%-([SML])A(D?)$" )
	if not Gears then return nil, "unknown ACF Customs automatic id " .. tostring( Id ) end

	local Layout = Family == "I" and "L" or Family == "T" and "T" or Family == "S" and "ST" or nil
	if not Layout then return nil, "unknown ACF Customs automatic family in " .. tostring( Id ) end

	local Scale = Size == "S" and 1 or Size == "M" and 1.5 or Layout == "ST" and 2 or 2.5
	return "Auto-" .. Layout, Scale, tonumber( Gears ), Dual == "D" and 1 or 0
end

--- Converts an acf_gearbox_cvt id onto the scalable CVT. The trailing 2 in the foreign id is
-- a series marker, not a gear count: CVTs have no speeds to count. Same size mapping as the
-- automatics. Note the family letters differ from the automatics': here L is inline.
-- @param Id string The ACF Customs CVT id.
-- @return string|nil The scalable ACE id, or nil and the reason.
-- @return number Scale for the size letter.
-- @return number Dual setup, 1 or 0.
function Compat.ConvertCvtId( Id )
	local Family, Size, Dual = string.match( Id, "^2Gear%-([LST])%-([SML])2(D?)$" )
	if not Family then return nil, "unknown ACF Customs CVT id " .. tostring( Id ) end

	local Layout = Family == "L" and "L" or Family == "T" and "T" or Family == "S" and "ST" or nil
	if not Layout then return nil, "unknown ACF Customs CVT family in " .. tostring( Id ) end

	local Scale = Size == "S" and 1 or Size == "M" and 1.5 or Layout == "ST" and 2 or 2.5
	return "CVT-" .. Layout, Scale, Dual == "D" and 1 or 0
end

--- Reads the engine layout a maker's model implies. The maker let the player pick any engine
-- model, and the choice is the only layout signal a paste carries: a v8m means the builder
-- imagined a V8, inline4s an inline four. Without it the solver is free to answer with any
-- arrangement, and its scoring has no reason to avoid a radial on a motorbike.
-- @param Model string The maker entity's model path.
-- @return string|nil Layout letter (I, V, B, W, R, Single), or nil when the model says nothing.
-- @return number|nil Cylinder count the model is drawn with.
function Compat.LayoutForModel( Model )
	if type( Model ) ~= "string" then return nil end
	local Base = string.lower( string.match( Model, "([^/\\]+)$" ) or Model )

	if string.find( Base, "^1cyl" ) then return "Single", 1 end
	if string.find( Base, "^v%-?twin" ) then return "V", 2 end

	local Count = string.match( Base, "^inline(%d+)" ) if Count then return "I", tonumber( Count ) end
	Count = string.match( Base, "^i(%d+)" )            if Count then return "I", tonumber( Count ) end
	Count = string.match( Base, "^v(%d+)" )            if Count then return "V", tonumber( Count ) end
	Count = string.match( Base, "^b(%d+)" )            if Count then return "B", tonumber( Count ) end
	Count = string.match( Base, "^radial(%d+)" )       if Count then return "R", tonumber( Count ) end
	Count = string.match( Base, "^r(%d+)" )            if Count then return "R", tonumber( Count ) end
	Count = string.match( Base, "^w(%d+)" )            if Count then return "W", tonumber( Count ) end
	return nil
end

--- The layout constraint a maker paste puts on the solver, as a Fixed table for the design
-- targets. A recognised model fixes both layout and cylinders. Anything else piston-powered
-- gets a plain inline engine, four cylinders for smaller torque figures and six above: the
-- least surprising shape on a vehicle either way, because an unconstrained solver drifts into
-- radials, W layouts and twelves that look nothing like what the builder pasted.
-- @param MotType string The motor type the conversion targets.
-- @param Model string|nil The maker entity's model path.
-- @param PeakTorque number|nil Maker peak torque in Nm, for the fallback's cylinder count.
-- @return table|nil Fixed for ACE.EngineDesign targets, nil for non-piston types.
local function MakerFixed( MotType, Model, PeakTorque )
	if MotType ~= "Piston" then return nil end

	local Layout, Cylinders = Compat.LayoutForModel( Model )
	if not Layout then
		local Small = not PeakTorque or PeakTorque < 300
		return { Layout = "I", Cylinders = Small and 4 or 6 }
	end
	if Layout == "Single" then return { Layout = "Single" } end -- cylinders is not a real parameter there
	return { Layout = Layout, Cylinders = Cylinders }
end

--- Converts an acf_engine_maker's free-form stats into ACE custom params by treating them as
-- design targets for the solver. This is where the foreign-engine caps live, and there is no
-- cap table: the solver can only answer with physically valid engines, so a maker whose typed
-- in torque implies impossible specific power comes out as the big, heavy, expensive engine
-- the torque actually requires. The cheat stats evaporate into displacement and mass.
-- Pure function; the locked test drives it.
-- @param EngineType string The maker's engine type string (GenericPetrol, Turbine, Electric, ...).
-- @param FuelType string The maker's fuel type string.
-- @param PeakTorque number Maker peak torque in Nm.
-- @param PeakMaxRPM number Maker peak power rpm.
-- @param LimitRPM number Maker limiter rpm.
-- @param Model string|nil The maker entity's model path; fixes the layout the solver may use.
-- @return string|nil Motor type name, or nil and the reason.
-- @return table Params for ACE.EngineSpec.Resolve, or the reason string on failure.
-- @return table Human-readable conversion notes (losses, impossibility).
function Compat.ConvertMakerStats( EngineType, FuelType, PeakTorque, PeakMaxRPM, LimitRPM, Model )
	if type( PeakTorque ) ~= "number" or PeakTorque ~= PeakTorque or PeakTorque < 1 then
		return nil, "maker torque missing or invalid"
	end
	if type( PeakMaxRPM ) ~= "number" or PeakMaxRPM ~= PeakMaxRPM or PeakMaxRPM < 1 then
		return nil, "maker peak rpm missing or invalid"
	end
	if type( LimitRPM ) ~= "number" or LimitRPM ~= LimitRPM or LimitRPM < 100 then
		return nil, "maker limit rpm missing or invalid"
	end

	local IsElec = EngineType == "Electric"
	local IsTurbine = EngineType == "Turbine" or EngineType == "Pulsejet"
	local MotType = IsElec and "Electric" or IsTurbine and "Turbine" or "Piston"

	-- The maker's own peak-power formulas, so the conversion targets what the original
	-- actually produced in ACF Customs rather than a reinterpretation of it.
	local PowerKW
	if IsElec or IsTurbine then
		PowerKW = PeakTorque * ( 1 + PeakMaxRPM / LimitRPM ) * LimitRPM / ( 4 * 9548.8 )
	else
		PowerKW = PeakTorque * PeakMaxRPM / 9548.8
	end

	-- Moderate quality preferences: the maker carries no build-quality intent, and with every
	-- slider at zero the solver breaks ties towards extreme parameter corners. These weights
	-- only choose among designs that hit the same stats; they never change the stats.
	local Targets = {
		Type = MotType, Power = PowerKW,
		Sliders = { Efficiency = 0.6, Reliability = 0.6, Size = 0.3, Weight = 0.3 },
	}
	if MotType == "Piston" then
		-- Torque is a real target only for pistons: turbines and electrics derive theirs
		-- from power, and a maker pair inconsistent with that is unsatisfiable by design.
		Targets.Torque = PeakTorque
		Targets.Fuel = FuelType == "Diesel" and "Diesel" or FuelType == "Multifuel" and "Multifuel" or "Petrol"
	end
	Targets.Fixed = MakerFixed( MotType, Model, PeakTorque )

	local Result = ACE.EngineDesign.Design( Targets )
	if not Result or not Result.best or not Result.best[1] then
		return nil, "no physically valid engine reaches the maker's stats"
	end

	local Notes = {}
	if Result.impossible then
		Notes[#Notes + 1] = "maker stats exceed what physics allows: " .. tostring( Result.impossible.message or "capped to the closest valid engine" )
	end

	return MotType, Result.best[1].Params, Notes
end

--- The design targets a maker's stats produce, without running the solver. The async paste
-- path builds its coroutine on these; the synchronous ConvertMakerStats above stays for the
-- locked test. Same target rules in both.
-- @param Model string|nil The maker entity's model path; fixes the layout the solver may use.
-- @return string|nil Motor type name, or nil and the reason.
-- @return table Targets for ACE.EngineDesign.Design, or the reason string on failure.
function Compat.MakerTargets( EngineType, FuelType, PeakTorque, PeakMaxRPM, LimitRPM, Model )
	if type( PeakTorque ) ~= "number" or PeakTorque ~= PeakTorque or PeakTorque < 1 then
		return nil, "maker torque missing or invalid"
	end
	if type( PeakMaxRPM ) ~= "number" or PeakMaxRPM ~= PeakMaxRPM or PeakMaxRPM < 1 then
		return nil, "maker peak rpm missing or invalid"
	end
	if type( LimitRPM ) ~= "number" or LimitRPM ~= LimitRPM or LimitRPM < 100 then
		return nil, "maker limit rpm missing or invalid"
	end

	local IsElec = EngineType == "Electric"
	local IsTurbine = EngineType == "Turbine" or EngineType == "Pulsejet"
	local MotType = IsElec and "Electric" or IsTurbine and "Turbine" or "Piston"

	local PowerKW
	if IsElec or IsTurbine then
		PowerKW = PeakTorque * ( 1 + PeakMaxRPM / LimitRPM ) * LimitRPM / ( 4 * 9548.8 )
	else
		PowerKW = PeakTorque * PeakMaxRPM / 9548.8
	end

	local Targets = {
		Type = MotType, Power = PowerKW,
		Sliders = { Efficiency = 0.6, Reliability = 0.6, Size = 0.3, Weight = 0.3 },
	}
	if MotType == "Piston" then
		Targets.Torque = PeakTorque
		Targets.Fuel = FuelType == "Diesel" and "Diesel" or FuelType == "Multifuel" and "Multifuel" or "Petrol"
	end
	Targets.Fixed = MakerFixed( MotType, Model, PeakTorque )

	return MotType, Targets
end

-- Everything below needs the game. The locked test only exercises the pure half.
if not duplicator then return end

local NotifyBuffer = {}

--- One chat notice per paste, listing what was converted or skipped, instead of one per entity.
-- Messages collect while the paste runs and flush shortly after the last one arrives.
local function Notify( Player, Text )
	if not IsValid( Player ) then return end

	local Buffer = NotifyBuffer[Player]
	if not Buffer then
		Buffer = {}
		NotifyBuffer[Player] = Buffer
	end
	Buffer[#Buffer + 1] = Text

	local TimerName = "ACE_AcfCustomsNotify" .. ( Player.SteamID64 and Player:SteamID64() or "x" )
	timer.Create( TimerName, 1.5, 1, function()
		local Lines = NotifyBuffer[Player]
		NotifyBuffer[Player] = nil
		if not Lines or not IsValid( Player ) then return end

		Player:ChatPrint( "ACF Customs dupe pasted: " .. table.concat( Lines, "; " ) )
	end )
end

--- Spawns an ACE engine from a pasted acf_engine_custom entity.
local function MakeCustomsEngine( Player, Pos, Angle, Id )
	local Params, Err = Compat.ConvertEngineId( Id )
	if not Params then
		Notify( Player, "engine " .. tostring( Id ) .. " skipped (" .. tostring( Err ) .. ")" )
		return nil
	end

	local Engine = ACE.MakeEngine( Player, Pos, Angle, "ace_custom", 1, Params )
	if IsValid( Engine ) then
		local Spec = Engine.Spec
		local What = Spec and string.format( "%s, %.1f L", tostring( Spec.name ), Spec.displacement or 0 ) or "a custom engine"
		Notify( Player, "engine " .. tostring( Id ) .. " is now " .. What )
	end
	return Engine
end

--- Spawns an ACE engine from a pasted acf_engine_maker entity. The maker's fields are the
-- free-form stats of the original: Data4 fuel, Data5 engine type, Data6 peak torque, Data9
-- and Data10 the rpm figures, in the maker's own positional layout.
-- A pasted maker spawns at once on placeholder params; the solver runs inside a coroutine,
-- sliced across ticks by the yield in the solver's evaluator, and the finished design replaces
-- the placeholder through the entity's own update path. Without the slicing a single paste
-- would freeze the server for seconds: a design is thousands of resolves.
local DesignQueue = {}

-- Default-params placeholder for the motor type, so the pasted entity is valid and linkable
-- while its design runs.
local function PlaceholderParams( MotType )
	local TypeDef = ACE.MotorTypes and ACE.MotorTypes[MotType]
	if not TypeDef then return nil end

	local Params = { Type = MotType }
	for _, Field in ipairs( TypeDef.Params ) do
		Params[Field.Name] = Field.Default
	end
	return Params
end

local function FinishDesign( Job, Result )
	if not Result or not Result.best or not Result.best[1] then
		Notify( Job.Player, "engine maker " .. Job.Label .. ": no physically valid engine reaches the maker's stats, keeping the placeholder" )
		return
	end

	local Engine = Job.Engine
	if IsValid( Engine ) then
		local Updated, Why = Engine:Update( { nil, nil, nil, "ace_custom", Result.best[1].Params } )
		if not Updated then
			Notify( Job.Player, "engine maker " .. Job.Label .. ": " .. tostring( Why or "the design could not be applied" ) )
			return
		end
	end

	local Notes = {}
	if Result.impossible then
		Notes[#Notes + 1] = "maker stats exceed what physics allows: " .. tostring( Result.impossible.message or "capped to the closest valid engine" )
	end

	if IsValid( Engine ) then
		local Spec = Engine.Spec
		local What = Spec and string.format( "%s (%.0f kW, %.0f kg)", tostring( Spec.name ), Spec.peakpower or 0, Spec.weight or 0 ) or "a custom engine"
		local Extra = #Notes > 0 and " - " .. table.concat( Notes, "; " ) or ""
		Notify( Job.Player, "engine maker " .. Job.Label .. " is now " .. What .. Extra )
	end
end

-- One slice is 8 solver resolves (the yield quantum), a millisecond or four depending on how
-- cheap resolves are on this server. The pump resumes within a small wall-clock budget per
-- tick instead of once, so fast servers finish designs proportionally sooner.
local function PumpDesigns()
	local Deadline = SysTime() + 0.005

	while true do
		local Job = DesignQueue[1]
		if not Job then
			timer.Remove( "ACE_AcfCustomsDesigns" )
			return
		end

		if not IsValid( Job.Engine ) then
			table.remove( DesignQueue, 1 )
		else
			local Ok, Result = coroutine.resume( Job.Co )
			if not Ok then
				table.remove( DesignQueue, 1 )
				Notify( Job.Player, "engine maker " .. Job.Label .. ": the design failed (" .. tostring( Result ) .. "), keeping the placeholder" )
			elseif coroutine.status( Job.Co ) == "dead" then
				table.remove( DesignQueue, 1 )
				FinishDesign( Job, Result )
			end

			if SysTime() >= Deadline then break end
		end
	end
end

local function MakeMakerEngine( Player, Pos, Angle, Id, D1, D2, D3, D4, D5, D6, D7, D8, D9, D10 )
	local PeakMax = tonumber( D9 )
	local Limit = tonumber( D10 )
	if PeakMax and Limit and PeakMax > Limit then PeakMax = Limit end

	local MotType, Targets = Compat.MakerTargets( tostring( D5 or "" ), tostring( D4 or "" ), tonumber( D6 ), PeakMax, Limit, D3 )
	if not MotType then
		Notify( Player, "engine maker " .. tostring( D1 or Id ) .. " skipped (" .. tostring( Targets ) .. ")" )
		return nil
	end

	local Params = PlaceholderParams( MotType )
	if not Params then
		Notify( Player, "engine maker " .. tostring( D1 or Id ) .. " skipped (motor type " .. tostring( MotType ) .. " is not registered)" )
		return nil
	end

	local Engine = ACE.MakeEngine( Player, Pos, Angle, "ace_custom", 1, Params )
	if not IsValid( Engine ) then return Engine end

	DesignQueue[#DesignQueue + 1] = {
		Engine = Engine, Player = Player, Label = tostring( D1 or "maker" ),
		Co = coroutine.create( function() return ACE.EngineDesign.Design( Targets ) end ),
	}
	Compat.DesignsInFlight = #DesignQueue
	if not timer.Exists( "ACE_AcfCustomsDesigns" ) then
		timer.Create( "ACE_AcfCustomsDesigns", 0, 0, function()
			PumpDesigns()
			Compat.DesignsInFlight = #DesignQueue
		end )
	end
	return Engine
end

-- The registrations. Every class of the extraction is covered, so no paste hits an unknown
-- class: engines convert, everything else is a notice until its ACE counterpart exists.
if Tables and Tables.Classes then
	for Class, Entry in pairs( Tables.Classes ) do
		if Entry.Kind == "engine" then
			duplicator.RegisterEntityClass( Class, MakeCustomsEngine, "Pos", "Angle", "Id" )
		elseif Entry.Kind == "skip" then
			local Why = Entry.Why
			duplicator.RegisterEntityClass( Class, function( Player )
				Notify( Player, Class .. " skipped (" .. Why .. ")" )
				return nil
			end, "Pos", "Angle" )
		elseif Entry.Kind == "radiator" then
			-- ACF Customs has exactly one radiator, a fixed prop; ACE radiators are free-sized
			-- and their cooling capacity comes from the size. The conversion picks a middle
			-- size in the shape of a car radiator - close to the original prop's bulk, and the
			-- link (RadiatorLink) restores through the engine's own paste handling.
			duplicator.RegisterEntityClass( Class, function( Player, Pos, Angle )
				local Radiator = ACE.MakeRadiator( Player, Pos, Angle, "ace_radiator", "40:10:30" )
				if IsValid( Radiator ) then
					Notify( Player, "radiator is now an ACE radiator (middle size; resize as needed)" )
				end
				return Radiator
			end, "Pos", "Angle" )
		elseif Entry.Kind == "gearbox" and Entry.Family == "manual" then
			duplicator.RegisterEntityClass( Class, function( Player, Pos, Angle, Id, G1, G2, G3, G4, G5, G6, G7, G8, G9, G0 )
				local AceId, Err = Compat.ConvertGearboxId( Id )
				if not AceId then
					Notify( Player, "gearbox " .. tostring( Id ) .. " skipped (" .. tostring( Err ) .. ")" )
					return nil
				end

				local Gearbox = ACE.MakeGearbox( Player, Pos, Angle, AceId, G1, G2, G3, G4, G5, G6, G7, G8, G9, G0 )
				if IsValid( Gearbox ) then
					Notify( Player, "gearbox " .. tostring( Id ) .. " is now a " .. tostring( AceId ) )
				end
				return Gearbox
			end, "Pos", "Angle", "Id", "Gear1", "Gear2", "Gear3", "Gear4", "Gear5", "Gear6", "Gear7", "Gear8", "Gear9", "Gear0" )
		elseif Entry.Kind == "gearbox" and Entry.Family == "automatic" then
			duplicator.RegisterEntityClass( Class, function( Player, Pos, Angle, Id, G1, G2, G3, G4, G5, G6, G7, G8, G9, G0 )
				local AceId, Scale, Gears, Dual = Compat.ConvertAutoId( Id )
				if not AceId then
					Notify( Player, "gearbox " .. tostring( Id ) .. " skipped (" .. tostring( Scale ) .. ")" )
					return nil
				end

				-- Data9 in an automatic is the upshift-speed string, which the foreign format has
				-- no equivalent of; empty hands the box ACE's default shift speeds.
				local Gearbox = ACE.MakeGearbox( Player, Pos, Angle, AceId, G1, G2, G3, G4, G5, G6, G7, G8, "", G0, Scale, Gears, Dual )
				if IsValid( Gearbox ) then
					Notify( Player, "gearbox " .. tostring( Id ) .. " is now a " .. tostring( Gears ) .. "-speed " .. tostring( AceId ) )
				end
				return Gearbox
			end, "Pos", "Angle", "Id", "Gear1", "Gear2", "Gear3", "Gear4", "Gear5", "Gear6", "Gear7", "Gear8", "Gear9", "Gear0" )
		elseif Entry.Kind == "gearbox" and Entry.Family == "cvt" then
			duplicator.RegisterEntityClass( Class, function( Player, Pos, Angle, Id, G1, G2, G3, G4, G5, G6, G7, G8, G9, G0 )
				local AceId, Scale, Dual = Compat.ConvertCvtId( Id )
				if not AceId then
					Notify( Player, "gearbox " .. tostring( Id ) .. " skipped (" .. tostring( Scale ) .. ")" )
					return nil
				end

				local Gearbox = ACE.MakeGearbox( Player, Pos, Angle, AceId, G1, G2, G3, G4, G5, G6, G7, G8, G9, G0, Scale, 2, Dual )
				if IsValid( Gearbox ) then
					Notify( Player, "gearbox " .. tostring( Id ) .. " is now a " .. tostring( AceId ) )
				end
				return Gearbox
			end, "Pos", "Angle", "Id", "Gear1", "Gear2", "Gear3", "Gear4", "Gear5", "Gear6", "Gear7", "Gear8", "Gear9", "Gear0" )
		else
			duplicator.RegisterEntityClass( Class, MakeMakerEngine, "Pos", "Angle", "Id",
				"Mod1", "Mod2", "Mod3", "Mod4", "Mod5", "Mod6", "Mod7", "Mod8", "Mod9", "Mod10" )
		end
	end
end
