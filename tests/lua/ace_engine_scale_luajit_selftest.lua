-- Checks ACE.EngineModel.Scale and the size part of ACE.EngineModel.Resolve (P6b):
-- s = (Vd / Vd_ref) ^ (1/3), clamped to 0.5 .. 3, and the resolved hull has the model's volume
-- times Vd / Vd_ref.
local root = assert(arg[1], "usage: ace_engine_scale_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/mobility/engine_layout.lua"))()
local EM = ACE.EngineModel
assert(EM and EM.Scale and EM.Resolve and EM.Models, "ACE.EngineModel.Scale missing")

local function near(A, B, Tol) return math.abs(A - B) <= (Tol or 1e-9) * math.max(1, math.abs(A), math.abs(B)) end
local function volume(Hull)
	return (Hull.Maxs.x - Hull.Mins.x) * (Hull.Maxs.y - Hull.Mins.y) * (Hull.Maxs.z - Hull.Mins.z)
end
local function rowOf(Model)
	for _, R in ipairs(EM.Models) do if R.Model == Model then return R end end
end

-- Every row carries its reference displacement.
for _, R in ipairs(EM.Models) do
	assert(type(R.Vd) == "number" and R.Vd > 0, R.Model .. ": no reference displacement")
end

local Checked = 0
for _, R in ipairs(EM.Models) do
	local Layout = R.Layout == "Wankel" and "Wankel" or R.Layout
	local function spec(Vd)
		return { params = { Layout = Layout, Cylinders = R.Cylinders, Bore = R.Bore, Stroke = R.Stroke }, displacement = Vd }
	end

	-- Whichever row of that layout the picker lands on, test against that row.
	local Parts = EM.Resolve(spec(R.Vd))
	local Picked = rowOf(Parts[1].Model)
	local Tag = Picked.Model

	-- Stock-reference displacement: scale 1, no note.
	local S, Raw, Note = EM.Scale(spec(Picked.Vd))
	assert(near(S, 1) and near(Raw, 1) and Note == nil, Tag .. ": reference displacement must give 1, got " .. S)

	-- Eight times the displacement: twice the size.
	S, Raw, Note = EM.Scale(spec(Picked.Vd * 8))
	assert(near(S, 2) and Note == nil, Tag .. ": 8x displacement must give 2, got " .. S)

	-- Clamps, with a note.
	S, Raw, Note = EM.Scale(spec(Picked.Vd * 1000))
	assert(S == 3 and near(Raw, 10) and type(Note) == "string" and #Note > 0, Tag .. ": upper clamp")
	S, Raw, Note = EM.Scale(spec(Picked.Vd / 1000))
	assert(S == 0.5 and near(Raw, 0.1) and type(Note) == "string", Tag .. ": lower clamp")

	-- Deterministic.
	local A, B = EM.Scale(spec(Picked.Vd * 3.3)), EM.Scale(spec(Picked.Vd * 3.3))
	assert(A == B, Tag .. ": not deterministic")

	-- Resolve: the hull volume is the model's times Vd / Vd_ref (inside the clamp), the proportions
	-- follow the shape, the part reports the size scale, and no note comes back inside the clamp.
	local P, Hull, Info = EM.Resolve(spec(Picked.Vd * 2))
	local Base = (Picked.Maxs[1] - Picked.Mins[1]) * (Picked.Maxs[2] - Picked.Mins[2]) * (Picked.Maxs[3] - Picked.Mins[3])
	assert(near(P[1].SizeScale, 2 ^ (1 / 3)) and near(P[1].SizeRaw, 2 ^ (1 / 3)), Tag .. ": part size scale")
	assert(near(volume(Hull) / Base, 2, 1e-6), Tag .. ": hull volume ratio " .. volume(Hull) / Base)
	assert(Info == nil, Tag .. ": no note expected inside the clamp")
	assert(P[1].Scale.x > 0 and P[1].Scale.y > 0 and P[1].Scale.z > 0, Tag .. ": bad scale")

	-- Clamped: the note is returned by Resolve as well.
	local _, _, Clamped = EM.Resolve(spec(Picked.Vd * 1000))
	assert(Clamped and Clamped.Notes and #Clamped.Notes == 1, Tag .. ": clamp note from Resolve")
	Checked = Checked + 1
end

-- Without Spec.displacement the displacement comes from the params: 0.6 L and 20 L, same layout.
local function params(Cyl, Bore, Stroke) return { params = { Layout = "I", Cylinders = Cyl, Bore = Bore, Stroke = Stroke } } end
local Small = params(4, 55, 63) -- 0.598 L
local Large = params(4, 200, 160) -- 20.1 L
local S1, R1 = EM.Scale(Small)
local S2 = EM.Scale(Large)
assert(S2 > S1, ("0.6 L / 20 L scales look wrong: %g / %g"):format(S1, S2))
local VdSmall = math.pi / 4 * 55 ^ 2 * 63 * 4 / 1e6
local Parts = EM.Resolve(Small)
assert(near(R1, (VdSmall / rowOf(Parts[1].Model).Vd) ^ (1 / 3)), "params displacement formula")

-- Resolve does not modify its input.
local Copy = params(4, 55, 63)
EM.Resolve(Copy)
assert(Copy.params.Bore == 55 and Copy.displacement == nil and Copy.parts == nil, "Resolve must not modify the spec")

print(("ace_engine_scale_luajit_selftest: OK (%d models)"):format(Checked))
