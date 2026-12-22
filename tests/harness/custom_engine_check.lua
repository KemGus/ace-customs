-- custom_engine_check.lua
-- Checks that a custom engine behaves exactly like a stock engine with the same stats, in the
-- starter, the mobility model, the sound, the duplicator and the hot-swap (ENT:Update). Run with:
--   python tests/harness/run_custom_engine_check.py <output.json>
-- or by hand:
--   python -m gmodkit lua --file tests/harness/custom_engine_check.lua   (starts the run)
--   python -m gmodkit lua "return CUSTOM_CHECK_STATUS"                   (poll until "done")
-- Output: garrysmod/data/ace_custom_engine_check.json.
--
-- A throwaway motor type "HarnessPiston" (torque = Size * 100, weight = Size * 50) is registered, and
-- a throwaway stock definition "harness_stock" is given the very same stats. Both are removed at the end.

local OUT_FILE   = "ace_custom_engine_check.json"
local SIM_TICKS  = 300
local GEARBOX_ID = "1Gear-T-S"
local BASE_ID    = "5.7-V8"
local STOCK_ID   = "harness_stock"
local SIZE       = 4

CUSTOM_CHECK_STATUS = "starting"
file.Delete( OUT_FILE )

local Rows, Problems = {}, {}
local function Fail( Msg ) CUSTOM_CHECK_STATUS = "error: " .. tostring( Msg ) end
local function Problem( Msg ) Problems[#Problems + 1] = Msg end

-- The one stats table both engines are built from. Only the ids differ.
local function Stats( Size )
	local S = table.Copy( ACE.Weapons.Engines[BASE_ID] )
	S.id, S.name = nil, "Harness " .. Size
	S.torque     = Size * 100
	S.peakpower  = S.torque * S.peakpowerrpm / 9549
	S.weight     = Size * 50
	S.soundbanks = { { Sounds = { { Path = S.sound, RPM = 1000 } } } }
	return S
end

local function Register()
	ACE.DefineMotorType( "HarnessPiston", {
		Name   = "Harness piston",
		Output = "Shaft",
		Params = {
			{ Name = "Size", Kind = "number", Min = 1, Max = 10, Default = SIZE },
			{ Name = "Fuel", Kind = "enum", Options = { "Petrol", "Diesel" }, Default = "Petrol" },
		},
		Resolve = function( P ) return Stats( P.Size ) end,
	} )

	local Def = Stats( SIZE )
	Def.id = STOCK_ID
	ACE.Weapons.Engines[STOCK_ID] = Def
end

local function Unregister()
	ACE.MotorTypes.HarnessPiston = nil
	ACE.MotorTypes.HarnessBroken = nil
	ACE.Weapons.Engines[STOCK_ID] = nil
end

-- Whether two values are the same, numbers within a relative tolerance.
local function Same( A, B, Tol )
	if type( A ) == "number" and type( B ) == "number" then
		return math.abs( A - B ) <= ( Tol or 1e-6 ) * math.max( 1, math.abs( A ), math.abs( B ) )
	end
	if type( A ) == "table" and type( B ) == "table" then
		for K, V in pairs( A ) do if not Same( V, B[K], Tol ) then return false end end
		for K in pairs( B ) do if A[K] == nil then return false end end
		return true
	end
	return A == B
end

-- Everything ApplyEngine derives from the stats, plus what the model, the starter and the sound make of it.
local function Static( Eng )
	local S = {}
	for _, K in ipairs( { "Weight", "BaseTorque", "PeakTorque", "peakkw", "PeakKwRPM", "PeakTqRPM", "IdleRPM",
		"PeakMinRPM", "PeakMaxRPM", "LimitRPM", "iselec", "FlywheelOverride", "IsTrans", "FuelType",
		"EngineType", "Efficiency", "FuelUse", "MaxDB", "TorqueScale", "RequiresDriver", "SoundPath", "DefaultSound",
		"SoundPitch", "ThermalSurfaceArea", "Model" } ) do
		S[K] = Eng[K]
	end
	S.curve = Eng.TorqueCurve
	S.model = Eng:GetModel()
	S.wireName = Eng:GetNWString( "WireName" )

	local Spec = ACE.Mobility.EngineSpec( Eng, Eng.FuelType )
	S.mob = {
		kind = Spec.Kind, dispL = Spec.DispL, cylinders = Spec.Cylinders, inertia = Spec.Inertia,
		wot2000 = ACE.Mobility.Engine.IndicatedWOT( Spec, 2000 * math.pi / 30 ),
		wot4000 = ACE.Mobility.Engine.IndicatedWOT( Spec, 4000 * math.pi / 30 ),
		curve3000 = ACE.Mobility.EngineCurveSample( ACE.EngineSpec.Of( Eng ), 3000 ),
	}
	Spec.StarterMul = 1
	S.mob.stall, S.mob.stallW = ACE.Mobility.Engine.StarterRating( Spec )
	S.mob.startTime = ACE.Mobility.Engine.SimulateStart( Spec, { AirC = 20, BlockC = 20, CoolantC = 20, MaxTime = 15 } )

	local Banks = ACE.EngineSound.GetBanks( Eng )
	S.sound = { banks = Banks and #Banks or 0, first = Banks and Banks[1] and Banks[1].Sounds[1].Path or "none" }
	return S
end

-- Differences between two Static tables, as a list of keys.
local function Diff( A, B, Tol )
	local Out = {}
	for K, V in pairs( A ) do if not Same( V, B[K], Tol ) then Out[#Out + 1] = K end end
	for K in pairs( B ) do if A[K] == nil then Out[#Out + 1] = K end end
	table.sort( Out )
	return Out
end

local function Freeze( E )
	local P = E:GetPhysicsObject()
	if IsValid( P ) then P:EnableMotion( false ) end
end

GKV.EnsureOwner( 0, function( Owner, Err )
	if not Owner then return Fail( Err ) end

	local Ents = {}
	local function Cleanup()
		for _, E in ipairs( Ents ) do if IsValid( E ) then E:Remove() end end
		Unregister()
	end
	local function Try( Name, f )
		local ok, err = pcall( f )
		if not ok then Problem( Name .. ": " .. tostring( err ) ) end
	end
	local Z = GKV.GroundZ( 0, 0 ) + 400
	local function PosAt( I ) return Vector( -3850 + I * 700, -3000, Z ) end

	Register()
	local Params = { Type = "HarnessPiston", Size = SIZE }

	-- Spawns an engine through the normal make path with a gearbox and a tank, and starts it.
	local function Rig( Pos, Id, P )
		local Eng = ACE.MakeEngine( Owner, Pos, Angle( 0, 0, 0 ), Id, P and 1 or nil, P )
		assert( IsValid( Eng ), "engine " .. Id .. " did not spawn" )
		Ents[#Ents + 1] = Eng
		Freeze( Eng )

		local Gear = ACE.MakeGearbox( Owner, Pos, Angle( 0, 0, 0 ), GEARBOX_ID, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.5 )
		Ents[#Ents + 1] = Gear
		Freeze( Gear )
		local OutW = Eng:LocalToWorld( Eng.Out )
		local Dir = Eng.IsTrans and -Eng:GetRight() or Eng:GetForward()
		Gear:SetPos( Gear:GetPos() + ( OutW - Dir * 30 - Gear:LocalToWorld( Gear.In ) ) )
		local Linked, Msg = Eng:Link( Gear )

		local Tank = ACE.MakeFuelTank( Owner, Pos + Vector( 0, 250, 0 ), Angle( 0, 0, 0 ), "Tank_4x4x2", "Tank_4x4x2", "Petrol", "Box" )
		Ents[#Ents + 1] = Tank
		Freeze( Tank )
		Eng:Link( Tank )
		return Eng, Gear, Linked, Msg
	end

	local Custom, Stock, CustomGear, StockGear, CGLinked, SGLinked, CGMsg
	local Result = { problems = Problems, simTicks = SIM_TICKS, size = SIZE }

	Try( "setup", function()
		Custom, CustomGear, CGLinked, CGMsg = Rig( PosAt( 0 ), "ace_custom", Params )
		Stock, StockGear, SGLinked = Rig( PosAt( 1 ), STOCK_ID )
		Result.gearLinked = { custom = CGLinked == true, stock = SGLinked == true, msg = CGMsg }
		if not CGLinked then Problem( "custom engine did not link the gearbox: " .. tostring( CGMsg ) ) end

		Result.custom = { id = Custom.Id, hasSpec = Custom.Spec ~= nil, hasParams = Custom.ACE_EngineParams ~= nil,
			nw = Custom:GetNWString( "ACE_EngineParams" ) }
		Result.stock = { id = Stock.Id, hasSpec = Stock.Spec ~= nil, hasParams = Stock.ACE_EngineParams ~= nil,
			nw = Stock:GetNWString( "ACE_EngineParams" ), specVersion = Stock.ACE_SpecVersion }
		if Stock.Spec ~= nil or Stock.ACE_EngineParams ~= nil or Stock.ACE_SpecVersion ~= nil then
			Problem( "a stock engine carries custom-engine fields" )
		end

		Result.staticCustom = Static( Custom )
		Result.staticStock = Static( Stock )
		Result.staticDiff = Diff( Result.staticCustom, Result.staticStock )
		if #Result.staticDiff > 0 then Problem( "static stats differ: " .. table.concat( Result.staticDiff, "," ) ) end

		-- Starter size 2 adds starter and battery mass from the engine's own rating.
		for _, E in ipairs( { Custom, Stock } ) do E:SetStarterSetup( { Size = 2 } ) end
		Result.starterWeight = { custom = Custom.Weight, stock = Stock.Weight, extraCustom = Custom.StarterExtraKg, extraStock = Stock.StarterExtraKg }
		if not Same( Custom.Weight, Stock.Weight ) or Custom.StarterExtraKg == 0 or Custom.StarterExtraKg == nil then
			Problem( "starter mass differs or is zero" )
		end
		for _, E in ipairs( { Custom, Stock } ) do E:SetStarterSetup( { Size = 1 } ) end

		-- Sound: replacing the sound and resetting it goes back to the engine's own.
		local Tool = ACE.SoundToolSupport["acf_engine"]
		Result.soundReset = {}
		for Name, E in pairs( { custom = Custom, stock = Stock } ) do
			Tool.SetSound( E, { Sound = "x/y.wav", Pitch = 50 } )
			Tool.ResetSound( E )
			Result.soundReset[Name] = { path = E.SoundPath, pitch = E.SoundPitch }
		end
		if not Same( Result.soundReset.custom, Result.soundReset.stock ) then Problem( "sound reset differs" ) end

		for _, E in ipairs( { Custom, Stock } ) do
			E.RequiresDriver = false
			WireLib.TriggerInput( E, "Active", 1 )
			WireLib.TriggerInput( E, "Throttle", 100 )
		end
	end )

	if not IsValid( Custom ) or not IsValid( Stock ) then
		Result.problems = Problems
		file.Write( OUT_FILE, util.TableToJSON( Result, true ) )
		Cleanup()
		CUSTOM_CHECK_STATUS = "done"
		return
	end

	local Ticks = 0
	local HookName = "ace_custom_engine_check"
	local Pasted

	-- Phase 2 runs once the engines have run SIM_TICKS ticks.
	local function AfterRun()
		Try( "run", function()
			local function Dyn( E )
				local State = E.MobState or {}
				return { flyRPM = E.FlyRPM, running = State.Running == true, stalled = E.Stalled == true,
					torque = E.Torque, mobW = State.W, heat = E.Heat }
			end
			Result.runCustom, Result.runStock = Dyn( Custom ), Dyn( Stock )
			Result.runDiff = Diff( Result.runCustom, Result.runStock, 1e-3 )
			if #Result.runDiff > 0 then Problem( "running state differs: " .. table.concat( Result.runDiff, "," ) ) end
			if not Result.runCustom.running then Problem( "custom engine did not start" ) end
			if not Result.runCustom.flyRPM or Result.runCustom.flyRPM < Custom.IdleRPM * 0.5 then Problem( "custom engine FlyRPM is dead" ) end
		end )

		-- Duplicator Copy/Paste of the custom engine.
		Try( "paste", function()
			local Dupe = { Entities = {}, Constraints = {} }
			duplicator.Copy( Custom, Dupe )
			local Saved = nil
			for _, D in pairs( Dupe.Entities ) do
				Saved = D.ACE_EngineParams
				D.Pos = D.Pos + Vector( 0, -250, 0 )
			end
			Result.dupeSaved = Saved
			if not Saved or Saved.Type ~= "HarnessPiston" then Problem( "the dupe did not store the Params" ) end
			local Created = duplicator.Paste( Owner, Dupe.Entities, Dupe.Constraints )
			for _, P in pairs( Created ) do
				Ents[#Ents + 1] = P
				Freeze( P )
				Pasted = P
			end
		end )

		local Wait = 0
		hook.Add( "Tick", HookName, function()
			Wait = Wait + 1
			if Wait < 5 then return end
			hook.Remove( "Tick", HookName )

			Try( "pasteCheck", function()
				if not IsValid( Pasted ) then return Problem( "no pasted engine" ) end
				Result.pasted = { id = Pasted.Id, hasSpec = Pasted.Spec ~= nil, params = Pasted.ACE_EngineParams,
					nw = Pasted:GetNWString( "ACE_EngineParams" ) }
				local Fresh = Static( Pasted )
				Result.pasteDiff = Diff( Fresh, Result.staticCustom )
				-- The starter size was restored to 1 before the run, so weights match.
				if #Result.pasteDiff > 0 then Problem( "pasted stats differ: " .. table.concat( Result.pasteDiff, "," ) ) end
				if Pasted.Id ~= "ace_custom" or not Same( Pasted.ACE_EngineParams, Custom.ACE_EngineParams ) then
					Problem( "pasted Params or id differ" )
				end
			end )

			-- A motor type whose Resolve errors, and an unregistered type: the spawn and the paste must
			-- not throw, must not leave a half-made engine, and fall back to one stock engine each.
			Try( "brokenType", function()
				ACE.DefineMotorType( "HarnessBroken", {
					Name = "Harness broken", Output = "Shaft",
					Params = { { Name = "Size", Kind = "number", Min = 1, Max = 10, Default = 1 } },
					Resolve = function() error( "harness: Resolve always errors" ) end,
				} )
				local Row = {}
				for _, Type in ipairs( { "HarnessBroken", "HarnessNoSuchType" } ) do
					local P = { Type = Type, Size = 2 }
					local Before = #ents.FindByClass( "acf_engine" )
					local Made, Eng = pcall( ACE.MakeEngine, Owner, PosAt( 14 ), Angle( 0, 0, 0 ), "ace_custom", 1, P )
					if not Made then Problem( Type .. ": MakeEngine threw: " .. tostring( Eng ) ) end
					if Made and IsValid( Eng ) then Ents[#Ents + 1] = Eng; Freeze( Eng ) end

					local Dupe = { Entities = {}, Constraints = {} }
					duplicator.Copy( Custom, Dupe )
					for _, D in pairs( Dupe.Entities ) do
						D.ACE_EngineParams = table.Copy( P )
						D.Pos = D.Pos + Vector( 0, 400, 0 )
					end
					local Pasted, Created = pcall( duplicator.Paste, Owner, Dupe.Entities, Dupe.Constraints )
					if not Pasted then Problem( Type .. ": paste threw: " .. tostring( Created ) ) end
					for _, E in pairs( Pasted and Created or {} ) do Ents[#Ents + 1] = E; Freeze( E ) end

					local After = ents.FindByClass( "acf_engine" )
					local Bad = 0
					for _, E in ipairs( After ) do
						if E.Id == nil or E.Weight == nil then Bad = Bad + 1 end
					end
					-- Two new engines, both stock: the made one and the pasted one.
					Row[Type] = { added = #After - Before, halfMade = Bad, fallbackId = IsValid( Eng ) and Eng.Id or nil }
					if #After - Before ~= 2 then Problem( Type .. ": expected 2 fallback engines, got " .. ( #After - Before ) ) end
					if Bad > 0 then Problem( Type .. ": " .. Bad .. " half-made engine(s) left" ) end
					if not IsValid( Eng ) or Eng.Id ~= "5.7-V8" then Problem( Type .. ": no stock fallback" ) end
				end
				Result.brokenType = Row
			end )

			-- Hot-swap: new Params, a stock id, and back.
			Try( "update", function()
				for _, E in ipairs( { Custom, Stock } ) do WireLib.TriggerInput( E, "Active", 0 ) end

				local Ang, Pos = Custom:GetAngles(), Custom:GetPos()
				local function Swap( Id, P ) return Custom:Update( { Owner, Pos, Ang, Id, P } ) end
				-- A freshly made engine with the same inputs, to compare the swapped one with.
				local Spot = 3
				local function Fresh( Id, P )
					local E = ACE.MakeEngine( Owner, PosAt( Spot ), Angle( 0, 0, 0 ), Id, P and 1 or nil, P )
					Spot = Spot + 1
					Ents[#Ents + 1] = E
					Freeze( E )
					return Static( E ), E
				end
				local function Step( Name, Id, P, ExpectId )
					local Ok, Msg = Swap( Id, P )
					local Row = { ok = Ok == true, msg = Msg, id = Custom.Id, hasSpec = Custom.Spec ~= nil,
						hasParams = Custom.ACE_EngineParams ~= nil, nw = Custom:GetNWString( "ACE_EngineParams" ) }
					if not Ok then Problem( Name .. ": " .. tostring( Msg ) ) end
					if Custom.Id ~= ExpectId then Problem( Name .. ": id is " .. tostring( Custom.Id ) ) end
					local FreshStatic = Fresh( Id, P )
					Row.diffVsFresh = Diff( Static( Custom ), FreshStatic )
					if #Row.diffVsFresh > 0 then Problem( Name .. ": differs from a fresh engine: " .. table.concat( Row.diffVsFresh, "," ) ) end
					Result["update_" .. Name] = Row
					return Row
				end

				Step( "toNewParams", "ace_custom", { Type = "HarnessPiston", Size = 6 }, "ace_custom" )
				local R = Step( "toStock", BASE_ID, nil, BASE_ID )
				if R.hasSpec or R.hasParams or R.nw ~= "" then Problem( "toStock: custom fields left behind" ) end
				Step( "backToCustom", "ace_custom", Params, "ace_custom" )
				Result.backEqualsOriginal = Diff( Static( Custom ), Result.staticCustom )
				if #Result.backEqualsOriginal > 0 then Problem( "back-to-custom differs from the original: " .. table.concat( Result.backEqualsOriginal, "," ) ) end

				-- Updating by Params to an unknown motor type is refused, the engine stays as it was.
				local Before = Custom.ACE_EngineParams
				local Ok = Swap( "nope-id", nil )
				Result.unknownRefused = Ok == false and Custom.ACE_EngineParams == Before
				if not Result.unknownRefused then Problem( "an unknown id was not refused" ) end
			end )

			Result.problems = Problems
			Result.ok = #Problems == 0
			file.Write( OUT_FILE, util.TableToJSON( Result, true ) )
			Cleanup()
			CUSTOM_CHECK_STATUS = "done"
		end )
	end

	hook.Add( "Tick", HookName, function()
		Ticks = Ticks + 1
		if Ticks < SIM_TICKS then return end
		hook.Remove( "Tick", HookName )
		local ok, err = pcall( AfterRun )
		if not ok then Problem( "AfterRun: " .. tostring( err ) ) end
	end )
	CUSTOM_CHECK_STATUS = "running"
end )

return "started"
