-- Checks the spec-aware engine points pricing (sh_ace_points_model.lua): the legacy horsepower
-- path is unchanged, the spec path prices power density, volume and engine kind as designed, and
-- a median-density engine keeps its power-only price.
local root = assert(arg[1], "usage: ace_engine_points_luajit_selftest.lua <ACE repo>")
root = root:gsub("\\", "/"):gsub("/$", "")

ACE = ACE or {}
assert(loadfile(root .. "/lua/ace/shared/sh_ace_points_model.lua"))()

local Model = ACE.PointsModel
assert(Model.EngRefDensity and Model.kEngDensityExp and Model.EngKindCost, "pricing constants missing")

local function near(A, B, Tol) return math.abs(A / B - 1) <= (Tol or 1e-9) end

-- Legacy path: a number prices power-only, exactly as before.
local HP = 200 / 0.7457 -- 200 kW in mechanical horsepower, as the legacy callers compute it
local Legacy = ACE.Points.EngineCost(HP)
assert(near(Legacy, Model.kEng * HP * Model.Scale), "legacy price must be power-only")

-- A spec at the reference density prices exactly like the bare power.
local AtRef = ACE.Points.EngineCost({ peakpower = 200, weight = 200 / Model.EngRefDensity, enginetype = "V8" })
assert(near(AtRef, Legacy), "reference-density spec must equal the power-only price")

-- Below the reference there is no discount: the mass budget is the vehicle's problem, not points.
local Heavy = ACE.Points.EngineCost({ peakpower = 200, weight = 500, enginetype = "V8" })
assert(near(Heavy, Legacy), "below-reference density must not discount")

-- Twice the reference density pays 2^exp.
local Dense = ACE.Points.EngineCost({ peakpower = 200, weight = 200 / (2 * Model.EngRefDensity), enginetype = "I4" })
assert(near(Dense / Legacy, 2 ^ Model.kEngDensityExp, 1e-6), "density premium must follow the exponent")

-- Turbines pay the kind premium; unknown kinds pay nothing extra.
local Turb = ACE.Points.EngineCost({ peakpower = 200, weight = 200 / Model.EngRefDensity, enginetype = "Turbine" })
assert(near(Turb / Legacy, Model.EngKindCost.Turbine, 1e-6), "turbine must pay the kind premium")
local Unknown = ACE.Points.EngineCost({ peakpower = 200, weight = 200 / Model.EngRefDensity, enginetype = "Wankel" })
assert(near(Unknown, Legacy), "unknown kinds must not pay a premium")

-- Volume: only above the reference volumetric density, and only when a volume is carried.
-- in3 to m3: a 200 kW engine in 1 m^3 is 200 kW/m^3, far below reference -> no change.
local Bulky = ACE.Points.EngineCost({ peakpower = 200, weight = 200 / Model.EngRefDensity, enginetype = "V8", motorvolume = 1 / 1.6387064e-5 })
assert(near(Bulky, Legacy), "low volumetric density must not change the price")
-- 200 kW in 0.1 m^3 is 2000 kW/m^3, above the 600 reference: factor (2000/600)^exp.
local Compact = ACE.Points.EngineCost({ peakpower = 200, weight = 200 / Model.EngRefDensity, enginetype = "V8", motorvolume = 0.1 / 1.6387064e-5 })
assert(near(Compact / Legacy, (2000 / Model.EngRefVolDensity) ^ Model.kEngVolumeExp, 1e-6), "volumetric premium must follow the exponent")

-- Missing fields degrade gracefully to the power-only price.
local Bare = ACE.Points.EngineCost({ peakpower = 200 })
assert(near(Bare, Legacy), "a spec without weight or volume must price power-only")
assert(ACE.Points.EngineCost({}) == 0, "an empty spec is free")

print("ace_engine_points_luajit_selftest: ok")
