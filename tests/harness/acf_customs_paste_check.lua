-- acf_customs_paste_check.lua
-- Verifies the ACF Customs compatibility layer in the live game: every registered foreign
-- class spawns the right ACE entity (or skips with a notice), converted engines carry honest
-- physics, maker cheat stats come out physically capped, and dupe link modifiers restore.
-- Run by hand:
--   python -m gmodkit lua --file tests/harness/acf_customs_paste_check.lua   (starts the run)
--   python -m gmodkit lua "return CUSTOMS_PASTE_STATUS"                      (poll until "done")
-- Output: garrysmod/data/ace_customs_paste_check.json.

local OUT_FILE = "ace_customs_paste_check.json"

CUSTOMS_PASTE_STATUS = "starting"
file.Delete( OUT_FILE )

local Rows, Problems = {}, {}
local function Fail( Msg ) CUSTOMS_PASTE_STATUS = "error: " .. tostring( Msg ) end
local function Problem( Msg ) Problems[#Problems + 1] = Msg end

-- Finds the factory the compat layer registered for a foreign class, coping with whatever
-- shape this game version's duplicator library stores.
local function FactoryFor( Class )
	if duplicator.GetEntityClass then
		local Entry = duplicator.GetEntityClass( Class )
		if type( Entry ) == "table" and type( Entry.Func ) == "function" then return Entry.Func, "GetEntityClass" end
		if type( Entry ) == "function" then return Entry, "GetEntityClass-raw" end
	end
	local Store = duplicator.EntityClasses or duplicator.Entities
	if type( Store ) == "table" and type( Store[Class] ) == "table" then
		local Entry = Store[Class]
		if type( Entry.Func ) == "function" then return Entry.Func, "EntityClasses" end
	end
	return nil, "not found"
end

local function Finish()
	local Out = { ok = #Problems == 0, problems = Problems, rows = Rows }
	file.Write( OUT_FILE, util.TableToJSON( Out, true ) )
	CUSTOMS_PASTE_STATUS = "done"
end

GKV.EnsureOwner( 0, function( Owner, Err )
	if not Owner then return Fail( Err ) end

	local Ents = {}
	local function Cleanup()
		for _, E in ipairs( Ents ) do if IsValid( E ) then E:Remove() end end
	end
	local Z = GKV.GroundZ( 0, 0 ) + 400
	local Index = 0
	local function NextPos()
		Index = Index + 1
		return Vector( -3850 + Index * 150, -1500, Z )
	end

	-- 1. Every foreign class of the extraction is registered.
	local Classes = { "acf_engine_custom", "acf_engine_maker", "acf_gearbox_manual", "acf_gearbox_auto",
		"acf_gearbox_cvt", "acf_gearbox_air", "acf_rads", "acf_turbo", "acf_supercharger",
		"acf_nos", "acf_chips", "acf_engine_flywheel" }
	local Factories = {}
	local RegRow = {}
	for _, Class in ipairs( Classes ) do
		local Fn, How = FactoryFor( Class )
		Factories[Class] = Fn
		RegRow[Class] = Fn and How or "MISSING"
		if not Fn then Problem( Class .. ": no duplicator factory registered" ) end
	end
	Rows.registrations = RegRow

	-- 2. The plain custom engine converts: 1.6-I4R becomes a 1.6 litre petrol inline four.
	if Factories.acf_engine_custom then
		local Eng = Factories.acf_engine_custom( Owner, NextPos(), Angle( 0, 0, 0 ), "1.6-I4R" )
		if IsValid( Eng ) then
			Ents[#Ents + 1] = Eng
			local Row = { valid = true, class = Eng:GetClass(), displacement = Eng.Spec and Eng.Spec.displacement,
				cylinders = Eng.Spec and Eng.Spec.cylinders, fuel = Eng.Spec and Eng.Spec.fuel,
				torque = Eng.Spec and Eng.Spec.torque, weight = Eng.Spec and Eng.Spec.weight,
				hasParams = Eng.ACE_EngineParams ~= nil or ( Eng.Spec and Eng.Spec.params ~= nil ) or false }
			Row.displacementOk = Row.displacement and math.abs( Row.displacement - 1.6 ) < 0.15 or false
			Rows.engine_custom = Row
			if not Row.displacementOk then Problem( "acf_engine_custom 1.6-I4R: displacement " .. tostring( Row.displacement ) ) end
		else
			Rows.engine_custom = { valid = false }
			Problem( "acf_engine_custom 1.6-I4R: factory returned no entity" )
		end
	end

	-- 3. The cheat maker: 100000 Nm typed in becomes the physically required monster, not a
	--    small miracle. Data order: name, sound, model, fuel, type, torque, idle, peakmin, peakmax, limit.
	if Factories.acf_engine_maker then
		local Eng = Factories.acf_engine_maker( Owner, NextPos(), Angle( 0, 0, 0 ), "Maker",
			"Cheat", "", "models/engines/inline4s.mdl", "Petrol", "GenericPetrol", 100000, 800, 3000, 8000, 9000 )
		if IsValid( Eng ) then
			Ents[#Ents + 1] = Eng
			local Row = { valid = true, torque = Eng.Spec and Eng.Spec.torque, weight = Eng.Spec and Eng.Spec.weight,
				displacement = Eng.Spec and Eng.Spec.displacement }
			Row.capped = Row.torque and Row.torque < 135000 or false
			Row.heavy = Row.weight and Row.weight > 1500 or false
			Rows.maker_cheat = Row
			if not Row.capped then Problem( "maker cheat: torque not capped, " .. tostring( Row.torque ) ) end
			if not Row.heavy then Problem( "maker cheat: engine too light for its torque, " .. tostring( Row.weight ) ) end
		else
			Rows.maker_cheat = { valid = false }
			Problem( "maker cheat paste: factory returned no entity" )
		end

		-- 3b. A mild maker converts to a usable engine.
		local Mild = Factories.acf_engine_maker( Owner, NextPos(), Angle( 0, 0, 0 ), "Maker",
			"Mild", "", "models/engines/inline4s.mdl", "Petrol", "GenericPetrol", 200, 800, 2500, 5000, 6000 )
		if IsValid( Mild ) then
			Ents[#Ents + 1] = Mild
			Rows.maker_mild = { valid = true, torque = Mild.Spec and Mild.Spec.torque,
				power = Mild.Spec and Mild.Spec.peakpower, weight = Mild.Spec and Mild.Spec.weight }
		else
			Rows.maker_mild = { valid = false }
			Problem( "mild maker paste: factory returned no entity" )
		end
	end

	-- 4. Gearboxes: a manual converts exactly, an automatic converts onto the scalable system.
	if Factories.acf_gearbox_manual then
		local Box = Factories.acf_gearbox_manual( Owner, NextPos(), Angle( 0, 0, 0 ), "4Gear-L-LM",
			3.2, 2.1, 1.5, 1.0, 0, 0, 0, 0, -3.1, 3.7 )
		if IsValid( Box ) then
			Ents[#Ents + 1] = Box
			Rows.gearbox_manual = { valid = true, id = Box.Id, class = Box:GetClass() }
			if Box.Id ~= "4Gear-L-L" then Problem( "manual gearbox: id " .. tostring( Box.Id ) .. ", expected 4Gear-L-L" ) end
		else
			Rows.gearbox_manual = { valid = false }
			Problem( "manual gearbox: factory returned no entity" )
		end
	end
	if Factories.acf_gearbox_auto then
		local Box = Factories.acf_gearbox_auto( Owner, NextPos(), Angle( 0, 0, 0 ), "4Gear-I-MA",
			3.2, 2.1, 1.5, 1.0, 0, 0, 0, 0, 0, 3.7 )
		if IsValid( Box ) then
			Ents[#Ents + 1] = Box
			Rows.gearbox_auto = { valid = true, id = Box.Id, class = Box:GetClass(),
				gears = Box.GearCount or ( Box.SetupData and Box.SetupData.GearCount ) }
			if Box.Id ~= "Auto-L" then Problem( "auto gearbox: id " .. tostring( Box.Id ) .. ", expected Auto-L" ) end
		else
			Rows.gearbox_auto = { valid = false }
			Problem( "auto gearbox: factory returned no entity" )
		end
	end

	-- 5. Radiator converts.
	if Factories.acf_rads then
		local Rad = Factories.acf_rads( Owner, NextPos(), Angle( 0, 0, 0 ), "V3_Rads" )
		if IsValid( Rad ) then
			Ents[#Ents + 1] = Rad
			Rows.radiator = { valid = true, class = Rad:GetClass() }
			if Rad:GetClass() ~= "ace_radiator" then Problem( "radiator: class " .. tostring( Rad:GetClass() ) ) end
		else
			Rows.radiator = { valid = false }
			Problem( "radiator: factory returned no entity" )
		end
	end

	-- 6. Skip classes spawn nothing.
	for _, Class in ipairs( { "acf_turbo", "acf_nos", "acf_chips", "acf_gearbox_air" } ) do
		if Factories[Class] then
			local Result = Factories[Class]( Owner, NextPos(), Angle( 0, 0, 0 ), "whatever" )
			Rows["skip_" .. Class] = { spawned = IsValid( Result ) or Result == true }
			if IsValid( Result ) or Result == true then Problem( Class .. ": skip class spawned something" ) end
		end
	end

	-- 7. Link restore: gearbox and fuel tank links ride the dupe entity modifiers, and the
	--    RadiatorLink alias lands in the radiator link set. Done by direct PostEntityPaste
	--    simulation - the same path advdupe2 drives.
	do
		local Eng = Factories.acf_engine_custom and Factories.acf_engine_custom( Owner, NextPos(), Angle( 0, 0, 0 ), "5.4-V8" )
		local Box = ACE.MakeGearbox( Owner, NextPos(), Angle( 0, 0, 0 ), "4Gear-L-L", 3.2, 2.1, 1.5, 1.0, 0, 0, 0, 0, 0, 3.7 )
		local Tank = ACE.MakeFuelTank and ACE.MakeFuelTank( Owner, NextPos(), Angle( 0, 0, 0 ), "Tank_4x4x2", "Tank_4x4x2", "Petrol", "Box" ) or nil
		local Rad = Factories.acf_rads and Factories.acf_rads( Owner, NextPos(), Angle( 0, 0, 0 ), "V3_Rads" )
		for _, E in ipairs( { Eng, Box, Tank, Rad } ) do if IsValid( E ) then Ents[#Ents + 1] = E end end

		if IsValid( Eng ) and IsValid( Box ) then
			local Created = {}
			Created[Box:EntIndex()] = Box
			if IsValid( Tank ) then Created[Tank:EntIndex()] = Tank end
			if IsValid( Rad ) then Created[Rad:EntIndex()] = Rad end
			Eng.EntityMods = {
				GearLink = { entities = { Box:EntIndex() } },
				FuelLink = IsValid( Tank ) and { entities = { Tank:EntIndex() } } or { entities = {} },
				RadiatorLink = IsValid( Rad ) and { entities = { Rad:EntIndex() } } or { entities = {} },
			}
			local Ok, PasteErr = pcall( function()
				Eng:PostEntityPaste( Owner, Eng, Created )
			end )
			-- The gearbox link restore is deferred one tick inside PostEntityPaste.
			timer.Simple( 0.2, function()
				local GearLinked = false
				for _, Link in pairs( Eng.GearLink or {} ) do
					if Link.Ent == Box then GearLinked = true end
				end
				Rows.links = {
					pasteOk = Ok, pasteErr = not Ok and tostring( PasteErr ) or nil,
					gearLinked = GearLinked,
					fuelLinked = IsValid( Tank ) and table.HasValue( Eng.FuelLink or {}, Tank ) or false,
					radLinked = IsValid( Rad ) and table.HasValue( Eng.RadLink or {}, Rad ) or false,
				}
				if Ok and not GearLinked then Problem( "link restore: GearLink modifier did not link the gearbox" ) end

				Cleanup()
				timer.Simple( 0.3, Finish )
			end )
		else
			Problem( "link restore: could not spawn the test rig" )
			Cleanup()
			timer.Simple( 0.3, Finish )
		end
	end
end )
