-- Engine spec resolver: turns a fixed engine definition or a custom engine's Params into the one
-- stats table (Spec) the engine entity runs on. Contract: docs/engines/contracts.md sections 1-4.
--
-- Pure: shared realm, no entities, no net, no GMod globals beyond ACE.*, so it loads in plain
-- LuaJIT for tests (tests/lua/ace_engine_spec_luajit_selftest.lua).

ACE = ACE or {}

ACE.MotorTypes    = ACE.MotorTypes or {}
-- Caps by motor type id: { KWPerKg = n, KWPerHullL = n, NmPerDispL = n }. A nil limit is not
-- checked. Foreign engines (anything not written for ACE, loaded through the legacy acf/shared
-- path) are capped by their enginetype's entry, falling back to ACE.EngineCaps.Foreign. The
-- Foreign values are the edge of ACE's own piston design space, measured over the whole legal
-- parameter envelope (tests/lua/ace_engine_foreign_caps_luajit_selftest.lua remeasures them):
-- a foreign engine can be exactly as strong as the strongest custom ACE allows, never stronger.
ACE.EngineCaps    = ACE.EngineCaps or {}
ACE.EngineCaps.Foreign = ACE.EngineCaps.Foreign or { NmPerDispL = 245, KWPerKg = 8.3 }
-- Balance multiplier by fuel type. A missing entry is 1.
ACE.EngineBalance = ACE.EngineBalance or {}

local EngineSpec = ACE.EngineSpec or {}
ACE.EngineSpec = EngineSpec

local ParamsVersion = 1
local InToLitre     = 0.016387064 -- cubic inch to litre
local Outputs       = { Shaft = true, Thrust = true }
local Logged        = {}

-- table.Copy does not exist in plain LuaJIT, so the module carries its own.
local function DeepCopy( Value, Seen )
	if type( Value ) ~= "table" then return Value end

	Seen = Seen or {}
	if Seen[Value] then return Seen[Value] end

	local Copy = {}
	Seen[Value] = Copy
	for Key, Item in pairs( Value ) do
		Copy[DeepCopy( Key, Seen )] = DeepCopy( Item, Seen )
	end
	return Copy
end

local function IsNumber( Value )
	return type( Value ) == "number" and Value == Value and Value ~= math.huge and Value ~= -math.huge
end

--- Registers a motor type. Registering an id again replaces it.
-- @param Id string Motor type id, e.g. "Piston".
-- @param Def table { Name, Output = "Shaft"|"Thrust", Params = { field definitions }, Resolve = function( Params ) return Spec end,
-- Design, Model, Sound, Cost, Caps }. Resolve, Params and Output are required.
function ACE.DefineMotorType( Id, Def )
	if type( Id ) ~= "string" or Id == "" then error( "ACE.DefineMotorType: the id must be a non-empty string", 2 ) end
	if type( Def ) ~= "table" then error( "ACE.DefineMotorType( " .. Id .. " ): Def must be a table", 2 ) end
	if type( Def.Resolve ) ~= "function" then error( "ACE.DefineMotorType( " .. Id .. " ): Resolve is missing", 2 ) end
	if type( Def.Params ) ~= "table" then error( "ACE.DefineMotorType( " .. Id .. " ): Params is missing", 2 ) end

	Def.Output = Def.Output or "Shaft"
	if not Outputs[Def.Output] then
		error( "ACE.DefineMotorType( " .. Id .. " ): Output must be Shaft or Thrust, got " .. tostring( Def.Output ), 2 )
	end

	-- Logged once per id.
	if ACE.MotorTypes[Id] and not Logged[Id] and MsgN then
		MsgN( "[ACE] Motor type " .. Id .. " registered again, replacing it." )
	end
	if ACE.MotorTypes[Id] then Logged[Id] = true end

	Def.Id = Id
	ACE.MotorTypes[Id] = Def
end

-- Digits after the point a Step needs, so snapped values carry no floating point noise.
local function StepDecimals( Step )
	local Decimals = 0
	while Decimals < 6 and math.abs( Step * 10 ^ Decimals - math.floor( Step * 10 ^ Decimals + 0.5 ) ) > 1e-6 do
		Decimals = Decimals + 1
	end
	return Decimals
end

--- What a field allows given the other Params. A field may carry a Limits function; it is called
-- with the current Params and returns nil (or false) to hide the field, or a table that narrows
-- it: { Min, Max, Step } for a number, { Options, Default } for an enum. Anything it leaves out
-- stays as the field defines it. An empty table shows the field unchanged. A Limits function
-- that errors counts as no limit.
-- @param Field table A motor type's Params entry.
-- @param Params table Current Params.
-- @return table|nil The narrowed limits ({} when none); nil when the field doesn't apply.
function EngineSpec.FieldState( Field, Params )
	if type( Field.Limits ) ~= "function" then return {} end

	local Ok, State = pcall( Field.Limits, Params )
	if not Ok then return {} end
	if State == nil or State == false then return nil end
	return type( State ) == "table" and State or {}
end

--- Puts a value inside what a field allows right now (see EngineSpec.FieldState).
-- A number is clamped to Min and Max and, when the state gives a Step, put on the grid that
-- starts at Min. An enum value that is not an option becomes the state's Default, else the
-- field's Default if that is allowed, else the first option.
-- @param Field table A motor type's Params entry.
-- @param State table From EngineSpec.FieldState (not nil).
-- @param Value any The current value.
-- @return any The value to use.
function EngineSpec.FitValue( Field, State, Value )
	if Field.Kind == "number" then
		if not IsNumber( Value ) then Value = Field.Default end
		if not IsNumber( Value ) then return Value end

		local Min, Max = State.Min or Field.Min, State.Max or Field.Max
		if Min and Value < Min then Value = Min end
		if Max and Value > Max then Value = Max end

		local Step = State.Step
		if IsNumber( Step ) and Step > 0 then
			local Base = Min or 0
			Value = Base + math.floor( ( Value - Base ) / Step + 0.5 ) * Step
			-- Rounding up can pass Max when Max is not on the grid.
			if Max and Value > Max + 1e-9 then Value = Value - Step end
			local Power = 10 ^ StepDecimals( Step )
			Value = math.floor( Value * Power + 0.5 ) / Power
		end
		return Value
	end

	if Field.Kind == "enum" then
		local Options = State.Options or Field.Options or {}
		for _, Option in ipairs( Options ) do
			if Option == Value then return Value end
		end
		for _, Candidate in ipairs( { State.Default, Field.Default } ) do
			for _, Option in ipairs( Options ) do
				if Option == Candidate then return Candidate end
			end
		end
		if Options[1] ~= nil then return Options[1] end
		return Field.Default
	end

	return Value
end

--- Fills defaults, drops unknown keys and clamps a Params table to its motor type's field limits.
-- Never modifies its input. Run on the server for every path that carries Params.
-- @param Params table Raw Params; Params.Type is the motor type id.
-- @return table|nil Clean Params, or nil when the motor type is unknown.
function EngineSpec.ClampParams( Params )
	if type( Params ) ~= "table" then return nil end

	local Type = ACE.MotorTypes[Params.Type]
	if not Type then return nil end

	local Clean = { Type = Params.Type, V = IsNumber( Params.V ) and Params.V or ParamsVersion }

	for _, Field in ipairs( Type.Params ) do
		local Name  = Field.Name
		local Value = Params[Name]

		if Field.Kind == "number" then
			if not IsNumber( Value ) then Value = Field.Default end
			if IsNumber( Value ) then
				if Field.Min and Value < Field.Min then Value = Field.Min end
				if Field.Max and Value > Field.Max then Value = Field.Max end
			end
		elseif Field.Kind == "enum" then
			local Found = false
			for _, Option in ipairs( Field.Options or {} ) do
				if Option == Value then Found = true break end
			end
			if not Found then Value = Field.Default end
		elseif Field.Kind == "bool" then
			if type( Value ) ~= "boolean" then Value = Field.Default end
		else
			Value = Field.Default
		end

		Clean[Name] = Value
	end

	-- Fields that depend on others (Field.Limits): a hidden one goes back to its default, the
	-- rest are fitted to their narrowed limits. Repeated, so the order of the fields doesn't matter.
	for _ = 1, 4 do
		local Changed = false

		for _, Field in ipairs( Type.Params ) do
			if type( Field.Limits ) == "function" then
				local State = EngineSpec.FieldState( Field, Clean )
				local Fitted = Field.Default
				if State then Fitted = EngineSpec.FitValue( Field, State, Clean[Field.Name] ) end

				if Fitted ~= Clean[Field.Name] then
					Clean[Field.Name] = Fitted
					Changed = true
				end
			end
		end

		if not Changed then break end
	end

	return Clean
end

-- Scales torque and peakpower together so Actual falls to Limit, and records what changed.
local function ApplyCap( Spec, Rule, Limit, Actual )
	if not IsNumber( Limit ) or not IsNumber( Actual ) or Actual <= Limit or Actual <= 0 then return end

	local Factor = Limit / Actual
	Spec.capped = Spec.capped or {}

	for _, Stat in ipairs( { "torque", "peakpower" } ) do
		local From = Spec[Stat]
		if IsNumber( From ) then
			Spec[Stat] = From * Factor
			Spec.capped[#Spec.capped + 1] = { stat = Stat, from = From, to = Spec[Stat], rule = Rule }
		end
	end
end

-- Hull volume in litres from a hull of { Mins, Maxs } in source units (inches).
local function HullLitres( Hull )
	if type( Hull ) ~= "table" or not Hull.Mins or not Hull.Maxs then return nil end

	local function Axis( Key ) return math.abs( ( Hull.Maxs[Key] or 0 ) - ( Hull.Mins[Key] or 0 ) ) end
	return Axis( "x" ) * Axis( "y" ) * Axis( "z" ) * InToLitre
end

local function ApplyCaps( Spec, Limits )
	if type( Limits ) ~= "table" then return end

	if Limits.KWPerKg and IsNumber( Spec.weight ) and Spec.weight > 0 then
		ApplyCap( Spec, "KWPerKg", Limits.KWPerKg * Spec.weight, Spec.peakpower )
	end

	local Litres = HullLitres( Spec.hull )
	if Limits.KWPerHullL and Litres and Litres > 0 then
		ApplyCap( Spec, "KWPerHullL", Limits.KWPerHullL * Litres, Spec.peakpower )
	end

	if Limits.NmPerDispL and IsNumber( Spec.displacement ) and Spec.displacement > 0 then
		ApplyCap( Spec, "NmPerDispL", Limits.NmPerDispL * Spec.displacement, Spec.torque )
	end
end

--- Makes an engine's stats. The only place they are made.
-- Fixed engine (Params nil): a deep copy of Def, field for field. Custom engine: the motor
-- type's Resolve on the clamped Params, then the caps, then the fuel balance multiplier.
-- Foreign engines (Def.foreign) are fixed, then capped by their enginetype's ACE.EngineCaps.
-- @param Def table|nil Engine definition (ACE.Weapons.Engines entry).
-- @param Params table|nil Custom engine inputs (see ACE.EngineSpec.ClampParams).
-- @return table Spec.
function EngineSpec.Resolve( Def, Params )
	if Params == nil then
		if type( Def ) ~= "table" then error( "ACE.EngineSpec.Resolve: need a definition or Params", 2 ) end

		local Spec = DeepCopy( Def )

		if Def.foreign then
			-- Foreign definitions carry no displacement, but their ids do: ACE-style "3.8-B8"
			-- leads with it, ACF-Extra-style "B8-3.8" trails it. Needed for the torque cap.
			if not IsNumber( Spec.displacement ) and type( Spec.id ) == "string" then
				local Litres = tonumber( Spec.id:match( "^%s*([%d.]+)%s*[A-Za-z-]" ) )
					or tonumber( Spec.id:match( "%-%s*([%d.]+)%s*$" ) )
				if Litres then Spec.displacement = Litres end
			end

			Spec.real = { torque = Spec.torque, peakpower = Spec.peakpower, weight = Spec.weight }
			ApplyCaps( Spec, ACE.EngineCaps[Spec.enginetype] or ACE.EngineCaps.Foreign )
		end
		return Spec
	end

	local Clean = EngineSpec.ClampParams( Params )
	if not Clean then
		error( "ACE.EngineSpec.Resolve: unknown motor type " .. tostring( type( Params ) == "table" and Params.Type ), 2 )
	end

	local Type = ACE.MotorTypes[Clean.Type]
	if Type.Upgrade and Clean.V < ( Type.Version or ParamsVersion ) then
		Clean = EngineSpec.ClampParams( Type.Upgrade( DeepCopy( Clean ), Clean.V ) ) or Clean
		Clean.V = Type.Version or ParamsVersion
	end

	local Spec = DeepCopy( Type.Resolve( DeepCopy( Clean ) ) )
	Spec.id        = Spec.id or "ace_custom"
	Spec.motortype = Clean.Type
	Spec.output    = Type.Output
	Spec.params    = Clean
	if Spec.output == "Thrust" then Spec.torque = Spec.torque or 0 end

	if Type.Model then
		local Parts, Hull, Info = Type.Model( DeepCopy( Clean ) )
		Spec.parts, Spec.hull = Parts, Hull
		-- The model resolver reports what it had to clamp (size scale limits) as notes.
		if type( Info ) == "table" and type( Info.Notes ) == "table" and #Info.Notes > 0 then
			Spec.notes = type( Spec.notes ) == "table" and Spec.notes or {}
			for _, Note in ipairs( Info.Notes ) do Spec.notes[#Spec.notes + 1] = Note end
		end
	end

	Spec.real = { torque = Spec.torque, peakpower = Spec.peakpower, weight = Spec.weight }

	ApplyCaps( Spec, Type.Caps or ACE.EngineCaps[Clean.Type] )

	local Balance = ACE.EngineBalance[Spec.fuel]
	if IsNumber( Balance ) and Balance ~= 1 then
		if IsNumber( Spec.torque ) then Spec.torque = Spec.torque * Balance end
		if IsNumber( Spec.peakpower ) then Spec.peakpower = Spec.peakpower * Balance end
	end

	return Spec
end

-- Client cache of the specs resolved from a networked Params string, keyed by entity.
local ClientSpecs = setmetatable( {}, { __mode = "k" } )

--- The stats a placed engine runs on. The one lookup every system uses, so a custom engine
-- behaves like a stock one with the same stats.
-- Server: the engine's own Spec (custom and foreign engines), else its definition by id.
-- Client: custom engines network their Params (NW string ACE_EngineParams, JSON); they are
-- resolved here with the same code and cached until the string changes.
-- @param Engine Entity|table An acf_engine.
-- @return table|nil The Spec or definition; nil when unknown (a client looking at a stock engine
-- gets nil and falls back to its own definition lookup).
function EngineSpec.Of( Engine )
	if not Engine then return nil end

	local Spec = Engine.Spec
	if Spec then return Spec end

	local Id = Engine.Id
	if Id ~= nil then
		local Engines = ACE.Weapons and ACE.Weapons.Engines
		return Engines and Engines[Id] or nil
	end

	if not Engine.GetNWString or not util or not util.JSONToTable then return nil end

	local Json = Engine:GetNWString( "ACE_EngineParams", "" )
	if Json == "" then return nil end

	local Cached = ClientSpecs[Engine]
	if Cached and Cached.Json == Json then return Cached.Spec end

	local Params = util.JSONToTable( Json )
	local Ok, Resolved = pcall( EngineSpec.Resolve, nil, Params )
	if not Ok then return nil end

	ClientSpecs[Engine] = { Json = Json, Spec = Resolved }
	return Resolved
end

-- Fires once after every autorun has run, so addons that register motor types from shared autorun
-- are in. Only on GMod: plain LuaJIT has no hook library.
if hook ~= nil and hook.Add and hook.Run then
	hook.Add( "Initialize", "ACE_MotorTypesReady", function()
		hook.Remove( "Initialize", "ACE_MotorTypesReady" )
		hook.Run( "ACE_MotorTypesReady" )
	end )
end
