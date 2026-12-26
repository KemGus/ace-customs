-- ACE Customs: the E2 functions the mobility rework adds, plus its versions of acfName,
-- acfType and acfIsElectric, which know custom engines (they carry their Spec, not a table
-- entry). Loads after ACE's acf.lua; re-registered signatures shadow the originals.
-- Hand-maintained like the other patches: when the branch's core/custom/acf.lua diff changes,
-- review this file against it (the build fingerprints the diff).
E2Lib.RegisterExtension("acecustoms", true)

local validPhysics = E2Lib.validPhysics
local match = string.match
local abs, round, clamp, floor, min, max = math.abs, math.Round, math.Clamp, math.floor, math.min, math.max
local pi = math.pi
local ACE = ACE

local function isACF(ent)
	if not validPhysics(ent) then return false end

	local matchACF = match(ent:GetClass(), "^acf_") and true or false
	local matchACE = match(ent:GetClass(), "^ace_") and true or false

	return matchACF or matchACE
end

local function isEngine(ent)
	if not validPhysics(ent) then return false end
	return ent:GetClass() == "acf_engine"
end

local function isGearbox(ent)
	if not validPhysics(ent) then return false end
	return ent:GetClass() == "acf_gearbox"
end

local function isGun(ent)
	if not validPhysics(ent) then return false end
	return ent:GetClass() == "acf_gun"
end

local function isRack(ent)
	if not validPhysics(ent) then return false end
	return ent:GetClass() == "acf_rack"
end

local function isAmmo(ent)
	if not validPhysics(ent) then return false end
	return ent:GetClass() == "acf_ammo"
end

local function isFuel(ent)
	if not validPhysics(ent) then return false end
	return ent:GetClass() == "acf_fueltank"
end


local radarTypes = {
	acf_missileradar = true,
	ace_irst = true,
	ace_searchradar = true,
	ace_sonar = true,
	ace_trackingradar = true,
}

local activeInputTypes = {
	acf_missileradar = true,
	ace_irst = true,
	ace_rwr_dir = true,
	ace_rwr_sphere = true,
	ace_searchradar = true,
	ace_sonar = true,
	ace_trackingradar = true,
}

local function isRadar(ent)
	if not validPhysics(ent) then return false end
	return radarTypes[ent:GetClass()]
end

local function restrictInfo(ply, ent)
	if not ACE.RestrictInfo then return false end

	return not ent:CPPICanTool(ply, "acfmenu")
end

__e2setcost(1)

do
	-- Returns the full name of an ACF entity
	[nodiscard]
	e2function string entity:acfName()
		if not isACF(this) then return self:throw("Entity is not a valid ACF component", "") end

		if isAmmo(this) then return this.RoundId .. " " .. this.RoundType end
		if isFuel(this) then return this.FuelType .. " " .. this.SizeId end

		local acftype = ""

		if isGun(this) then 
			acftype = "Guns"
		elseif isEngine(this)  then 
			acftype = "Engines"
		elseif isGearbox(this)  then 
			acftype = "Gearboxes" 
		elseif isRack(this) then
			acftype = "Racks"
		elseif isRadar(this) then
			acftype = "Radars"
		end

		if acftype == "" then return "" end

		-- Custom engines have no table entry of their own; they carry their Spec.
		local Def = isEngine(this) and ACE.EngineSpec.Of(this) or ACE.Weapons[acftype][this.Id]
		return Def and Def["name"] or ""
	end

	-- Returns the type of ACF entity
	[nodiscard]
	e2function string entity:acfType()
		if not isACF(this) then return self:throw("Entity is not a valid ACF component", "") end

		if isEngine(this) then
			local Def = ACE.EngineSpec.Of(this)
			return Def and Def["category"] or ""
		elseif isGearbox(this) then
			return ACE.Weapons["Gearboxes"][this.Id]["category"] or ""
		elseif isGun(this) then
			return ACE.Classes["GunClass"][this.Class]["name"] or ""
		elseif isRack(this) then
			return ACE.Classes["Rack"][this.Class]["name"] or ""
		elseif isRadar(this) then
			return ACE.Classes["Radar"][this.Class]["name"] or ""
		end

		if isAmmo(this) then return this.RoundType or "" end
		if isFuel(this) then return this.FuelType or "" end

		return ""
	end

	-- Returns 1 if the ACF engine is electric
	[nodiscard]
	e2function number entity:acfIsElectric()
		if not isEngine(this) then return self:throw("Entity is not a valid ACF engine", 0) end
		if restrictInfo(self.player, this) then return 0 end

		local Def = ACE.EngineSpec.Of(this)
		return Def and Def["category"] == "Electric" and 1 or 0
	end

	-- Returns the speed of an ACF gearbox's input shaft, in RPM
	[nodiscard]
	e2function number entity:acfInputRPM()
		if not isGearbox(this) then return self:throw("Entity is not a valid ACF gearbox", 0) end
		if restrictInfo(self.player, this) then return 0 end

		return round(((this.Mob and this.Mob.InputW) or 0) * 30 / pi)
	end

	-- Returns how fast an ACF gearbox's clutch is slipping, in RPM
	[nodiscard]
	e2function number entity:acfClutchSlip()
		if not isGearbox(this) then return self:throw("Entity is not a valid ACF gearbox", 0) end
		if restrictInfo(self.player, this) then return 0 end

		return round(abs((this.Mob and this.Mob.ClutchSlip) or 0) * 30 / pi)
	end

	-- Returns the temperature of an ACF gearbox's clutch, in °C
	[nodiscard]
	e2function number entity:acfClutchTemp()
		if not isGearbox(this) then return self:throw("Entity is not a valid ACF gearbox", 0) end
		if restrictInfo(self.player, this) then return 0 end

		return round(this.ClutchTemp or ACE.AmbientTemp)
	end

	-- Returns 1 if an ACF engine has stalled
	[nodiscard]
	e2function number entity:acfStalled()
		if not isEngine(this) then return self:throw("Entity is not a valid ACF engine", 0) end
		if restrictInfo(self.player, this) then return 0 end

		return this.Stalled and 1 or 0
	end

	-- Returns how fast a wheel driven by an ACF gearbox turns against its hub, in RPM
	[nodiscard]
	e2function number entity:acfWheelRPM()
		if not IsValid(this) or this.ACEWheelW == nil then return self:throw("Entity is not a wheel driven by an ACF gearbox", 0) end
		if restrictInfo(self.player, this) then return 0 end
		if (this.ACEWheelAt or 0) < CurTime() - 0.5 then return 0 end -- no longer driven

		return round(this.ACEWheelW * 30 / pi)
	end

	-- Returns the speed ratio (turbine / pump, 0-1) of an ACF automatic gearbox's torque converter
	[nodiscard]
	e2function number entity:acfConverterRatio()
		if not isGearbox(this) then return self:throw("Entity is not a valid ACF gearbox", 0) end
		if restrictInfo(self.player, this) then return 0 end

		return this.ConverterRatio or 0
	end

	-- Returns the coolant temperature of an ACF engine, in °C
	[nodiscard]
	e2function number entity:acfCoolantTemp()
		if not isEngine(this) then return self:throw("Entity is not a valid ACF engine", 0) end
		if restrictInfo(self.player, this) then return 0 end

		return round(this.Heat or ACE.AmbientTemp, 1)
	end

	-- Returns the metal (block) temperature of an ACF engine, in °C
	[nodiscard]
	e2function number entity:acfBlockTemp()
		if not isEngine(this) then return self:throw("Entity is not a valid ACF engine", 0) end
		if restrictInfo(self.player, this) then return 0 end

		return round(this.BlockHeat or this.Heat or ACE.AmbientTemp, 1)
	end

	-- Returns 1 if an ACF engine's coolant is boiling
	[nodiscard]
	e2function number entity:acfBoiling()
		if not isEngine(this) then return self:throw("Entity is not a valid ACF engine", 0) end
		if restrictInfo(self.player, this) then return 0 end

		return this.CoolantBoiling and 1 or 0
	end

	-- Returns the sump oil temperature of an ACF engine, in °C (0 for electric motors)
	[nodiscard]
	e2function number entity:acfOilTemp()
		if not isEngine(this) then return self:throw("Entity is not a valid ACF engine", 0) end
		if restrictInfo(self.player, this) then return 0 end

		return round(this.OilHeat or 0, 1)
	end

	-- Returns a table with the full drivetrain and cooling state of an ACF engine, for debugging
	[nodiscard]
	e2function table entity:acfEngineDebug()
		local ret = E2Lib.newE2Table()

		if not isEngine(this) then return self:throw("Entity is not a valid ACF engine", ret) end
		if restrictInfo(self.player, this) then return ret end
		if not ACE.EngineDebugInfo then return ret end

		-- Booleans become 1 / 0, as everywhere else in E2.
		for key, value in pairs(ACE.EngineDebugInfo(this)) do
			if isbool(value) then value = value and 1 or 0 end
			ret.s[key] = value
			ret.stypes[key] = "n"
			ret.size = ret.size + 1
		end

		return ret
	end
end
