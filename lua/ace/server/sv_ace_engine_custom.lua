-- Server side of the custom engine editor in the ACE menu.
--
-- The menu sends the design (Params only, contracts section 8) here as it is edited. It is
-- clamped and test-resolved with the shared code, then kept for the player. The ACE menu tool
-- spawns or updates a custom engine from the kept Params when the menu's engine id is
-- ace_custom. The client's numbers are never used as they arrive.

util.AddNetworkString( "ACE_EngineCustomParams" )

local MaxBytes  = 4096 -- a design is a few hundred bytes
local MinPeriod = 0.1  -- seconds between two uploads from one player

--- The player's current custom engine design, clamped on arrival.
-- @param Ply Player
-- @return table|nil A copy of the clean Params; nil when none was sent or it is no longer valid.
function ACE.GetCustomEngineParams( Ply )
	local Kept = IsValid( Ply ) and Ply.ACE_CustomEngineParams
	if not Kept then return nil end

	-- Clamped again: a motor type may have been replaced since the upload.
	local Params = ACE.EngineSpec.ClampParams( Kept )
	if not Params then return nil end

	local Ok = pcall( ACE.EngineSpec.Resolve, nil, Params )
	if not Ok then return nil end

	return Params
end

--- Clamps, test-resolves and keeps a design for a player.
-- @param Ply Player
-- @param Params table Raw Params from the client.
-- @return boolean Whether the design was kept.
-- @return string|nil Why not.
function ACE.SetCustomEngineParams( Ply, Params )
	if not IsValid( Ply ) then return false, "No player." end

	local Clean = istable( Params ) and ACE.EngineSpec.ClampParams( Params ) or nil
	if not Clean then return false, "Unknown motor type." end

	local Ok = pcall( ACE.EngineSpec.Resolve, nil, Clean )
	if not Ok then return false, "That design can't be built." end

	Ply.ACE_CustomEngineParams = Clean
	return true
end

net.Receive( "ACE_EngineCustomParams", function( Len, Ply )
	if not IsValid( Ply ) then return end

	local Now = SysTime()
	if ( Ply.ACE_CustomEngineSent or 0 ) + MinPeriod > Now then return end
	Ply.ACE_CustomEngineSent = Now

	if Len > MaxBytes * 8 then return end

	local Size = net.ReadUInt( 16 )
	if Size == 0 or Size > MaxBytes then return end

	local Json = net.ReadData( Size )
	local Params = util.JSONToTable( Json or "" )

	local Ok, Why = ACE.SetCustomEngineParams( Ply, Params )
	if not Ok then
		ACE.SendNotify( Ply, false, Why or "Invalid engine design." )
	end
end )
