-- ACF Customs compat tables: what each foreign id actually is, for conversion on dupe paste.
-- Plan section 4: layout, cylinders and displacement only - never ACF Customs' own numbers.
-- Generated from docs/engines/research/acf_customs_ids.json (the extraction), then hand-corrected
-- where the id text lies about the engine: 6.3-I62 is the 4.0L Mercedes inline six, 6.6-I6 the
-- 5.9L Cummins 6BT, and 1.2-I2R2 is the Harley V-twin, a V2 despite its name.
--
-- Loads in plain LuaJIT for tests: no GMod calls at file scope.

ACE = ACE or {}
ACE.AcfCustomsCompat = ACE.AcfCustomsCompat or {}

local Tables = {}
ACE.AcfCustomsCompat.Tables = Tables

-- id = Layout, cylinders, displacement litres, fuel.
Tables.Engines = {
	["1.0-I4R2"]    = { Layout = "I", Cylinders = 4,  Displacement = 1.0, Fuel = "Petrol" },
	["1.1-I4R2"]    = { Layout = "I", Cylinders = 4,  Displacement = 1.1, Fuel = "Petrol" },
	["1.2-I2R2"]    = { Layout = "V", Cylinders = 2,  Displacement = 1.2, Fuel = "Petrol" },
	["1.4-I4R3"]    = { Layout = "I", Cylinders = 4,  Displacement = 1.4, Fuel = "Petrol" },
	["1.6-I4R"]     = { Layout = "I", Cylinders = 4,  Displacement = 1.6, Fuel = "Petrol" },
	["1.6-I4R2"]    = { Layout = "I", Cylinders = 4,  Displacement = 1.6, Fuel = "Petrol" },
	["1.6-I4R3"]    = { Layout = "I", Cylinders = 4,  Displacement = 1.6, Fuel = "Petrol" },
	["1.8-I4R3"]    = { Layout = "I", Cylinders = 4,  Displacement = 1.8, Fuel = "Petrol" },
	["2.0-I4R"]     = { Layout = "I", Cylinders = 4,  Displacement = 2.0, Fuel = "Petrol" },
	["2.0-I4R2"]    = { Layout = "I", Cylinders = 4,  Displacement = 2.0, Fuel = "Petrol" },
	["2.2-I4R"]     = { Layout = "I", Cylinders = 4,  Displacement = 2.2, Fuel = "Petrol" },
	["3.2-V62"]     = { Layout = "V", Cylinders = 6,  Displacement = 3.2, Fuel = "Petrol" },
	["4.1-I62"]     = { Layout = "I", Cylinders = 6,  Displacement = 4.1, Fuel = "Petrol" },
	["4.8-V122"]    = { Layout = "V", Cylinders = 12, Displacement = 4.8, Fuel = "Petrol" },
	["5.3f1-V8"]    = { Layout = "V", Cylinders = 8,  Displacement = 5.3, Fuel = "Petrol" },
	["5.4-V122"]    = { Layout = "V", Cylinders = 12, Displacement = 5.4, Fuel = "Petrol" },
	["5.4-V8"]      = { Layout = "V", Cylinders = 8,  Displacement = 5.4, Fuel = "Petrol" },
	["5.6-V122"]    = { Layout = "V", Cylinders = 12, Displacement = 5.6, Fuel = "Petrol" },
	["5.6ford-V8"]  = { Layout = "V", Cylinders = 8,  Displacement = 5.6, Fuel = "Petrol" },
	["5.8LS-V8"]    = { Layout = "V", Cylinders = 8,  Displacement = 5.8, Fuel = "Petrol" },
	["6.0heavy-V8"] = { Layout = "V", Cylinders = 8,  Displacement = 6.0, Fuel = "Petrol" },
	["6.3-I62"]     = { Layout = "I", Cylinders = 6,  Displacement = 4.0, Fuel = "Petrol" },
	["6.5-V12C"]    = { Layout = "V", Cylinders = 12, Displacement = 6.5, Fuel = "Petrol" },
	["6.6-I6"]      = { Layout = "I", Cylinders = 6,  Displacement = 5.9, Fuel = "Diesel" },
}

-- The 45 manual gearbox ids of the extraction. They convert algorithmically
-- (acf_customs.lua); the list guards the coverage: every one must convert.
Tables.GearboxManual = {}
for _, Id in ipairs( {
	"4Gear-L-LM", "4Gear-L-LMD", "4Gear-L-MM", "4Gear-L-MMD", "4Gear-L-SM", "4Gear-L-SMD",
	"4Gear-ST-LM", "4Gear-ST-MM", "4Gear-ST-SM", "4Gear-T-LM", "4Gear-T-LMD", "4Gear-T-MM",
	"4Gear-T-MMD", "4Gear-T-SM", "4Gear-T-SMD", "6Gear-L-LM", "6Gear-L-LMD", "6Gear-L-MM",
	"6Gear-L-MMD", "6Gear-L-SM", "6Gear-L-SMD", "6Gear-ST-LM", "6Gear-ST-MM", "6Gear-ST-SM",
	"6Gear-T-LM", "6Gear-T-LMD", "6Gear-T-MM", "6Gear-T-MMD", "6Gear-T-SM", "6Gear-T-SMD",
	"8Gear-L-LM", "8Gear-L-LMD", "8Gear-L-MM", "8Gear-L-MMD", "8Gear-L-SM", "8Gear-L-SMD",
	"8Gear-ST-LM", "8Gear-ST-MM", "8Gear-ST-SM", "8Gear-T-LM", "8Gear-T-LMD", "8Gear-T-MM",
	"8Gear-T-MMD", "8Gear-T-SM", "8Gear-T-SMD",
} ) do Tables.GearboxManual[Id] = true end

-- The foreign duplicator classes and what paste does with them. Engines convert; the rest is
-- skipped with a chat notice until its ACE counterpart exists (plan section 4).
Tables.Classes = {
	acf_engine_custom   = { Kind = "engine" },
	acf_engine_maker    = { Kind = "maker" },
	acf_gearbox_manual  = { Kind = "gearbox", Family = "manual" },
	acf_gearbox_auto    = { Kind = "gearbox", Family = "automatic" },
	acf_gearbox_cvt     = { Kind = "gearbox", Family = "cvt" },
	acf_gearbox_air     = { Kind = "skip", Why = "airplane gearboxes have no ACE counterpart yet" },
	acf_rads            = { Kind = "skip", Why = "ACF Customs radiators have no ACE counterpart yet" },
	acf_turbo           = { Kind = "skip", Why = "turbos are a future ACE boost part" },
	acf_supercharger    = { Kind = "skip", Why = "superchargers are a future ACE boost part" },
	acf_nos             = { Kind = "skip", Why = "nitrous has no ACE counterpart" },
	acf_chips           = { Kind = "skip", Why = "chips have no ACE counterpart" },
	acf_engine_flywheel = { Kind = "skip", Why = "flywheels have no ACE counterpart" },
}
