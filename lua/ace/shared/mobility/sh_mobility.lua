-- Loads the drivetrain modules on both realms. The server runs the physics; the client uses
-- the engine model for menu graphs.

local Files = {
	"units.lua",
	"engine_spec.lua",
	"engine_model.lua",
	"engine_layout.lua",
	"motor_piston.lua",
	"motor_turbine.lua",
	"motor_electric.lua",
	"engine_design.lua",
	"engine_cost.lua",
	"engine_editor.lua",
	"thermal_model.lua",
	"battery_model.lua",
	"solver.lua",
	"torque_converter.lua",
	"gearbox_size.lua",
	"drivetrain.lua",
	"vehicle.lua",
}

for _, Name in ipairs(Files) do
	local Path = "ace/shared/mobility/" .. Name
	if SERVER then AddCSLuaFile(Path) end
	include(Path)
end
