--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local edit = require(script.Parent.edit)
local resolve = require(script.Parent.resolve)

type Definition = resolve.Definition

local BUSES = { "SFX", "Music" }

-- Stand-ins for Enums items: resolve only compares them by identity and reads their Name
local EQ = { Name = "Equalizer" }
local COMPRESSOR = { Name = "Compressor" }
local LIMITER = { Name = "Limiter" }

local function base(): Definition
	return {
		Name = "Base",
		Transition = { Time = 0.5 },
		Buses = {
			Music = { Volume = 0.8, Inserts = { { Id = "Tone", Effect = EQ, Props = { LowGain = 0 } } } },
		},
		Main = {
			Inserts = {
				{ Id = "Glue", Effect = COMPRESSOR, Props = { Ratio = 2 } } :: resolve.InsertEntry,
				{ Id = "Ceiling", Effect = LIMITER },
			},
		},
	}
end

local function mobile(): Definition
	return {
		Name = "Mobile",
		Extends = "Base",
		Buses = { Music = { Inserts = { { Id = "Tone", Props = { LowGain = -12 } } } } },
	}
end

-- Resolves `definition`'s parent chain and the edited definition, over `others`, and diffs them
local function changesOf(definition: Definition, others: { Definition })
	local registry: { [string]: Definition } = {}
	for _, other in others do
		registry[other.Name] = other
	end
	registry[definition.Name] = definition

	local parent = resolve(registry, if definition.Extends then { definition.Extends } else {}, BUSES)
	local target = resolve(registry, { definition.Name }, BUSES)

	return edit.diff(parent, target), registry, target
end

-- The diffed definition must resolve to the same mix as the edited one
local function expectRoundTrip(definition: Definition, others: { Definition })
	local changes, registry, target = changesOf(definition, others)

	local stored: Definition = {
		Name = definition.Name,
		Extends = definition.Extends,
		Transition = changes.Transition,
		Buses = changes.Buses,
		Main = changes.Main,
	}
	local storedRegistry = table.clone(registry)
	storedRegistry[definition.Name] = stored

	local again = resolve(storedRegistry, { definition.Name }, BUSES)

	local function shape(resolved: resolve.Resolved)
		local function gain(g: resolve.ResolvedGain)
			local inserts = {}
			for _, insert in g.Inserts do
				table.insert(inserts, { Id = insert.Id, Effect = insert.Effect.Name, Props = insert.Props })
			end
			return { Volume = g.Volume, Inserts = inserts, Transition = g.Transition }
		end
		return { Music = gain(resolved.Buses.Music), SFX = gain(resolved.Buses.SFX), Main = gain(resolved.Main) }
	end

	expect(shape(again)).toEqual(shape(target))
	return changes
end

describe("edit", function()
	describe("volumes", function()
		it("keeps a volume that differs from the parent", function()
			local definition = mobile()
			edit.setVolume(definition, "Music", 0.65)

			local changes = expectRoundTrip(definition, { base() })

			expect((changes.Buses :: any).Music.Volume).toBe(0.65)
		end)

		it("drops a volume that equals what the parent sets", function()
			local definition = mobile()
			edit.setVolume(definition, "Music", 0.8)

			local changes = expectRoundTrip(definition, { base() })

			expect((changes.Buses :: any).Music.Volume).toBe(nil)
		end)

		it("keeps a volume the parent doesn't set, even at the default", function()
			local snapshot: Definition = { Name = "Paused" }
			edit.setVolume(snapshot, "Main", 1)
			edit.setVolume(snapshot, "SFX", 1)

			local changes = expectRoundTrip(snapshot, {})

			expect((changes.Main :: any).Volume).toBe(1)
			expect((changes.Buses :: any).SFX.Volume).toBe(1)
		end)

		it("ignores a difference smaller than a slider's rounding", function()
			local definition = mobile()
			edit.setVolume(definition, "Music", 0.8 + 1e-9)

			local changes = changesOf(definition, { base() })

			expect((changes.Buses :: any).Music.Volume).toBe(nil)
		end)
	end)

	describe("insert properties", function()
		it("adds an override entry for an inherited insert", function()
			local definition: Definition = { Name = "Mobile", Extends = "Base" }
			edit.setInsertProp(definition, "Main", "Glue", "Ratio", 4)

			expect((definition.Main :: any).Inserts).toEqual({ { Id = "Glue", Props = { Ratio = 4 } } })

			local changes = expectRoundTrip(definition, { base() })
			expect((changes.Main :: any).Inserts).toEqual({ { Id = "Glue", Props = { Ratio = 4 } } })
		end)

		it("changes the preset's own entry, and drops props that equal the parent's", function()
			local definition = mobile()
			edit.setInsertProp(definition, "Music", "Tone", "LowGain", 0)
			edit.setInsertProp(definition, "Music", "Tone", "HighGain", 3)

			expect((definition.Buses :: any).Music.Inserts).toEqual({
				{ Id = "Tone", Props = { LowGain = 0, HighGain = 3 } },
			})

			local changes = expectRoundTrip(definition, { base() })
			expect((changes.Buses :: any).Music.Inserts).toEqual({ { Id = "Tone", Props = { HighGain = 3 } } })
		end)

		it("puts Bypass on the entry, not in Props", function()
			local definition: Definition = { Name = "Mobile", Extends = "Base" }
			edit.setInsertProp(definition, "Main", "Ceiling", "Bypass", true)

			local changes = expectRoundTrip(definition, { base() })

			expect((changes.Main :: any).Inserts).toEqual({ { Id = "Ceiling", Bypass = true } })
		end)
	end)

	describe("adding and removing inserts", function()
		it("adds an insert after another, and diffs it as a new entry", function()
			local definition = mobile()
			edit.addInsert(definition, "Main", "Presence", EQ, "Glue")
			edit.setInsertProp(definition, "Main", "Presence", "MidGain", 3)

			local changes = expectRoundTrip(definition, { base() })

			expect((changes.Main :: any).Inserts).toEqual({
				{ Id = "Presence", Effect = EQ, Props = { MidGain = 3 }, After = "Glue" },
			})
		end)

		it("errors when the preset already has the insert", function()
			local definition = base()

			expect(function()
				edit.addInsert(definition, "Main", "Glue", COMPRESSOR)
			end).toThrow("already has insert 'Glue'")
		end)

		it("removes an inherited insert with a Remove entry, replacing the overrides", function()
			local definition = mobile()
			edit.removeInsert(definition, "Music", "Tone")

			expect((definition.Buses :: any).Music.Inserts).toEqual({ { Id = "Tone", Remove = true } })

			local changes = expectRoundTrip(definition, { base() })
			expect((changes.Buses :: any).Music.Inserts).toEqual({ { Id = "Tone", Remove = true } })
		end)

		it("removes an insert the preset added, moving entries placed after it", function()
			local definition = base()
			edit.addInsert(definition, "Main", "Presence", EQ, "Glue")
			edit.addInsert(definition, "Main", "Air", EQ, "Presence")
			edit.removeInsert(definition, "Main", "Presence")

			local entries = (definition.Main :: any).Inserts
			expect(entries[3]).toEqual({ Id = "Air", Effect = EQ, After = "Glue" })
			expect(#entries).toBe(3)

			expectRoundTrip(definition, {})
		end)

		it("diffs an insert removed and added back as Remove, then a new entry", function()
			local definition = mobile()
			edit.removeInsert(definition, "Main", "Glue")
			edit.addInsert(definition, "Main", "Glue", COMPRESSOR)

			local changes = expectRoundTrip(definition, { base() })

			expect((changes.Main :: any).Inserts).toEqual({
				{ Id = "Glue", Remove = true } :: any,
				{ Id = "Glue", Effect = COMPRESSOR, After = "Ceiling" },
			})
		end)

		it("errors when setting a prop on an insert the preset removed", function()
			local definition = mobile()
			edit.removeInsert(definition, "Music", "Tone")

			expect(function()
				edit.setInsertProp(definition, "Music", "Tone", "LowGain", 1)
			end).toThrow("is removed by preset 'Mobile'")
		end)
	end)

	describe("transitions", function()
		it("diffs layer and bus transitions against the parent", function()
			local definition = mobile()
			edit.setTransition(definition, nil, "Time", 0.5)
			edit.setTransition(definition, nil, "EasingStyle", Enum.EasingStyle.Quad)
			edit.setTransition(definition, "Music", "Time", 2)

			local changes = expectRoundTrip(definition, { base() })

			expect(changes.Transition).toEqual({ EasingStyle = Enum.EasingStyle.Quad })
			expect((changes.Buses :: any).Music.Transition).toEqual({ Time = 2 })
		end)

		it("errors on an unknown field", function()
			expect(function()
				edit.setTransition(mobile(), nil, "Speed", 1)
			end).toThrow("Unknown transition field 'Speed'")
		end)
	end)

	it("returns no changes for an untouched preset whose values all come from the parent", function()
		local definition: Definition = { Name = "Mobile", Extends = "Base" }

		local changes = changesOf(definition, { base() })

		expect(changes).toEqual({})
	end)

	describe("isHeld", function()
		local layers = { "Base", "Mobile", "Headphones", "Base", "Paused" }

		it("holds a value set after the target's last place", function()
			expect(edit.isHeld(layers, "Mobile", "Headphones")).toBe(true)
			expect(edit.isHeld(layers, "Headphones", "Paused")).toBe(true)
		end)

		it("doesn't hold a value set before it, by the target, or by nobody", function()
			expect(edit.isHeld(layers, "Headphones", "Mobile")).toBe(false)
			expect(edit.isHeld(layers, "Mobile", "Mobile")).toBe(false)
			expect(edit.isHeld(layers, "Mobile", nil)).toBe(false)
		end)

		it("uses the target's last place when it's merged twice", function()
			-- Base is merged again under Paused, so its edits land after Headphones
			expect(edit.isHeld(layers, "Base", "Headphones")).toBe(false)
			expect(edit.isHeld(layers, "Base", "Paused")).toBe(true)
		end)
	end)
end)
