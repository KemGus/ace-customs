-- Checks the pure logic behind the custom engine editor (lua/ace/shared/mobility/engine_editor.lua):
-- type list, defaults, slider decimals and snapping, file name sanitising and the stats text.
local root = assert(arg[1], "usage: ace_engine_editor_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_spec.lua"))()
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_editor.lua"))()

local Ed = ACE.EngineEditor
assert(type(Ed) == "table", "ACE.EngineEditor missing")

-- Zero registered types: plain messages, no errors.
assert(#Ed.TypeList() == 0, "no types registered yet")
local Lines, Msg = Ed.StatsLines({ Type = "Nope" })
assert(Lines == nil and type(Msg) == "string" and Msg:find("motor types"), "empty registry message: " .. tostring(Msg))
assert(Ed.NewParams("Nope") == nil)

ACE.DefineMotorType("StubB", { Name = "Beta", Output = "Shaft", Params = {
	{ Name = "Size", Kind = "number", Min = 1, Max = 10, Step = 0.5, Default = 2, Unit = "L" },
	{ Name = "Fuel", Kind = "enum", Options = { "Petrol", "Diesel" }, Default = "Petrol" },
	{ Name = "Turbo", Kind = "bool", Default = false },
}, Resolve = function(P)
	return { name = "Stub " .. P.Size, torque = P.Size * 100, peakpower = P.Size * 80, weight = P.Size * 50,
		peaktqrpm = 3000, peakpowerrpm = 4000, idlerpm = 800, limitrpm = 5000, peakminrpm = 2000, peakmaxrpm = 4500, fuel = P.Fuel }
end, Caps = { KWPerKg = 1 } })
ACE.DefineMotorType("StubA", { Name = "Alpha", Output = "Shaft", Params = {}, Resolve = function() error("boom") end })

local List = Ed.TypeList()
assert(#List == 2 and List[1].Id == "StubA" and List[2].Id == "StubB", "sorted by display name")

local P = Ed.NewParams("StubB")
assert(P.Type == "StubB" and P.Size == 2 and P.Fuel == "Petrol" and P.Turbo == false)

assert(Ed.DecimalsFor(1) == 0 and Ed.DecimalsFor(0.5) == 1 and Ed.DecimalsFor(0.25) == 2 and Ed.DecimalsFor(nil) == 0)
local F = ACE.MotorTypes.StubB.Params[1]
assert(Ed.Snap(F, 3.3) == 3.5 and Ed.Snap(F, 99) == 10 and Ed.Snap(F, -4) == 1 and Ed.Snap(F, 0 / 0) == 2)

assert(Ed.SanitiseName("My Engine 1") == "My Engine 1")
local Path = Ed.SanitiseName("../../etc/passwd")
assert(Path and not Path:find("[/" .. string.char(92) .. "]") and not Path:find("^%."), tostring(Path))
assert(not Ed.SanitiseName("a/b" .. string.char(92) .. "c:d"):find("[/" .. string.char(92) .. ":]"))
assert(Ed.SanitiseName("  .hidden ") == "hidden")
assert(Ed.SanitiseName("") == nil and Ed.SanitiseName("...") == nil and Ed.SanitiseName(nil) == nil and Ed.SanitiseName(12) == nil)
assert(#Ed.SanitiseName(string.rep("x", 200)) == 40)

-- Stats come from Resolve; a cap shows up as a line.
local Stats, Spec = Ed.StatsLines(P)
assert(Stats and Spec.params.Type == "StubB", "stats for a valid design")
local Text = table.concat(Stats, "\n")
assert(Text:find("Torque") and Text:find("Power") and Text:find("Weight") and Text:find("RPM"), Text)
assert(Text:find("Capped") and Text:find("real") and Text:find("in game"), "cap not listed: " .. Text)

-- A type whose Resolve errors gives a message, not an error.
local Bad, BadMsg = Ed.StatsLines({ Type = "StubA" })
assert(Bad == nil and type(BadMsg) == "string")

print("engine editor logic ok")
