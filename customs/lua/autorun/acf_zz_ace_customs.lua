--[[
	ACE Customs: the mobility rework (drivetrain, engines, cooling, heaters, sounds) as an
	addition to ACE Canary. Built by tools/customs/build_customs.py from the ace-customs
	branch; nothing here edits ACE's own files.

	Runs after ACE's autorun (acf_globals.lua sorts before this file) and then:
	  - applies the small hand patches in ace_customs/patches/ (globals, loader, server base),
	  - re-runs Customs' versions of the shared ACE files it changes (ace_customs/override/),
	  - refills the registered acf_engine, acf_gearbox, acf_fueltank, torch, acemenu and
	    acesound tables with Customs' versions (GMod registers classes before autorun, so
	    registration hooks cannot intercept them). Class names stay the same, so dupes
	    paste with or without Customs.
]]
AddCSLuaFile()

if not ACE or not ACE.DefineEngine or not ACE.Weapons then
	ErrorNoHalt("[ACE Customs] ACE was not found. ACE Customs needs ACE Canary Edition installed.\n")
	return
end

ACE.Customs = { Loaded = true }

-- Strings the branch adds to ACE's .properties files. Customs cannot change ACE files, so
-- it adds them at runtime instead.
if CLIENT then
	language.Add("tool.acemenu.reload", "Copy an engine or gearbox into the menu")
end

local Override = "ace_customs/override/"
local Patches  = "ace_customs/patches/"

-- Sends every client-side Customs file once, so the hooks below can include them on clients.
if SERVER then
	local function SendFolder(Folder)
		local Files, Folders = file.Find(Folder .. "*", "LUA")
		for _, Name in ipairs(Files) do
			local Path = Folder .. Name
			local ServerOnly = string.find(Path, "/server/", 1, true)
				or string.find(Path, "starfall/libs_sv/", 1, true)
				or (string.find(Path, "/entities/", 1, true) and Name == "init.lua")
			if not ServerOnly and string.EndsWith(Name, ".lua") then AddCSLuaFile(Path) end
		end
		for _, Sub in ipairs(Folders) do SendFolder(Folder .. Sub .. "/") end
	end
	SendFolder("ace_customs/")
end

local function Shared(Path) include(Path) end
local function Server(Path) if SERVER then include(Path) end end

-- The same order as the branch's acf_globals.lua.
Shared(Patches .. "sh_globals.lua")
Shared(Override .. "ace/shared/sh_ace_functions.lua")
if SERVER then AddCSLuaFile("ace/shared/mobility/sh_mobility.lua") end
Shared("ace/shared/mobility/sh_mobility.lua")
Shared(Patches .. "sh_loader.lua")

Server(Patches .. "sv_acfbase.lua")
Server(Override .. "ace/server/sv_heat.lua")
Server("ace/server/sv_mobility.lua")
Server("ace/server/sv_mobility_log.lua")
Server(Override .. "ace/server/sv_adminsettings.lua")

-- Customs' menu GUI (override/ace/client/cl_acemenu_gui.lua) is a vgui panel file: Customs'
-- acemenu tool registers it with vgui.RegisterFile when its panel is built.

-- Entities, weapons and tools: the PreRegister hooks never reached this file in testing, and at
-- autorun time the registries are still empty. At InitPostEntity registration is complete,
-- so the registered tables are refilled in place from Customs' files; instances resolve
-- methods through these same tables, so everything spawned behaves as Customs' version.
-- On a lua refresh autorun re-runs with registration already complete and InitPostEntity
-- never firing again, so the refill also runs right away when the registry is populated.
local function Refill(t, Global, Dir, ServerFile, ClientFile)
	local Kept = {}
	for _, Key in ipairs({ "Folder", "ClassName", "Base", "Type", "Category", "Spawnable", "AdminOnly" }) do
		Kept[Key] = t[Key]
	end
	for Key in pairs(t) do t[Key] = nil end
	for Key, Value in pairs(Kept) do t[Key] = Value end
	-- GMod starts every SWEP table with these before including its files.
	if Global == "SWEP" then
		t.Primary   = {}
		t.Secondary = {}
	end

	local Old = _G[Global]
	_G[Global] = t
	if SERVER then
		include(Dir .. (file.Exists(Dir .. ServerFile, "LUA") and ServerFile or "shared.lua"))
	else
		include(Dir .. (file.Exists(Dir .. ClientFile, "LUA") and ClientFile or "shared.lua"))
	end
	_G[Global] = Old
end

local function RefillRegistered()
	for _, Class in ipairs({ "acf_engine", "acf_gearbox", "acf_fueltank" }) do
		local Stored = scripted_ents.GetStored(Class)
		if Stored and Stored.t then
			Refill(Stored.t, "ENT", Override .. "entities/" .. Class .. "/", "init.lua", "cl_init.lua")
			-- Inheritance is resolved from the outer record, not from the table itself.
			Stored.Base = Stored.t.Base or Stored.Base
		else
			ErrorNoHalt("[ACE Customs] " .. Class .. " is not registered; is ACE installed fully?\n")
		end
	end

	for _, Class in ipairs({ "weapon_ace_torch" }) do
		local Stored = weapons.GetStored(Class)
		if Stored then
			Refill(Stored, "SWEP", Override .. "weapons/" .. Class .. "/", "init.lua", "cl_init.lua")
		end
	end

	-- Tools live in the registered gmod_tool weapons' Tool table. Re-including Customs'
	-- tool file with TOOL pointing at the live object rewrites its methods in place.
	local ToolModes = { "acemenu", "acesound" }
	local function RefillTool(Obj, Mode)
		TOOL = Obj
		include(Override .. "weapons/gmod_tool/stools/" .. Mode .. ".lua")
		TOOL:CreateConVars()
		TOOL = nil
	end

	local ToolGun = weapons.GetStored("gmod_tool")
	local Registry = ToolGun and ToolGun.Tool
	for _, Mode in ipairs(ToolModes) do
		local Obj = Registry and Registry[Mode]
		if Obj then
			RefillTool(Obj, Mode)
		else
			ErrorNoHalt("[ACE Customs] tool " .. Mode .. " is not registered\n")
		end
	end

	-- A spawned toolgun holds a table.Copy snapshot of every tool, taken when the weapon
	-- initializes; a connecting client's first toolgun snapshots them before this refill.
	-- Rewrite those copies as well or their methods stay ACE's.
	for _, Wep in ipairs(ents.FindByClass("gmod_tool")) do
		if Wep.Tool then
			for _, Mode in ipairs(ToolModes) do
				local Obj = Wep.Tool[Mode]
				if Obj then RefillTool(Obj, Mode) end
			end
		end
	end
end

-- The spawnmenu captures every tool's BuildCPanel by value when PopulateToolMenu runs,
-- before this refill, and builds each tool's control panel once from that frozen copy.
-- Point the menu entries at the live tool objects and drop any panel already built from
-- ACE's version, so it rebuilds on the next selection.
if CLIENT then
	local function RepairToolMenu()
		for _, Tab in ipairs(spawnmenu.GetTools()) do
			for _, Category in pairs(Tab.Items) do
				for _, Item in pairs(Category) do
					if istable(Item) and (Item.ItemName == "acemenu" or Item.ItemName == "acesound") then
						local Mode = Item.ItemName
						Item.CPanelFunction = function(CPanel)
							local ToolGun = weapons.GetStored("gmod_tool")
							local Obj = ToolGun and ToolGun.Tool and ToolGun.Tool[Mode]
							if Obj and Obj.BuildCPanel then Obj.BuildCPanel(CPanel) end
						end
					end
				end
			end
		end

		for _, Mode in ipairs({ "acemenu", "acesound" }) do
			local CPanel = controlpanel.Get(Mode)
			if IsValid(CPanel) and CPanel:GetInitialized() then CPanel:Remove() end
		end
	end

	if scripted_ents.GetStored("acf_engine") then
		RepairToolMenu()
	else
		hook.Add("InitPostEntity", "ACE_Customs_ToolMenu", RepairToolMenu)
	end
end

if scripted_ents.GetStored("acf_engine") then
	RefillRegistered()
else
	hook.Add("InitPostEntity", "ACE_Customs_Refill", RefillRegistered)
end

-- Starfall: swap the server acf library module for Customs' version once Starfall has
-- loaded its modules (its Initialize hook).
if SERVER then
	hook.Add("InitPostEntity", "ACE_Customs_Starfall", function()
		local Path = "starfall/libs_sv/acf.lua"
		local Module = SF and SF.Modules and SF.Modules.acf and SF.Modules.acf[Path]
		if not Module then return end
		local Compiled = CompileFile(Override .. Path)
		-- The module registers ACF's privileges again; Starfall's reload flag allows that.
		local Reloading = SF.ReloadingLibrary
		SF.ReloadingLibrary = true
		local Init = Compiled and Compiled()
		SF.ReloadingLibrary = Reloading
		if Init then Module.init = Init end
	end)
end

print("[ACE Customs] Loaded.")
