-- piston_check.lua
-- Spawns real Piston custom engines through the path the ACE menu uses (ACE.SetCustomEngineParams, then the ACE
-- menu tool's left click with id ace_custom), runs them with a fuel tank, throttle open, and reports the stats
-- and how far the flywheel got. Run with:
--   python tests/harness/run_piston_check.py <output.json>
-- Output: garrysmod/data/ace_piston_check.json.

local OUT_FILE  = "ace_piston_check.json"
local SIM_TICKS = 400
PISTON_CHECK_STATUS = "starting"
file.Delete( OUT_FILE )

-- Name, params. The first is S65-like (BMW S65B40 4.0 L V8, 98 RON), the second a truck-diesel-like turbo I6.
local Cases = {
	{ Name = "S65-like V8", Params = { Type = "Piston", Layout = "V", Cylinders = 8, Bore = 92, Stroke = 75.2, Strokes = 4,
		Fuel = "Petrol", FuelGrade = 98, Compression = 12, Valves = 4, Delivery = "PortInjection", Aspiration = "NA" } },
	{ Name = "Truck diesel I6", Params = { Type = "Piston", Layout = "I", Cylinders = 6, Bore = 130, Stroke = 150, Strokes = 4,
		Fuel = "Diesel", Compression = 17, Valves = 4, Delivery = "CommonRail", Aspiration = "Turbo", Boost = 2, Intercooler = true,
		Block = "Iron" } },
}

GKV.EnsureOwner( 0, function( Owner, Err )
	if not Owner then PISTON_CHECK_STATUS = "error: " .. tostring( Err ) return end

	local Problems, Ents, Results = {}, {}, {}
	local function Problem( Msg ) Problems[#Problems + 1] = Msg end

	local Tool = weapons.GetStored( "gmod_tool" ).Tool.acemenu
	local Fake = setmetatable( {
		GetOwner = function() return Owner end,
		GetClientInfo = function( _, Key ) return ( { type = "Engines", id = "ace_custom" } )[Key] or "" end,
		GetClientNumber = function( _, Key ) return Key == "eng_startersize" and 1 or 0 end,
	}, { __index = Tool } )

	local Z = GKV.GroundZ( 0, 0 ) + 400

	for I, Case in ipairs( Cases ) do
		local R = { name = Case.Name }
		Results[#Results + 1] = R

		local Ok, Msg = pcall( function()
			local Set, Why = ACE.SetCustomEngineParams( Owner, Case.Params )
			if not Set then return Problem( Case.Name .. ": params refused: " .. tostring( Why ) ) end

			local Pos = Vector( -3500 + I * 400, -3500, Z )
			local Before = {}
			for _, E in ipairs( ents.FindByClass( "acf_engine" ) ) do Before[E] = true end
			local Res = Fake.LeftClick( Fake, { Entity = game.GetWorld(), HitPos = Pos, HitNormal = Vector( 0, 0, 1 ) } )
			local Eng
			for _, E in ipairs( ents.FindByClass( "acf_engine" ) ) do if not Before[E] then Eng = E end end
			if Res ~= true or not IsValid( Eng ) then return Problem( Case.Name .. ": the menu click did not spawn an engine" ) end
			Ents[#Ents + 1] = Eng
			R.engine = Eng

			local Spec = ACE.EngineSpec.Resolve( nil, Eng.ACE_EngineParams )
			R.spec = {
				name = Spec.name, id = Eng.Id, displacementL = Spec.displacement, torque = Spec.torque, realTorque = Spec.real and Spec.real.torque,
				peakpowerKW = Spec.peakpower, peakpowerrpm = Spec.peakpowerrpm, peaktqrpm = Spec.peaktqrpm, idlerpm = Spec.idlerpm,
				peakminrpm = Spec.peakminrpm, peakmaxrpm = Spec.peakmaxrpm, limitrpm = Spec.limitrpm, weight = Spec.weight,
				flywheelmass = Spec.flywheelmass, enginetype = Spec.enginetype, model = Spec.model, sound = Spec.sound,
				capped = Spec.capped, notes = Spec.notes,
			}
			R.entity = { Weight = Eng.Weight, PeakTorque = Eng.PeakTorque, LimitRPM = Eng.LimitRPM, IdleRPM = Eng.IdleRPM,
				Model = Eng:GetModel(), physMass = IsValid( Eng:GetPhysicsObject() ) and Eng:GetPhysicsObject():GetMass() or -1 }
			if Eng:GetModel() ~= Spec.model then Problem( Case.Name .. ": entity model " .. Eng:GetModel() .. " is not the spec's " .. tostring( Spec.model ) ) end

			local P = Eng:GetPhysicsObject()
			if IsValid( P ) then P:EnableMotion( false ) end

			-- A stock gearbox behind the engine, linked the way the stock dump does it.
			local Gear = ACE.MakeGearbox( Owner, Pos, Angle( 0, 0, 0 ), "1Gear-T-S", 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.5 )
			if IsValid( Gear ) then
				Ents[#Ents + 1] = Gear
				local GP = Gear:GetPhysicsObject()
				if IsValid( GP ) then GP:EnableMotion( false ) end
				local OutW = Eng:LocalToWorld( Eng.Out )
				local Dir = Eng.IsTrans and -Eng:GetRight() or Eng:GetForward()
				Gear:SetPos( Gear:GetPos() + ( OutW - Dir * 30 - Gear:LocalToWorld( Gear.In ) ) )
				local Linked, LinkMsg = Eng:Link( Gear )
				R.gearLinked = Linked == true
				if not Linked then Problem( Case.Name .. ": gearbox link failed: " .. tostring( LinkMsg ) ) end
			else
				Problem( Case.Name .. ": gearbox did not spawn" )
			end

			local FuelName = Eng.FuelType == "Multifuel" and "Diesel" or Eng.FuelType
			local Tank = ACE.MakeFuelTank( Owner, Pos + Vector( 0, 250, 0 ), Angle( 0, 0, 0 ), "Tank_4x4x2", "Tank_4x4x2", FuelName, "Box" )
			if IsValid( Tank ) then
				Ents[#Ents + 1] = Tank
				local TP = Tank:GetPhysicsObject()
				if IsValid( TP ) then TP:EnableMotion( false ) end
				local Linked, LinkMsg = Eng:Link( Tank )
				R.fuelLinked = Linked == true
				if not Linked then Problem( Case.Name .. ": tank link failed: " .. tostring( LinkMsg ) ) end
			else
				Problem( Case.Name .. ": fuel tank did not spawn" )
			end

			Eng.RequiresDriver = false
			WireLib.TriggerInput( Eng, "Active", 1 )
			WireLib.TriggerInput( Eng, "Throttle", 100 )
			R.flyStart = Eng.FlyRPM
		end )
		if not Ok then Problem( Case.Name .. ": " .. tostring( Msg ) ) end
	end

	local Ticks = 0
	hook.Add( "Tick", "ace_piston_check", function()
		Ticks = Ticks + 1
		for _, R in ipairs( Results ) do
			if IsValid( R.engine ) then
				if Ticks == 100 then R.fly100 = R.engine.FlyRPM end
				if Ticks == 200 then R.fly200 = R.engine.FlyRPM end
				R.flyMax = math.max( R.flyMax or 0, R.engine.FlyRPM or 0 )
			end
		end
		if Ticks < SIM_TICKS then return end
		hook.Remove( "Tick", "ace_piston_check" )

		for _, R in ipairs( Results ) do
			local Eng = R.engine
			if IsValid( Eng ) then
				R.flyEnd, R.heat, R.active = Eng.FlyRPM, Eng.Heat, Eng.Active
				if not R.flyEnd or R.flyEnd <= ( R.flyStart or 0 ) + 100 then Problem( R.name .. ": FlyRPM did not rise (" .. tostring( R.flyStart ) .. " to " .. tostring( R.flyEnd ) .. ")" ) end
				if R.flyMax > R.spec.limitrpm * 1.05 then Problem( R.name .. ": FlyRPM " .. R.flyMax .. " is above the limit " .. R.spec.limitrpm ) end

				-- Duplicator round trip: Params are stored, the copy re-resolves to the same engine.
				local Ok, Msg = pcall( function()
					local Dupe = { Entities = {}, Constraints = {} }
					duplicator.Copy( Eng, Dupe )
					for _, D in pairs( Dupe.Entities ) do D.Pos = D.Pos + Vector( 0, -250, 0 ) end
					local Created = duplicator.Paste( Owner, Dupe.Entities, Dupe.Constraints )
					for _, E in pairs( Created ) do
						Ents[#Ents + 1] = E
						if E:GetClass() == "acf_engine" then
							R.pasted = { id = E.Id, torque = E.PeakTorque, weight = E.Weight, limit = E.LimitRPM, params = E.ACE_EngineParams ~= nil }
							if E.PeakTorque ~= Eng.PeakTorque or E.Weight ~= Eng.Weight then Problem( R.name .. ": the pasted engine differs" ) end
						end
					end
					if not R.pasted then Problem( R.name .. ": the paste made no engine" ) end
				end )
				if not Ok then Problem( R.name .. " paste: " .. tostring( Msg ) ) end
			end
			R.engine = nil
		end

		for _, E in ipairs( Ents ) do if IsValid( E ) then E:Remove() end end
		Owner.ACE_CustomEngineParams = nil
		file.Write( OUT_FILE, util.TableToJSON( { ok = #Problems == 0, problems = Problems, ticks = SIM_TICKS, results = Results }, true ) )
		PISTON_CHECK_STATUS = "done"
	end )
	PISTON_CHECK_STATUS = "running"
end )

return "started"
