-- engine_scale_check.lua
-- Measures the scaled model of custom engines (P6b): a small (0.6 L) and a large (20 L) piston
-- engine of the same layout, a stock engine for reference, a duplicator copy/paste of each, and an
-- in-place update (small -> large -> stock). Run with:
--   python tests/harness/run_engine_scale_check.py <output.json>
-- Output: garrysmod/data/ace_engine_scale_check.json (problems list is empty when all is well).

local OUT_FILE = "ace_engine_scale_check.json"
SCALE_CHECK_STATUS = "starting"
file.Delete( OUT_FILE )

local Problems = {}
local function Problem( Msg ) Problems[#Problems + 1] = Msg end
local function Fail( Msg ) SCALE_CHECK_STATUS = "error: " .. tostring( Msg ) end

local function R( N, D ) return math.Round( N, D or 3 ) end
local function V3( V ) return { R( V.x ), R( V.y ), R( V.z ) } end

-- Axis-aligned bounds of the physics mesh in local space (what the client has to match).
local function MeshBounds( Phys )
	local Mins, Maxs
	for _, Convex in ipairs( Phys:GetMeshConvexes() or {} ) do
		for _, Vert in ipairs( Convex ) do
			local P = Vert.pos or Vert
			Mins = Mins and Vector( math.min( Mins.x, P.x ), math.min( Mins.y, P.y ), math.min( Mins.z, P.z ) ) or Vector( P.x, P.y, P.z )
			Maxs = Maxs and Vector( math.max( Maxs.x, P.x ), math.max( Maxs.y, P.y ), math.max( Maxs.z, P.z ) ) or Vector( P.x, P.y, P.z )
		end
	end
	return Mins, Maxs
end

local function Measure( E )
	local Phys = E:GetPhysicsObject()
	local Size = E:OBBMaxs() - E:OBBMins()
	local MMin, MMax = MeshBounds( Phys )
	local Row = {
		id = E.Id, model = E:GetModel(),
		obbSize = V3( Size ), meshSize = V3( MMax - MMin ),
		physVolume = R( Phys:GetVolume() ), physMass = R( Phys:GetMass() ), weight = E.Weight,
		isScalable = E.IsScalable == true,
		scale = E.ScaleData and V3( E.ScaleData.Scale ) or nil,
		engineScale = E.EngineScale and V3( E.EngineScale ) or nil,
		out = E.Out and V3( E.Out ) or nil,
		coreFrontM2 = E.BuiltinCoreFrontM2 and R( E.BuiltinCoreFrontM2, 4 ) or nil,
		coreDepthM = E.BuiltinCoreDepthM and R( E.BuiltinCoreDepthM, 4 ) or nil,
		coreFanW = E.BuiltinCoreFanW and R( E.BuiltinCoreFanW, 2 ) or nil,
		inertia = E.Inertia and R( E.Inertia ) or nil, modelInertia = E.ModelInertia and V3( E.ModelInertia ) or nil,
	}
	local Spec = E.Spec
	if Spec then
		local H = Spec.hull
		Row.specHullSize = V3( Vector( H.Maxs.x - H.Mins.x, H.Maxs.y - H.Mins.y, H.Maxs.z - H.Mins.z ) )
		Row.specHullVolume = R( ( H.Maxs.x - H.Mins.x ) * ( H.Maxs.y - H.Mins.y ) * ( H.Maxs.z - H.Mins.z ) )
		Row.specMass, Row.specMotorVolume, Row.specDispL = Spec.weight, R( Spec.motorvolume or 0 ), R( Spec.displacement or 0 )
		Row.specScale = Spec.parts and V3( Spec.parts[1].Scale ) or nil
		Row.sizeScale = Spec.parts and R( Spec.parts[1].SizeScale, 4 ) or nil
		Row.notes = Spec.notes
	end
	return Row
end

GKV.EnsureOwner( 0, function( Owner, Err )
	if not Owner then return Fail( Err ) end

	local Ents = {}
	local function Keep( E )
		Ents[#Ents + 1] = E
		local P = E:GetPhysicsObject()
		if IsValid( P ) then P:EnableMotion( false ) end
		return E
	end
	local function Cleanup() for _, E in ipairs( Ents ) do if IsValid( E ) then E:Remove() end end end
	local Z = GKV.GroundZ( 0, 0 ) + 400
	local function PosAt( I ) return Vector( -3850 + I * 500, -2000, Z ) end

	local Result = { problems = Problems }
	local function Params( Bore, Stroke, Cyl )
		return { Type = "Piston", Layout = "I", Cylinders = Cyl or 4, Bore = Bore, Stroke = Stroke }
	end
	local SmallP, LargeP = Params( 55, 63 ), Params( 200, 160 )

	local function Try( Name, f )
		local ok, err = pcall( f )
		if not ok then Problem( Name .. ": " .. tostring( err ) ) end
	end

	Try( "main", function()
		local Small = Keep( ACE.MakeEngine( Owner, PosAt( 0 ), Angle( 0, 0, 0 ), "ace_custom", 1, SmallP ) )
		local Large = Keep( ACE.MakeEngine( Owner, PosAt( 1 ), Angle( 0, 0, 0 ), "ace_custom", 1, LargeP ) )
		local Stock = Keep( ACE.MakeEngine( Owner, PosAt( 2 ), Angle( 0, 0, 0 ), "5.7-V8" ) )
		Result.small, Result.large, Result.stock = Measure( Small ), Measure( Large ), Measure( Stock )

		-- Stock: no scaling machinery at all.
		if Stock.IsScalable or Stock.ScaleData or Stock.EngineScale then Problem( "stock engine carries scaling state" ) end

		-- Collision: the mesh is the unscaled model mesh times the scale, on every axis. The reference
		-- is a plain prop of the same model; the OBB of a scaled engine is its mesh bounds.
		for Name, Row in pairs( { small = Result.small, large = Result.large } ) do
			local Prop = ents.Create( "prop_physics" )
			Prop:SetModel( Row.model )
			Prop:Spawn()
			local RMin, RMax = MeshBounds( Prop:GetPhysicsObject() )
			Prop:Remove()
			Row.referenceMeshSize = V3( RMax - RMin )
			for I, Axis in ipairs( { "x", "y", "z" } ) do
				local Want = ( RMax - RMin )[Axis] * Row.scale[I]
				if math.abs( Row.meshSize[I] - Want ) > 0.01 * math.max( 1, Want ) then
					Problem( Name .. ": mesh size " .. Row.meshSize[I] .. " vs reference x scale " .. R( Want ) .. " on axis " .. I )
				end
				if math.abs( Row.obbSize[I] - Row.meshSize[I] ) > 0.01 * math.max( 1, Want ) then
					Problem( Name .. ": OBB " .. Row.obbSize[I] .. " is not the mesh " .. Row.meshSize[I] .. " on axis " .. I )
				end
			end
			if math.abs( Row.physMass - Row.specMass ) > 0.01 then Problem( Name .. ": mass " .. Row.physMass .. " vs spec " .. Row.specMass ) end
			Row.volumeVsHullBox = R( Row.physVolume / Row.specHullVolume )
		end
		Result.volumeRatio = { measured = R( Result.large.physVolume / Result.small.physVolume ),
			displacementRatio = R( Result.large.specDispL / Result.small.specDispL ) }
		-- Bigger engine, proportionally bigger core.
		if Result.small.coreFrontM2 and Result.large.coreFrontM2 then
			Result.coreRatio = { front = R( Result.large.coreFrontM2 / Result.small.coreFrontM2 ),
				fan = R( Result.large.coreFanW / Result.small.coreFanW ) }
		end

		-- Copy / paste of each custom engine: same scale, same size.
		Result.pasted = {}
		for Name, E in pairs( { small = Small, large = Large } ) do
			local Dupe = { Entities = {}, Constraints = {} }
			duplicator.Copy( E, Dupe )
			for _, D in pairs( Dupe.Entities ) do D.Pos = D.Pos + Vector( 0, 400, 0 ) end
			local Created = duplicator.Paste( Owner, Dupe.Entities, Dupe.Constraints )
			for _, P in pairs( Created ) do
				Keep( P )
				local M = Measure( P )
				Result.pasted[Name] = M
				for _, Key in ipairs( { "obbSize", "meshSize", "scale", "engineScale", "out" } ) do
					if util.TableToJSON( M[Key] or {} ) ~= util.TableToJSON( Result[Name][Key] or {} ) then
						Problem( "pasted " .. Name .. " differs in " .. Key )
					end
				end
				for _, Key in ipairs( { "physVolume", "physMass", "coreFrontM2", "coreFanW" } ) do
					if M[Key] ~= Result[Name][Key] then Problem( "pasted " .. Name .. " differs in " .. Key ) end
				end
			end
		end

		-- In place: small -> large rescales, large -> stock goes back to scale 1.
		Result.update = {}
		local Pos, Ang = Small:GetPos(), Small:GetAngles()
		local Ok, Msg = Small:Update( { Owner, Pos, Ang, "ace_custom", LargeP } )
		Result.update.toLarge = Measure( Small )
		Result.update.toLargeMsg = { Ok, Msg }
		for _, Key in ipairs( { "obbSize", "meshSize", "scale", "out" } ) do
			if util.TableToJSON( Result.update.toLarge[Key] or {} ) ~= util.TableToJSON( Result.large[Key] or {} ) then
				Problem( "update small->large differs from a fresh large in " .. Key )
			end
		end
		if Result.update.toLarge.physMass ~= Result.large.physMass then Problem( "update small->large mass" ) end

		Ok, Msg = Small:Update( { Owner, Pos, Ang, "5.7-V8", nil } )
		Result.update.toStock = Measure( Small )
		Result.update.toStockMsg = { Ok, Msg }
		for _, Key in ipairs( { "meshSize" } ) do
			if util.TableToJSON( Result.update.toStock[Key] or {} ) ~= util.TableToJSON( Result.stock[Key] or {} ) then
				Problem( "update ->stock differs from a fresh stock in " .. Key )
			end
		end
		if Result.update.toStock.scale == nil or Result.update.toStock.scale[1] ~= 1 then Problem( "update ->stock did not reset the scale to 1" ) end

		-- A tiny engine is below the size limit; the Spec says so.
		local Tiny = Keep( ACE.MakeEngine( Owner, PosAt( 6 ), Angle( 0, 0, 0 ), "ace_custom", 1, Params( 30, 35, 1 ) ) )
		Result.tiny = Measure( Tiny )
		if not Result.tiny.notes then Problem( "no clamp note on a tiny engine" ) end
	end )

	Cleanup()
	Result.problems = Problems
	Result.ok = #Problems == 0
	file.Write( OUT_FILE, util.TableToJSON( Result, true ) )
	SCALE_CHECK_STATUS = "done"
end )
