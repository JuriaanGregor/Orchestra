--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local serialize = require(script.Parent.serialize)

local function lines(...: string): string
	return table.concat({ ... }, "\n") .. "\n"
end

describe("serialize: sources", function()
	it("writes sources after Main, sorted by ID in brackets, with Name first", function()
		local source = serialize.definition({
			Name = "Mobile",
			Extends = "Base",
			Main = { Volume = 0.9 },
			Sources = {
				["Zombie-BCDEF"] = { Volume = 0.5 },
				["Footsteps-KAFMR"] = { Volume = 0.8, Name = "Footsteps" },
			},
		}, { ModuleName = "Mobile" })

		expect(source).toBe(
			lines(
				"--!nonstrict",
				"return {",
				'\tExtends = "Base",',
				"\tMain = {",
				"\t\tVolume = 0.9,",
				"\t},",
				"\tSources = {",
				'\t\t["Footsteps-KAFMR"] = { Name = "Footsteps", Volume = 0.8 },',
				'\t\t["Zombie-BCDEF"] = { Volume = 0.5 },',
				"\t},",
				"}"
			)
		)
	end)
end)
