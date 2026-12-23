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

				local Gearbox = ACE.MakeGearbox( Player, Pos, Angle, AceId, G1, G2, G3, G4, G5, G6, G7, G8, G9, G0, Scale, Gears, Dual )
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
			-- the engine maker: registered, conversion follows in its own pass.
			duplicator.RegisterEntityClass( Class, function( Player )
				Notify( Player, Class .. " skipped (conversion not implemented yet)" )
				return nil
			end, "Pos", "Angle" )
		end
	end
end
