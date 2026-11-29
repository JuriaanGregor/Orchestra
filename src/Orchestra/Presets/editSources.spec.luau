--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local edit = require(script.Parent.edit)
local resolve = require(script.Parent.resolve)

type Definition = resolve.Definition

local BUSES = { "SFX", "Music" }
local EQ = { Name = "Equalizer" }

local FOOTSTEPS = "Footsteps-KAFMR"
local ZOMBIE = "Zombie-BCDEF"

local function base(): Definition
	return {
		Name = "Base",
		Sources = {
			[FOOTSTEPS] = {
				Name = "Footsteps",
				Volume = 0.8,
				Inserts = { { Id = "Tone", Effect = EQ, Props = { LowGain = -4 } } },
			},
		},
	}
end

-- The changes Store would write for `child`, which extends Base
local function store(child: Definition): edit.Changes
	local registry = { Base = base(), [child.Name] = child }
	return edit.diff(resolve(registry, { "Base" }, BUSES), resolve(registry, { child.Name }, BUSES))
end

describe("edit: sources", function()
	it("tells a source ID from a bus or Main", function()
		expect(edit.isSource(FOOTSTEPS)).toBe(true)
		expect(edit.isSource("SFX")).toBe(false)
		expect(edit.isSource(edit.MAIN)).toBe(false)
	end)

	it("sets a source's volume and insert props through the same edits as a bus", function()
		local mobile: Definition = { Name = "Mobile", Extends = "Base" }
		edit.setVolume(mobile, FOOTSTEPS, 0.5)
		edit.setInsertProp(mobile, FOOTSTEPS, "Tone", "LowGain", -6)
		edit.setInsertProp(mobile, FOOTSTEPS, "Tone", "Bypass", true)

		expect(mobile.Sources).toEqual({
			[FOOTSTEPS] = { Volume = 0.5, Inserts = { { Id = "Tone", Props = { LowGain = -6 }, Bypass = true } } },
		})
		expect(mobile.Buses).toBeNil()

		expect(store(mobile).Sources).toEqual({
			[FOOTSTEPS] = { Volume = 0.5, Inserts = { { Id = "Tone", Props = { LowGain = -6 }, Bypass = true } } },
		})
	end)

	it("adds an insert to a source", function()
		local mobile: Definition = { Name = "Mobile", Extends = "Base" }
		edit.addInsert(mobile, ZOMBIE, "Room", { Name = "Reverb" })
		expect((mobile.Sources :: any)[ZOMBIE].Inserts[1].Id).toBe("Room")
	end)

	it("sets and diffs a source's name", function()
		local mobile: Definition = { Name = "Mobile", Extends = "Base" }
		edit.setSourceName(mobile, FOOTSTEPS, "Steps")
		edit.setSourceName(mobile, ZOMBIE, "Zombie")
		expect(store(mobile).Sources).toEqual({
			[FOOTSTEPS] = { Name = "Steps" },
			[ZOMBIE] = { Name = "Zombie" },
		})

		-- The same name as the parent's is nothing to store
		local same: Definition = { Name = "Same", Extends = "Base" }
		edit.setSourceName(same, FOOTSTEPS, "Footsteps")
		expect(store(same).Sources).toBeNil()
	end)

	it("refuses a name on something that isn't a source", function()
		expect(function()
			edit.setSourceName({ Name = "Base" }, "SFX", "Effects")
		end).toThrow()
	end)

	it("keeps a source the parent doesn't mention, even at the default volume", function()
		local mobile: Definition = { Name = "Mobile", Extends = "Base" }
		edit.setVolume(mobile, ZOMBIE, 1)
		expect(store(mobile).Sources).toEqual({ [ZOMBIE] = { Volume = 1 } })
	end)

	it("stores nothing for sources the parent already sets the same", function()
		local mobile: Definition = { Name = "Mobile", Extends = "Base" }
		edit.setVolume(mobile, FOOTSTEPS, 0.8)
		expect(store(mobile).Sources).toBeNil()
	end)

	it("writes the whole source for a preset with no parent", function()
		local registry = { Base = base() }
		local changes = edit.diff(resolve(registry, {}, BUSES), resolve(registry, { "Base" }, BUSES))
		expect(changes.Sources).toEqual({
			[FOOTSTEPS] = {
				Name = "Footsteps",
				Volume = 0.8,
				Inserts = { { Id = "Tone", Effect = EQ, Props = { LowGain = -4 } } },
			},
		})
	end)
end)
