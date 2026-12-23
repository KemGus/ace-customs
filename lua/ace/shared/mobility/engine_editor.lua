-- Logic behind the custom engine editor in the ACE menu: what the editor shows for a motor
-- type (sections, which fields apply and their limits, presets), the stats text, the geometry
-- of the piston diagram and saved-design file names. Pure (no panels, no files, no net) so it
-- loads in plain LuaJIT for tests (tests/lua/ace_engine_editor_luajit_selftest.lua). The panels
-- are in lua/ace/client/gui/cl_ace_engine_editor.lua.

ACE = ACE or {}

local Editor = ACE.EngineEditor or {}
ACE.EngineEditor = Editor

local KWToHP      = 1.34102
local MaxNameLen  = 40

--- The motor types the editor can offer, sorted by display name.
-- @return table List of { Id = string, Name = string }; empty when no motor type is registered.
function Editor.TypeList()
	local List = {}
	for Id, Def in pairs( ACE.MotorTypes or {} ) do
		List[#List + 1] = { Id = Id, Name = tostring( Def.Name or Id ) }
	end
	table.sort( List, function( A, B )
		if A.Name == B.Name then return A.Id < B.Id end
		return A.Name < B.Name
	end )
	return List
end

--- Params of a motor type with every field at its default.
-- @param TypeId string Motor type id.
-- @return table|nil Clean Params, or nil for an unknown type.
function Editor.NewParams( TypeId )
	if type( TypeId ) ~= "string" then return nil end
	return ACE.EngineSpec.ClampParams( { Type = TypeId } )
end

--- How many decimals a slider needs to show a field's Step.
-- @param Step number|nil The field's Step; nil counts as 1.
-- @return number 0 to 6.
function Editor.DecimalsFor( Step )
	if type( Step ) ~= "number" or Step <= 0 then return 0 end

	local Decimals = 0
	while Decimals < 6 do
		local Scaled = Step * 10 ^ Decimals
		if math.abs( Scaled - math.floor( Scaled + 0.5 ) ) < 1e-6 then break end
		Decimals = Decimals + 1
	end
	return Decimals
end

--- Snaps a slider value to its field's Step and limits.
-- @param Field table A motor type's Params entry (Kind = "number").
-- @param Value number Raw slider value.
-- @return number The value on the Step grid, inside Min and Max.
function Editor.Snap( Field, Value )
	if type( Value ) ~= "number" or Value ~= Value then return Field.Default end

	local Step = Field.Step
	if type( Step ) == "number" and Step > 0 then
		local Base = Field.Min or 0
		Value = Base + math.floor( ( Value - Base ) / Step + 0.5 ) * Step
		-- Floating point noise from the multiplication, e.g. 0.30000000000000004.
		local Power = 10 ^ Editor.DecimalsFor( Step )
		Value = math.floor( Value * Power + 0.5 ) / Power
	end
	if Field.Min and Value < Field.Min then Value = Field.Min end
	if Field.Max and Value > Field.Max then Value = Field.Max end
	return Value
end

--- Turns a name the player typed into a safe file name (no extension).
-- Letters, digits, space, dash, underscore and dot are kept; the rest becomes an underscore.
-- It never starts with a dot, so it can't be a hidden file or a path component.
-- @param Name any The typed name.
-- @return string|nil The file name, or nil when nothing usable is left.
function Editor.SanitiseName( Name )
	if type( Name ) ~= "string" then return nil end

	Name = Name:gsub( "[^%w%s%-_%.]", "_" ):gsub( "%s+", " " ):gsub( "%.%.+", "_" )
	Name = Name:gsub( "^[%s%.]+", "" ):gsub( "[%s%.]+$", "" )
	Name = Name:sub( 1, MaxNameLen ):gsub( "[%s%.]+$", "" )

	if not Name:find( "%w" ) then return nil end
	return Name
end

local function Round( Value, Decimals )
	local Power = 10 ^ ( Decimals or 0 )
	return math.floor( Value * Power + 0.5 ) / Power
end

local function Num( Value, Decimals )
	if type( Value ) ~= "number" then return nil end
	if Decimals == 0 then return string.format( "%d", Round( Value, 0 ) ) end
	return string.format( "%." .. ( Decimals or 1 ) .. "f", Value )
end

--- The lines that say a stat was capped: the real-world figure next to the in-game one.
-- @param Spec table A resolved Spec.
-- @return table List of text lines, empty when nothing was capped.
function Editor.CapLines( Spec )
	local Lines = {}
	local Units = { torque = "Nm", peakpower = "kW" }

	for _, Cap in ipairs( Spec.capped or {} ) do
		local Real = type( Spec.real ) == "table" and Spec.real[Cap.stat] or Cap.from
		local Game = Spec[Cap.stat] or Cap.to
		Lines[#Lines + 1] = "Capped by " .. tostring( Cap.rule ) .. ": " .. tostring( Cap.stat ) .. " real " ..
			( Num( Real, 0 ) or "?" ) .. " " .. ( Units[Cap.stat] or "" ) .. ", in game " ..
			( Num( Game, 0 ) or "?" ) .. " " .. ( Units[Cap.stat] or "" )
	end
	return Lines
end

--- Everything the player should be warned about for a resolved design: the motor type's notes
-- (Spec.notes) and any caps.
-- @param Spec table A resolved Spec.
-- @return table List of text lines.
function Editor.Warnings( Spec )
	local Lines = {}
	if type( Spec ) ~= "table" then return Lines end

	for _, Note in ipairs( Spec.notes or {} ) do Lines[#Lines + 1] = tostring( Note ) end
	for _, Line in ipairs( Editor.CapLines( Spec ) ) do Lines[#Lines + 1] = Line end
	return Lines
end

--- The stats panel text for a design, from the same ACE.EngineSpec.Resolve the server runs.
-- Never errors: no motor type, an unknown type or a Resolve failure gives a plain message.
-- @param Params table|nil The design.
-- @return table|nil Lines of text, or nil when the design can't be resolved.
-- @return table|string Spec on success; the plain message on failure.
function Editor.StatsLines( Params )
	if not ACE.EngineSpec or not ACE.EngineSpec.Resolve then return nil, "Engine stats are not available." end
	if next( ACE.MotorTypes or {} ) == nil then return nil, "No motor types are registered, so there is nothing to design yet." end
	if type( Params ) ~= "table" then return nil, "Pick a motor type to see its stats." end

	local Ok, Spec = pcall( ACE.EngineSpec.Resolve, nil, Params )
	if not Ok or type( Spec ) ~= "table" then
		return nil, "These settings can't be resolved into an engine. Change a value or the motor type."
	end

	local Lines = {}
	local function Add( Text ) if Text then Lines[#Lines + 1] = Text end end

	if Spec.name then Add( tostring( Spec.name ) ) end

	if Spec.output == "Thrust" then
		if Spec.thrust then Add( "Thrust: " .. Num( Spec.thrust, 0 ) .. " N" ) end
	elseif Spec.torque then
		Add( "Torque: " .. Num( Spec.torque, 0 ) .. " Nm" .. ( Spec.peaktqrpm and ( " at " .. Num( Spec.peaktqrpm, 0 ) .. " rpm" ) or "" ) )
	end

	if Spec.peakpower then
		Add( "Power: " .. Num( Spec.peakpower, 0 ) .. " kW (" .. Num( Spec.peakpower * KWToHP, 0 ) .. " hp)" ..
			( Spec.peakpowerrpm and ( " at " .. Num( Spec.peakpowerrpm, 0 ) .. " rpm" ) or "" ) )
	end

	if Spec.weight then Add( "Weight: " .. Num( Spec.weight, 0 ) .. " kg" ) end

	if Spec.idlerpm and Spec.limitrpm then
		Add( "RPM: idle " .. Num( Spec.idlerpm, 0 ) .. ", limit " .. Num( Spec.limitrpm, 0 ) ..
			( Spec.peakminrpm and Spec.peakmaxrpm and ( ", powerband " .. Num( Spec.peakminrpm, 0 ) .. " to " .. Num( Spec.peakmaxrpm, 0 ) ) or "" ) )
	end

	if Spec.displacement then Add( "Displacement: " .. Num( Spec.displacement, 2 ) .. " L" ) end
	if Spec.fuel then Add( "Fuel: " .. tostring( Spec.fuel ) ) end

	-- The two cost numbers of contract section 6: combat points and manufacturing price.
	if ACE.Points and ACE.Points.EngineCost then
		Add( "Points: " .. Num( ACE.Points.EngineCost( Spec ), 0 ) )
	end
	if ACE.EngineCost and ACE.EngineCost.TotalCost then
		Add( "Mfg. cost: $" .. Num( ACE.EngineCost.TotalCost( Spec ), 0 ) )
	end

	for _, Line in ipairs( Editor.CapLines( Spec ) ) do Add( Line ) end

	return Lines, Spec
end

local DefaultSection = "Settings"

--- Which editor section a field is in: its Group, else "Settings".
-- @param Field table A motor type's Params entry.
-- @return string Section name.
function Editor.GroupOf( Field )
	return type( Field.Group ) == "string" and Field.Group ~= "" and Field.Group or DefaultSection
end

--- The sections of a motor type's editor, in order of first appearance, each with its fields in
-- the order the type lists them. Every field is in exactly one section.
-- @param TypeId string Motor type id.
-- @return table List of { Name = string, Help = string|nil, Fields = { Field, ... } }; empty for an unknown type.
function Editor.Sections( TypeId )
	local Def = ACE.MotorTypes[TypeId]
	local List, ByName = {}, {}
	if not Def then return List end

	for _, Field in ipairs( Def.Params ) do
		local Name = Editor.GroupOf( Field )
		local Section = ByName[Name]
		if not Section then
			Section = { Name = Name, Help = type( Def.GroupHelp ) == "table" and Def.GroupHelp[Name] or nil, Fields = {} }
			ByName[Name] = Section
			List[#List + 1] = Section
		end
		Section.Fields[#Section.Fields + 1] = Field
	end
	return List
end

--- What every field of a design allows right now (see ACE.EngineSpec.FieldState).
-- @param TypeId string Motor type id.
-- @param Params table The design.
-- @return table Field name to its limits table; a field that does not apply is false.
function Editor.States( TypeId, Params )
	local Def = ACE.MotorTypes[TypeId]
	local States = {}
	if not Def then return States end

	for _, Field in ipairs( Def.Params ) do
		States[Field.Name] = ACE.EngineSpec.FieldState( Field, Params ) or false
	end
	return States
end

--- The ready-made designs a motor type offers to start from.
-- @param TypeId string Motor type id.
-- @return table List of { Name = string, Params = clean Params }; empty when the type has none.
function Editor.Presets( TypeId )
	local Def = ACE.MotorTypes[TypeId]
	local List = {}
	if not Def or type( Def.Presets ) ~= "table" then return List end

	for _, Preset in ipairs( Def.Presets ) do
		local Source = { Type = TypeId }
		for K, V in pairs( Preset.Params or {} ) do Source[K] = V end

		local Clean = ACE.EngineSpec.ClampParams( Source )
		if Clean and type( Preset.Name ) == "string" then List[#List + 1] = { Name = Preset.Name, Params = Clean } end
	end
	return List
end

--- Number of cylinders a piston design really has (Single is one whatever Cylinders says).
-- @param Params table The design.
-- @return number
function Editor.CylinderCount( Params )
	if Params.Layout == "Single" then return 1 end
	return math.max( 1, math.floor( ( tonumber( Params.Cylinders ) or 1 ) + 0.5 ) )
end

local Banks  = { Single = 1, I = 1, V = 2, B = 2, W = 3 }
local RowGap = { V = 1.15, B = 2.4, W = 1.15 } -- cells between rows of cylinders

--- Where the cylinders sit seen from above (a radial: looking down its crankshaft), in cell
-- units centred on 0,0, one cell being the pitch between neighbouring cylinders.
-- @param Layout string I, V, B, W, R or Single.
-- @param Count number Cylinder count.
-- @return table { Kind = "rows"|"ring", Banks = number, Points = { { X = number, Y = number, Bank = number }, ... } }
function Editor.CylinderPlan( Layout, Count )
	Count = math.max( 1, math.floor( tonumber( Count ) or 1 ) )
	if Layout == "Single" then Count = 1 end

	local Points = {}
	if Layout == "R" then
		local Radius = math.max( Count / ( 2 * math.pi ), 0.75 )
		for I = 1, Count do
			local Angle = ( I - 1 ) / Count * 2 * math.pi - math.pi / 2
			Points[I] = { X = math.cos( Angle ) * Radius, Y = math.sin( Angle ) * Radius, Bank = 1 }
		end
		return { Kind = "ring", Banks = 1, Points = Points }
	end

	local NBanks = math.min( Banks[Layout] or 1, Count )
	local Index = 0
	for Bank = 1, NBanks do
		-- The first banks take the extra cylinders when the count does not divide.
		local InBank = math.floor( Count / NBanks ) + ( Bank <= Count % NBanks and 1 or 0 )
		for I = 1, InBank do
			Index = Index + 1
			Points[Index] = {
				X = I - ( InBank + 1 ) / 2 + ( Bank % 2 == 0 and 0.25 or 0 ), -- V and W banks are staggered
				Y = ( Bank - ( NBanks + 1 ) / 2 ) * ( RowGap[Layout] or 1 ),
				Bank = Bank,
			}
		end
	end
	return { Kind = "rows", Banks = NBanks, Points = Points }
end

local RodRatio = 1.7 -- connecting rod length over stroke; not a design input, drawn at a typical value

--- The cross-section of one cylinder in mm for the diagram, at a crank angle. Y grows downwards
-- with the crankshaft centre at 0. The distance from the crown at 0 degrees to the crown at 180 is
-- the stroke, and the gap between the crown at the top and the head follows the compression ratio.
-- @param Params table The design (Bore, Stroke, Compression).
-- @param Angle number Crank angle in radians, 0 being top dead centre.
-- @return table Bore, Stroke, Crank (radius), Rod, Wrist, Crown, CrankPinX, CrankPinY, Head, Clearance, Bottom (all mm).
function Editor.CrankGeometry( Params, Angle )
	local Bore   = math.max( tonumber( Params.Bore ) or 86, 1 )
	local Stroke = math.max( tonumber( Params.Stroke ) or 86, 1 )
	local CR     = math.max( tonumber( Params.Compression ) or 10, 1.5 )
	Angle = tonumber( Angle ) or 0

	local Crank = Stroke / 2
	local Rod   = Stroke * RodRatio
	local Wrist = -( Crank * math.cos( Angle ) + math.sqrt( Rod ^ 2 - ( Crank * math.sin( Angle ) ) ^ 2 ) )
	local Top   = -( Crank + Rod ) - 0.3 * Bore -- crown at top dead centre
	local Clear = Stroke / ( CR - 1 )           -- clearance volume is displacement / ( CR - 1 )

	return {
		Bore = Bore, Stroke = Stroke, Crank = Crank, Rod = Rod,
		Wrist = Wrist, Crown = Wrist - 0.3 * Bore,
		CrankPinX = Crank * math.sin( Angle ), CrankPinY = -Crank * math.cos( Angle ),
		Head = Top - Clear, Clearance = Clear, Bottom = Crank,
	}
end

--- A short name for a piston design's layout and size, for the diagram: "V8", "Inline-4", "Single cylinder".
-- @param Params table The design (Layout, Cylinders).
-- @return string
function Editor.LayoutLabel( Params )
	local Count = Editor.CylinderCount( Params )
	local Layout = Params.Layout
	if Layout == "Single" or Count == 1 then return "Single cylinder" end
	if Layout == "V" or Layout == "W" then return Layout .. Count end
	if Layout == "B" then return "Boxer-" .. Count end
	if Layout == "R" then return "Radial-" .. Count end
	return "Inline-" .. Count
end
