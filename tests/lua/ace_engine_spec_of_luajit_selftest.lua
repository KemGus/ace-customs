-- ACE.EngineSpec.Of: the one lookup of the stats a placed engine runs on.
local root = assert(arg[1], "usage: ace_engine_spec_of_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_spec.lua"))()

local Stock = { id = "5.7-V8", torque = 600 }
ACE.Weapons = { Engines = { ["5.7-V8"] = Stock } }

-- Stock engine: its definition, by id, without a Spec.
assert(ACE.EngineSpec.Of({ Id = "5.7-V8" }) == Stock, "stock engine must read its definition")
assert(ACE.EngineSpec.Of({ Id = "nope" }) == nil, "unknown id must give nil")
assert(ACE.EngineSpec.Of(nil) == nil)

-- Custom and foreign engines: their own Spec wins over the id.
local Spec = { id = "ace_custom", torque = 123 }
assert(ACE.EngineSpec.Of({ Id = "ace_custom", Spec = Spec }) == Spec, "custom engine must read its Spec")

-- Client: Params networked as JSON are resolved with the same code and cached until they change.
ACE.DefineMotorType("OfTest", {
	Output = "Shaft",
	Params = { { Name = "Size", Kind = "number", Min = 1, Max = 10, Default = 2 } },
	Resolve = function(P) return { torque = P.Size * 100 } end,
})
local Json = '{"Type":"OfTest","Size":3}'
util = { JSONToTable = function(S) return { Type = "OfTest", Size = tonumber(S:match("Size\":(%d+)")) } end }
local Client = { GetNWString = function() return Json end }
local A = ACE.EngineSpec.Of(Client)
assert(A and A.torque == 300 and A.motortype == "OfTest", "client must resolve networked Params")
assert(ACE.EngineSpec.Of(Client) == A, "client spec must be cached while the string is unchanged")
Json = '{"Type":"OfTest","Size":4}'
assert(ACE.EngineSpec.Of(Client).torque == 400, "client spec must follow a changed string")
Json = ""
assert(ACE.EngineSpec.Of(Client) == nil, "no Params string means a stock engine: nil")

print("ace_engine_spec_of_luajit_selftest: OK")
