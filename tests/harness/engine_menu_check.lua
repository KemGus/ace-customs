-- engine_menu_check.lua
-- Checks the server half of the custom engine editor in the ACE menu (P9a): a design the menu
-- sent is clamped and kept, and the ACE menu tool's left click spawns / updates a custom engine
-- from it through ACE.MakeEngine with Params, like a stock engine. Run with:
--   python tests/harness/run_engine_menu_check.py <output.json>
-- Output: garrysmod/data/ace_engine_menu_check.json.
--
-- The motor type "HarnessMenuPiston" is a stub registered only here and removed at the end.
-- The net message itself (client to server) needs a real client and is not exercised; the
-- receiver calls ACE.SetCustomEngineParams, which is.

local OUT_FILE = "ace_engine_menu_check.json"
ENGINE_MENU_STATUS = "starting"
file.Delete( OUT_FILE )

local Problems = {}
local function Problem( Msg ) Problems[#Problems + 1] = Msg end

local function Register()
	ACE.DefineMotorType( "HarnessMenuPiston", {
		Name   = "Harness menu piston",
		Output = "Shaft",
		Params = {
			{ Name = "Size", Kind = "number", Min = 1, Max = 10, Step = 0.5, Default = 4, Unit = "L", Desc = "Size" },
			{ Name = "Fuel", Kind = "enum", Options = { "Petrol", "Diesel" }, Default = "Petrol" },
			{ Name = "Turbo", Kind = "bool", Default = false },
		},
		Resolve = function( P )
			local S = table.Copy( ACE.Weapons.Engines["5.7-V8"] )
			S.id, S.name = nil, "Harness " .. P.Size
			S.torque     = P.Size * 100
			S.peakpower  = S.torque * S.peakpowerrpm / 9549
			S.weight     = P.Size * 50
			S.soundbanks = { { Sounds = { { Path = S.sound, RPM = 1000 } } } }
			return S
		end,
		Caps = { KWPerKg = 0.2 },
	} )
end

local function Unregister() ACE.MotorTypes.HarnessMenuPiston = nil end

GKV.EnsureOwner( 0, function( Owner, Err )
	if not Owner then ENGINE_MENU_STATUS = "error: " .. tostring( Err ) return end

	local Ents = {}
	local Result = { problems = Problems }
	local function Try( Name, f )
		local ok, err = pcall( f )
		if not ok then Problem( Name .. ": " .. tostring( err ) ) end
	end

	Try( "all", function()
		Register()

		-- Shared editor logic is loaded on the server too.
		local Editor = ACE.EngineEditor
		if not Editor then return Problem( "ACE.EngineEditor missing" ) end
		local Types = Editor.TypeList()
		Result.types = #Types
		-- The stub plus the real motor types (Piston) that ACE registers itself.
		local HasStub = false
		for _, T in ipairs( Types ) do if T.Id == "HarnessMenuPiston" then HasStub = true end end
		if not HasStub then Problem( "TypeList: the stub is missing from " .. #Types .. " types" ) end

		local Lines = Editor.StatsLines( Editor.NewParams( "HarnessMenuPiston" ) )
		Result.stats = Lines
		if not Lines then Problem( "StatsLines gave no lines" ) end

		-- A hostile design: out of range, wrong enum, extra keys.
		local Ok = ACE.SetCustomEngineParams( Owner, { Type = "HarnessMenuPiston", Size = 999, Fuel = "Bogus", Turbo = "yes", Junk = 1 } )
		local Kept = ACE.GetCustomEngineParams( Owner )
		Result.hostileKept = Kept
		if not Ok or not Kept then return Problem( "hostile design was not kept clamped" ) end
		if Kept.Size ~= 10 or Kept.Fuel ~= "Petrol" or Kept.Turbo ~= false or Kept.Junk ~= nil then Problem( "design not clamped" ) end

		local Bad, Why = ACE.SetCustomEngineParams( Owner, { Type = "NoSuchType" } )
		Result.unknownRefused = { ok = Bad, why = Why }
		if Bad then Problem( "unknown motor type accepted" ) end
		if ACE.GetCustomEngineParams( Owner ).Size ~= 10 then Problem( "a refused design replaced the kept one" ) end
		if ACE.SetCustomEngineParams( Owner, "x" ) then Problem( "a non-table design was accepted" ) end

		-- The ACE menu tool, left click, as the menu leaves it: type Engines, id ace_custom.
		local Tool = weapons.GetStored( "gmod_tool" ).Tool.acemenu
		local Fake = setmetatable( {
			GetOwner = function() return Owner end,
			GetClientInfo = function( _, Key ) return ( { type = "Engines", id = "ace_custom" } )[Key] or "" end,
			GetClientNumber = function( _, Key ) return Key == "eng_startersize" and 1 or 0 end,
		}, { __index = Tool } )

		local Z = GKV.GroundZ( 0, 0 ) + 400
		local function Click( Entity )
			local Before = {}
			for _, E in ipairs( ents.FindByClass( "acf_engine" ) ) do Before[E] = true end
			local Res = Fake.LeftClick( Fake, { Entity = Entity or game.GetWorld(), HitPos = Vector( -3500, -3500, Z ), HitNormal = Vector( 0, 0, 1 ) } )
			local New
			for _, E in ipairs( ents.FindByClass( "acf_engine" ) ) do if not Before[E] then New = E end end
			if New then Ents[#Ents + 1] = New end
			return Res, New
		end

		ACE.SetCustomEngineParams( Owner, { Type = "HarnessMenuPiston", Size = 6, Fuel = "Diesel" } )
		local Res, Eng = Click()
		if Res ~= true or not IsValid( Eng ) then return Problem( "left click did not spawn a custom engine" ) end
		Result.spawned = { id = Eng.Id, params = Eng.ACE_EngineParams, weight = Eng.Weight, torque = Eng.PeakTorque, owner = Eng:CPPIGetOwner() == Owner }
		if Eng.Id ~= "ace_custom" then Problem( "spawned id " .. tostring( Eng.Id ) ) end
		if not Eng.ACE_EngineParams or Eng.ACE_EngineParams.Size ~= 6 or Eng.ACE_EngineParams.Fuel ~= "Diesel" then Problem( "spawned engine lost its Params" ) end
		-- Weight 6 * 50 = 300 kg is unaffected by caps (they scale torque and power), plus any starter mass.
		if math.abs( Eng.Weight - 300 ) > 80 then Problem( "weight " .. tostring( Eng.Weight ) .. " is not near 300" ) end
		local Spec = ACE.EngineSpec.Resolve( nil, Eng.ACE_EngineParams )
		Result.capped = Spec.capped
		if not Spec.capped or #Spec.capped == 0 then Problem( "the stub's cap did not apply" ) end

		-- Click on the placed engine with a different design: it is updated in place.
		ACE.SetCustomEngineParams( Owner, { Type = "HarnessMenuPiston", Size = 8 } )
		local Res2, Eng2 = Click( Eng )
		Result.updated = { ok = Res2, size = Eng.ACE_EngineParams and Eng.ACE_EngineParams.Size, madeNew = Eng2 ~= nil }
		if Res2 ~= true or Eng2 or not Eng.ACE_EngineParams or Eng.ACE_EngineParams.Size ~= 8 then Problem( "update in place failed" ) end

		-- No design on the server: refused, nothing spawned.
		Owner.ACE_CustomEngineParams = nil
		local Res3, Eng3 = Click()
		Result.noDesign = { res = Res3, spawned = Eng3 ~= nil }
		if Res3 ~= false or Eng3 then Problem( "a click without a design should be refused" ) end

		-- A design whose type was unregistered after the upload is refused too.
		ACE.SetCustomEngineParams( Owner, { Type = "HarnessMenuPiston" } )
		Unregister()
		local Res4, Eng4 = Click()
		Result.typeGone = { res = Res4, spawned = Eng4 ~= nil }
		if Res4 ~= false or Eng4 then Problem( "a click for an unregistered type should be refused" ) end
	end )

	Owner.ACE_CustomEngineParams = nil
	for _, E in ipairs( Ents ) do if IsValid( E ) then E:Remove() end end
	Unregister()
	Result.problems = Problems
	Result.ok = #Problems == 0
	file.Write( OUT_FILE, util.TableToJSON( Result, true ) )
	ENGINE_MENU_STATUS = "done"
end )

return "started"
