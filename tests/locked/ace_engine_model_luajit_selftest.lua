-- LOCKED (P6). Checks ACE.EngineModel.Resolve against docs/engines/contracts.md section 5:
-- every piston layout and cylinder count resolves to an existing ACE model, sizes follow
-- cylinders and bore, and callers get a parts list plus a hull.
-- Copied to tests/lua/ace_engine_model_luajit_selftest.lua; the implementer must not edit it.
local root = assert(arg[1], "usage: ace_engine_model_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_layout.lua"))()
local Resolve = assert(ACE.EngineModel and ACE.EngineModel.Resolve, "ACE.EngineModel.Resolve missing")

local function exists(Path)
	local F = io.open(root .. "/" .. Path, "rb")
	if F then F:close() return true end
	return false
end

local function spec(Layout, Cyl, Bore, Stroke)
	return { params = { Type = "Piston", Layout = Layout, Cylinders = Cyl, Bore = Bore or 90, Stroke = Stroke or 90 } }
end

local function extent(Hull, Axis) return Hull.Maxs[Axis] - Hull.Mins[Axis] end
local function volume(Hull) return extent(Hull, "x") * extent(Hull, "y") * extent(Hull, "z") end
local function longest(Hull) return math.max(extent(Hull, "x"), extent(Hull, "y"), extent(Hull, "z")) end

local Cases = {
	I = { 1, 2, 3, 4, 5, 6, 8 }, V = { 2, 4, 6, 8, 10, 12, 16 }, B = { 2, 4, 6, 8 },
	R = { 3, 5, 7, 9, 14, 18 }, W = { 12, 16 }, Single = { 1 }, Wankel = { 1, 2, 3 },
}
local Checked = 0
for Layout, Counts in pairs(Cases) do
	for _, Cyl in ipairs(Counts) do
		local Parts, Hull = Resolve(spec(Layout, Cyl))
		local Tag = Layout .. Cyl
		assert(type(Parts) == "table" and #Parts >= 1, Tag .. ": no parts")
		for _, P in ipairs(Parts) do
			assert(type(P.Model) == "string" and exists(P.Model), Tag .. ": model missing on disk: " .. tostring(P.Model))
			assert(P.Scale and P.Scale.x > 0 and P.Scale.y > 0 and P.Scale.z > 0, Tag .. ": bad scale")
			assert(P.Pos and P.Ang, Tag .. ": part needs Pos and Ang")
		end
		assert(Hull and Hull.Mins and Hull.Maxs and volume(Hull) > 0, Tag .. ": bad hull")
		local A, B2 = Resolve(spec(Layout, Cyl))
		assert(A[1].Model == Parts[1].Model and volume(B2) == volume(Hull), Tag .. ": not deterministic")
		Checked = Checked + 1
	end
end

-- More cylinders in a row -> longer crank (x; V height does not grow with count); bigger bore -> bigger engine.
for _, Layout in ipairs({ "I", "V", "B" }) do
	local _, Small = Resolve(spec(Layout, Layout == "I" and 3 or 4))
	local _, Big = Resolve(spec(Layout, Layout == "I" and 6 or 8))
	assert(extent(Big, "x") > extent(Small, "x"), Layout .. ": more cylinders must be longer")
end
local _, Narrow = Resolve(spec("I", 4, 70))
local _, Wide = Resolve(spec("I", 4, 130))
assert(volume(Wide) > volume(Narrow), "bigger bore must give a bigger hull")
local _, Short = Resolve(spec("I", 4, 90, 70))
local _, Tall = Resolve(spec("I", 4, 90, 130))
assert(volume(Tall) > volume(Short), "longer stroke must give a bigger hull")

-- Sanity: a 4.0 L-class V8 (bore 100, stroke 80) is between 0.4 and 1.2 m long (hull in inches).
local _, V8 = Resolve(spec("V", 8, 100, 80))
local L = longest(V8) * 0.0254
assert(L > 0.4 and L < 1.2, "V8 length " .. L .. " m is not engine-sized")

-- Input must not be modified.
local S = spec("V", 8)
Resolve(S)
assert(S.params.Cylinders == 8 and S.parts == nil, "Resolve must not modify the spec")

print(("ace_engine_model_luajit_selftest: OK (%d layouts/counts)"):format(Checked))
