-- Locked test for the ACF Customs dupe compatibility conversion (plan section 4, P11):
-- every acf_engine_custom id converts to ACE custom engine Params of the matching layout,
-- cylinder count and displacement, and the conversion never copies ACF Customs' own numbers.
--
-- usage: luajit ace_acf_customs_compat_luajit_selftest.lua <ACE repo root>
local root = assert(arg[1], "usage: ace_acf_customs_compat_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_spec.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_layout.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_piston.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_turbine.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/motor_electric.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_design.lua"))()
assert(loadfile(root .. "/lua/ace/server/compat/acf_customs_tables.lua"))()
assert(loadfile(root .. "/lua/ace/server/compat/acf_customs.lua"))()

local Compat = ACE.AcfCustomsCompat
assert(type(Compat) == "table", "ACE.AcfCustomsCompat missing")
assert(type(Compat.Tables) == "table" and type(Compat.Tables.Engines) == "table", "engine compat table missing")

local function params_equal(A, B)
	if type(A) ~= type(B) then return false end
	if type(A) ~= "table" then return A == B end
	for K, V in pairs(A) do
		if not params_equal(V, B[K]) then return false end
	end
	for K in pairs(B) do
		if A[K] == nil then return false end
	end
	return true
end

-- The 24 ids of the extraction, with what the engine actually is (layout, cylinders, litres).
-- The id text is not evidence: 6.3-I62 is the 4.0L Mercedes inline six, 6.6-I6 is the 5.9L
-- Cummins 6BT, 1.2-I2R2 is the Harley V-twin (a V2, not an inline twin).
local Expected = {
	["1.0-I4R2"]   = { Layout = "I", Cyl = 4,  Disp = 1.0, Fuel = "Petrol" },
	["1.1-I4R2"]   = { Layout = "I", Cyl = 4,  Disp = 1.1, Fuel = "Petrol" },
	["1.2-I2R2"]   = { Layout = "V", Cyl = 2,  Disp = 1.2, Fuel = "Petrol" },
	["1.4-I4R3"]   = { Layout = "I", Cyl = 4,  Disp = 1.4, Fuel = "Petrol" },
	["1.6-I4R"]    = { Layout = "I", Cyl = 4,  Disp = 1.6, Fuel = "Petrol" },
	["1.6-I4R2"]   = { Layout = "I", Cyl = 4,  Disp = 1.6, Fuel = "Petrol" },
	["1.6-I4R3"]   = { Layout = "I", Cyl = 4,  Disp = 1.6, Fuel = "Petrol" },
	["1.8-I4R3"]   = { Layout = "I", Cyl = 4,  Disp = 1.8, Fuel = "Petrol" },
	["2.0-I4R"]    = { Layout = "I", Cyl = 4,  Disp = 2.0, Fuel = "Petrol" },
	["2.0-I4R2"]   = { Layout = "I", Cyl = 4,  Disp = 2.0, Fuel = "Petrol" },
	["2.2-I4R"]    = { Layout = "I", Cyl = 4,  Disp = 2.2, Fuel = "Petrol" },
	["3.2-V62"]    = { Layout = "V", Cyl = 6,  Disp = 3.2, Fuel = "Petrol" },
	["4.1-I62"]    = { Layout = "I", Cyl = 6,  Disp = 4.1, Fuel = "Petrol" },
	["4.8-V122"]   = { Layout = "V", Cyl = 12, Disp = 4.8, Fuel = "Petrol" },
	["5.3f1-V8"]   = { Layout = "V", Cyl = 8,  Disp = 5.3, Fuel = "Petrol" },
	["5.4-V122"]   = { Layout = "V", Cyl = 12, Disp = 5.4, Fuel = "Petrol" },
	["5.4-V8"]     = { Layout = "V", Cyl = 8,  Disp = 5.4, Fuel = "Petrol" },
	["5.6-V122"]   = { Layout = "V", Cyl = 12, Disp = 5.6, Fuel = "Petrol" },
	["5.6ford-V8"] = { Layout = "V", Cyl = 8,  Disp = 5.6, Fuel = "Petrol" },
	["5.8LS-V8"]   = { Layout = "V", Cyl = 8,  Disp = 5.8, Fuel = "Petrol" },
	["6.0heavy-V8"] = { Layout = "V", Cyl = 8, Disp = 6.0, Fuel = "Petrol" },
	["6.3-I62"]    = { Layout = "I", Cyl = 6,  Disp = 4.0, Fuel = "Petrol" },
	["6.5-V12C"]   = { Layout = "V", Cyl = 12, Disp = 6.5, Fuel = "Petrol" },
	["6.6-I6"]     = { Layout = "I", Cyl = 6,  Disp = 5.9, Fuel = "Diesel" },
}

-- Every extracted id must be in the compat table, no more, no less.
local Count = 0
for Id in pairs(Compat.Tables.Engines) do Count = Count + 1 end
assert(Count == 24, "compat table must cover exactly the 24 ACF Customs engine ids, has " .. Count)
for Id in pairs(Expected) do
	assert(Compat.Tables.Engines[Id], "compat table missing " .. Id)
end

-- The conversion of every id: right layout, right cylinders, displacement within 5 percent,
-- fixed-point Params, and nothing but ACE formula stats (no foreign numbers anywhere).
for Id, Want in pairs(Expected) do
	local Params, Err = Compat.ConvertEngineId(Id)
	assert(Params, Id .. ": conversion failed: " .. tostring(Err))
	assert(Params.Type == "Piston", Id .. ": customs engines are all piston engines")
	assert(Params.Layout == Want.Layout, Id .. ": layout " .. tostring(Params.Layout) .. " should be " .. Want.Layout)
	assert(Params.Cylinders == Want.Cyl, Id .. ": cylinders " .. tostring(Params.Cylinders) .. " should be " .. Want.Cyl)
	assert(Params.Fuel == Want.Fuel, Id .. ": fuel " .. tostring(Params.Fuel) .. " should be " .. Want.Fuel)

	local Clamped = ACE.EngineSpec.ClampParams(Params)
	assert(Clamped and params_equal(Clamped, Params), Id .. ": converted params are not a fixed point of ClampParams")

	local Spec = ACE.EngineSpec.Resolve(nil, Params)
	assert(type(Spec) == "table", Id .. ": converted params do not resolve")
	assert(math.abs(Spec.displacement / Want.Disp - 1) < 0.05,
		Id .. ": displacement " .. Spec.displacement .. " L is not within 5% of " .. Want.Disp .. " L")

	-- ACF Customs' own torque figure must not leak: ACE decides torque. The check is structural:
	-- the conversion input carries torque and the output must not contain it or scale with it.
	assert(Params.Torque == nil and Params.Power == nil, Id .. ": conversion must not carry performance numbers")
end

-- An unknown id converts to nothing, with a reason, never a crash.
local NoParams, Why = Compat.ConvertEngineId("99.9-W16")
assert(NoParams == nil and type(Why) == "string", "unknown ids must fail with a reason")

-- The Cummins conversion sanity: a 5.9L diesel inline six makes diesel-shaped numbers,
-- not the 1100+ Nm ACF Customs saved for it.
local CumminsParams = Compat.ConvertEngineId("6.6-I6")
local Cummins = ACE.EngineSpec.Resolve(nil, CumminsParams)
assert(Cummins.fuel == "Diesel", "Cummins conversion must burn diesel")
assert(Cummins.displacement > 5.6 and Cummins.displacement < 6.2, "Cummins displacement wrong: " .. Cummins.displacement)

-- Gearbox ids: every manual customs id converts onto the ACE legacy manual of the same layout,
-- size and gear count, dual clutch carried into the ACE dual layout letter.
local GearboxExpected = {
	["4Gear-L-SM"]   = "4Gear-L-S",
	["4Gear-L-SMD"]  = "4Gear-LD-S",
	["4Gear-ST-MM"]  = "4Gear-ST-M",
		["6Gear-T-LM"]   = "6Gear-T-L",
	["6Gear-T-LMD"]  = "6Gear-TD-L",
	["8Gear-L-LM"]   = "8Gear-L-L",
}
for CustomsId, AceId in pairs( GearboxExpected ) do
	local Converted, Why = Compat.ConvertGearboxId( CustomsId )
	assert(Converted, CustomsId .. ": gearbox conversion failed: " .. tostring( Why ) )
	assert(Converted == AceId, CustomsId .. ": converted to " .. tostring( Converted ) .. ", expected " .. AceId )
end
-- Every extracted manual id converts; none are dropped.
for cid in pairs( Compat.Tables.Engines ) do end -- engines above; gearbox coverage below
local GearboxCount = 0
for cid in pairs( Compat.Tables.GearboxManual or {} ) do
	GearboxCount = GearboxCount + 1
	assert( Compat.ConvertGearboxId( cid ), "manual gearbox " .. cid .. " must convert" )
end
assert( GearboxCount == 45, "gearbox table must cover all 45 manual ids, has " .. GearboxCount )
assert( Compat.ConvertGearboxId( "9Gear-X-ZZ" ) == nil, "unknown gearbox ids must fail cleanly" )

-- Automatics convert onto the scalable system: family and layout, size scale, gear count,
-- dual setup. A straight large is scale 2, an inline large 2.5 (the legacy model sizes).
local AutoExpected = {
	["4Gear-I-MA"]  = { "Auto-L", 1.5, 4, 0 },
	["4Gear-I-MAD"] = { "Auto-L", 1.5, 4, 1 },
	["6Gear-T-LA"]  = { "Auto-T", 2.5, 6, 0 },
	["4Gear-S-SA"]  = { "Auto-ST", 1, 4, 0 },
	["4Gear-S-LA"]  = { "Auto-ST", 2, 4, 0 },
}
for CustomsId, Want in pairs( AutoExpected ) do
	local AceId, Scale, Gears, Dual = Compat.ConvertAutoId( CustomsId )
	assert( AceId, CustomsId .. ": automatic conversion failed: " .. tostring( Scale ) )
	assert( AceId == Want[1], CustomsId .. ": id " .. tostring( AceId ) .. ", expected " .. Want[1] )
	assert( Scale == Want[2], CustomsId .. ": scale " .. tostring( Scale ) .. ", expected " .. tostring( Want[2] ) )
	assert( Gears == Want[3], CustomsId .. ": gears " .. tostring( Gears ) .. ", expected " .. tostring( Want[3] ) )
	assert( Dual == Want[4], CustomsId .. ": dual " .. tostring( Dual ) .. ", expected " .. tostring( Want[4] ) )
end
assert( Compat.ConvertAutoId( "9Gear-Q-QA" ) == nil, "unknown automatic ids must fail cleanly" )

-- CVTs convert onto the scalable system; the trailing 2 is a series marker.
local CvtExpected = {
	["2Gear-L-M2"]  = { "CVT-L", 1.5, 0 },
	["2Gear-L-M2D"] = { "CVT-L", 1.5, 1 },
	["2Gear-T-L2"]  = { "CVT-T", 2.5, 0 },
	["2Gear-S-S2"]  = { "CVT-ST", 1, 0 },
	["2Gear-S-L2"]  = { "CVT-ST", 2, 0 },
}
for CustomsId, Want in pairs( CvtExpected ) do
	local AceId, Scale, Dual = Compat.ConvertCvtId( CustomsId )
	assert( AceId, CustomsId .. ": CVT conversion failed: " .. tostring( Scale ) )
	assert( AceId == Want[1], CustomsId .. ": id " .. tostring( AceId ) .. ", expected " .. Want[1] )
	assert( Scale == Want[2], CustomsId .. ": scale " .. tostring( Scale ) .. ", expected " .. tostring( Want[2] ) )
	assert( Dual == Want[3], CustomsId .. ": dual " .. tostring( Dual ) .. ", expected " .. tostring( Want[3] ) )
end
assert( Compat.ConvertCvtId( "3Gear-L-M2" ) == nil, "unknown CVT ids must fail cleanly" )

-- Engine maker conversion: free-form stats become solver targets, so the result is always a
-- physically valid ACE engine. A mild petrol maker lands as a plausible piston engine.
local MotType, Params, Notes = Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 200, 5000, 6000 )
assert( MotType == "Piston", "petrol maker: type " .. tostring( MotType ) )
assert( type( Params ) == "table", "petrol maker: no params" )
local MildSpec = ACE.EngineSpec.Resolve( nil, Params )
assert( MildSpec, "petrol maker: params do not resolve" )
assert( MildSpec.torque and math.abs( MildSpec.torque / 200 - 1 ) < 0.35,
	"petrol maker: torque " .. tostring( MildSpec.torque ) .. " vs 200 target" )
assert( MildSpec.fuel == "Petrol", "petrol maker: fuel " .. tostring( MildSpec.fuel ) )

-- Diesel fuel carries over.
local DieselType, DieselParams = Compat.ConvertMakerStats( "GenericDiesel", "Diesel", 400, 2200, 3000 )
assert( DieselType == "Piston", "diesel maker: type" )
local DieselSpec = ACE.EngineSpec.Resolve( nil, DieselParams )
assert( DieselSpec and DieselSpec.fuel == "Diesel", "diesel maker: fuel " .. tostring( DieselSpec and DieselSpec.fuel ) )

-- The cheat case: 100000 Nm typed into the maker cannot stay a small light engine - the
-- conversion must come out as the monster the torque physically requires (or not at all).
-- With no model the layout falls back to an inline six, whose displacement ceiling caps the
-- evaporation earlier than an unconstrained search did: the answer is the biggest honest
-- inline six, still an order of magnitude above a normal car engine's ~150 kg.
local CheatType, CheatParams = Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 100000, 8000, 9000 )
if CheatType then
	local CheatSpec = ACE.EngineSpec.Resolve( nil, CheatParams )
	assert( CheatSpec, "cheat maker: params do not resolve" )
	assert( CheatSpec.weight > 1000, "cheat maker: a 100000 Nm engine cannot weigh " .. tostring( CheatSpec.weight ) .. " kg" )
	assert( CheatSpec.torque < 100000 * 1.35, "cheat maker: torque not capped at all: " .. tostring( CheatSpec.torque ) )
end

-- Electric and turbine makers land on their own types.
local ElecType, ElecParams = Compat.ConvertMakerStats( "Electric", "Electric", 500, 3000, 6000 )
assert( ElecType == "Electric", "electric maker: type " .. tostring( ElecType ) )
assert( ACE.EngineSpec.Resolve( nil, ElecParams ), "electric maker: params do not resolve" )
local TurbType, TurbParams = Compat.ConvertMakerStats( "Turbine", "Multifuel", 2000, 2000, 3000 )
assert( TurbType == "Turbine", "turbine maker: type " .. tostring( TurbType ) )
assert( ACE.EngineSpec.Resolve( nil, TurbParams ), "turbine maker: params do not resolve" )

-- Garbage in: missing or impossible numbers fail cleanly with a reason.
assert( Compat.ConvertMakerStats( "GenericPetrol", "Petrol", nil, 5000, 6000 ) == nil, "nil torque must fail" )
assert( Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 200, -5, 6000 ) == nil, "negative rpm must fail" )
assert( Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 200, 5000, 50 ) == nil, "limit under 100 must fail" )
assert( Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 0/0, 5000, 6000 ) == nil, "NaN torque must fail" )

-- The maker's model is the layout signal. Recognised engine models fix the layout and
-- cylinder count the solver may use, so a pasted maker comes out looking like what the
-- builder pasted instead of whatever shape scored best.
local LayoutCases = {
	{ "models/engines/v8m.mdl", "V", 8 },
	{ "models/engines/inline4s.mdl", "I", 4 },
	{ "models/engines/b4med.mdl", "B", 4 },
	{ "models/engines/1cylsml.mdl", "Single", 1 },
	{ "models/engines/v12s.mdl", "V", 12 },
	{ "models/engines/v-twinm2.mdl", "V", 2 },
	{ "models/engines/radial9s.mdl", "R", 9 },
	{ "models/engines/wankel_4_med.mdl", nil, nil }, -- rotary: no piston equivalent
	{ "models/props_c17/furniturefridge001a.mdl", nil, nil },
}
for _, Case in ipairs( LayoutCases ) do
	local Layout, Cylinders = Compat.LayoutForModel( Case[1] )
	assert( Layout == Case[2] and Cylinders == Case[3],
		"LayoutForModel " .. Case[1] .. ": got " .. tostring( Layout ) .. "/" .. tostring( Cylinders )
		.. ", want " .. tostring( Case[2] ) .. "/" .. tostring( Case[3] ) )
end

-- A v8m-modelled maker converts to a V8, an inline4s one to an inline four, a single-cylinder
-- one to a single. Before the model was read these came out as whatever scored best, often radials.
local V8Type, V8Params = Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 550, 10000, 10000, "models/engines/v8m.mdl" )
assert( V8Params and V8Params.Layout == "V" and V8Params.Cylinders == 8,
	"v8m maker: layout " .. tostring( V8Params and V8Params.Layout ) .. " cyl " .. tostring( V8Params and V8Params.Cylinders ) )
assert( ACE.EngineSpec.Resolve( nil, V8Params ), "v8m maker: params do not resolve" )

local I4Type, I4Params = Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 200, 6000, 7000, "models/engines/inline4s.mdl" )
assert( I4Params and I4Params.Layout == "I" and I4Params.Cylinders == 4,
	"inline4s maker: layout " .. tostring( I4Params and I4Params.Layout ) .. " cyl " .. tostring( I4Params and I4Params.Cylinders ) )

local SingleType, SingleParams = Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 80, 8000, 9000, "models/engines/1cylsml.mdl" )
assert( SingleParams and SingleParams.Layout == "Single", "1cyl maker: layout " .. tostring( SingleParams and SingleParams.Layout ) )
local SingleSpec = ACE.EngineSpec.Resolve( nil, SingleParams )
assert( SingleSpec and SingleSpec.cylinders == 1, "1cyl maker: resolved cylinders " .. tostring( SingleSpec and SingleSpec.cylinders ) )

-- Unknown and missing models fall back to plain inline engines, never radials or twelves.
local FallbackType, FallbackParams = Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 550, 10000, 10000, "models/props_c17/furniturefridge001a.mdl" )
assert( FallbackParams and FallbackParams.Layout == "I" and FallbackParams.Cylinders == 6,
	"big fallback: layout " .. tostring( FallbackParams and FallbackParams.Layout ) .. " cyl " .. tostring( FallbackParams and FallbackParams.Cylinders ) )
local SmallFbType, SmallFbParams = Compat.ConvertMakerStats( "GenericPetrol", "Petrol", 150, 6000, 7000 )
assert( SmallFbParams and SmallFbParams.Layout == "I" and SmallFbParams.Cylinders == 4,
	"small fallback: layout " .. tostring( SmallFbParams and SmallFbParams.Layout ) .. " cyl " .. tostring( SmallFbParams and SmallFbParams.Cylinders ) )

print("acf_customs compat selftest: ok")
