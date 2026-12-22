-- shared.lua

-- Scalable, like the gearbox: a custom engine's model is scaled to its real size (ApplyEngine in
-- sv_engine_spawn.lua). Stock engines keep scale 1 and never use the scaling code.
DEFINE_BASECLASS( "ace_scalability" )

ENT.PrintName = "ACF Engine"
ENT.WireDebugName = "ACF Engine"

-- A client builds the collision of a scaled entity only for models listed in ACE.ModelData
-- (entities/ace_scalability/cl_init.lua), so every engine body model is listed. No Shape or
-- volumefunction: the shape pickers of crates and tanks skip entries without them.
if ACE and ACE.EngineModel and ACE.EngineModel.Models and ACE.ModelData then
	for _, Row in ipairs( ACE.EngineModel.Models ) do
		if not ACE.ModelData[Row.Model] then
			ACE.DefineModelData( Row.Model, { Model = Row.Model, physMaterial = "metal" } )
		end
	end
end

-- The scalable base blocks the resizing tools; that only matters for an engine that is scaled.
function ENT:CanTool( Ply, Trace, Mode, ... )
	if not self.IsScalable then return true end
	return self.BaseClass.CanTool( self, Ply, Trace, Mode, ... )
end
