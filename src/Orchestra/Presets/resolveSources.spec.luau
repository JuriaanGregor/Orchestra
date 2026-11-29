--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local resolve = require(script.Parent.resolve)

type Definition = resolve.Definition

local BUSES = { "SFX", "Music" }
local EQ = { Name = "Equalizer" }

local FOOTSTEPS = "Footsteps-KAFMR"
local ZOMBIE = "Zombie-BCDEF"

local function registry(definitions: { Definition }): { [string]: Definition }
	local result = {}
	for _, definition in definitions do
		result[definition.Name] = definition
	end
	return result
end

describe("resolve: sources", function()
	it("has no sources when no layer mentions one", function()
		local resolved = resolve(registry({ { Name = "Base", Buses = { SFX = { Volume = 0.5 } } } }), { "Base" }, BUSES)
		expect(resolved.Sources).toEqual({})
	end)

	it("adds every source a layer mentions, with defaults for what it leaves out", function()
		local resolved = resolve(
			registry({
				{
					Name = "Base",
					Sources = {
						[FOOTSTEPS] = { Name = "Footsteps", Volume = 0.8 } :: resolve.Gain,
						[ZOMBIE] = {} :: resolve.Gain,
					},
				},
			}),
			{ "Base" },
			BUSES
		)

		local footsteps = resolved.Sources[FOOTSTEPS]
		expect(footsteps.Name).toBe("Footsteps")
		expect(footsteps.Volume).toBe(0.8)
		expect(footsteps.Sources.Volume).toBe("Base")
		expect(footsteps.Sources.Name).toBe("Base")
		expect(footsteps.Inserts).toEqual({})

		local zombie = resolved.Sources[ZOMBIE]
		expect(zombie.Name).toBeNil()
		expect(zombie.Volume).toBe(1)
		expect(zombie.Sources.Volume).toBeNil()
	end)

	it("layers sources like buses: later layers win, inserts merge by Id", function()
		local resolved = resolve(
			registry({
				{
					Name = "Base",
					Sources = {
						[FOOTSTEPS] = {
							Name = "Footsteps",
							Volume = 0.8,
							Inserts = { { Id = "Tone", Effect = EQ, Props = { LowGain = -4 } } },
						},
					},
				},
				{
					Name = "Mobile",
					Extends = "Base",
					Sources = {
						[FOOTSTEPS] = {
							Name = "Steps",
							Volume = 0.6,
							Inserts = { { Id = "Tone", Props = { LowGain = -8 }, Bypass = true } },
						},
					},
				},
			}),
			{ "Mobile" },
			BUSES
		)

		local footsteps = resolved.Sources[FOOTSTEPS]
		expect(footsteps.Name).toBe("Steps")
		expect(footsteps.Sources.Name).toBe("Mobile")
		expect(footsteps.Volume).toBe(0.6)
		expect(#footsteps.Inserts).toBe(1)
		expect(footsteps.Inserts[1].Props).toEqual({ LowGain = -8, Bypass = true })
		expect(footsteps.Inserts[1].AddedBy).toBe("Base")
		expect(footsteps.Inserts[1].Sources.LowGain).toBe("Mobile")
	end)

	it("resolves a source's transition like a bus's: its own, then the layer's, then the global default", function()
		local resolved = resolve(
			registry({
				{
					Name = "Base",
					Transition = { Time = 2 },
					Sources = {
						[FOOTSTEPS] = { Transition = { EasingStyle = Enum.EasingStyle.Quad } } :: resolve.Gain,
						[ZOMBIE] = { Transition = { Time = 0.1 } } :: resolve.Gain,
					},
				},
			}),
			{ "Base" },
			BUSES,
			{ Transition = { EasingDirection = Enum.EasingDirection.In } }
		)

		local footsteps = resolved.Sources[FOOTSTEPS]
		expect(footsteps.Transition.Time).toBe(2)
		expect(footsteps.Transition.EasingStyle).toBe(Enum.EasingStyle.Quad)
		expect(footsteps.Transition.EasingDirection).toBe(Enum.EasingDirection.In)
		expect(footsteps.Sources.Transition.Time).toEqual({ Level = "Layer", Preset = "Base" })
		expect(footsteps.Sources.Transition.EasingStyle).toEqual({ Level = "Bus", Preset = "Base" })
		expect(resolved.Sources[ZOMBIE].Transition.Time).toBe(0.1)
	end)

	it("names the source in insert errors", function()
		expect(function()
			resolve(
				registry({ { Name = "Base", Sources = { [FOOTSTEPS] = { Inserts = { { Id = "Tone" } } } } } }),
				{ "Base" },
				BUSES
			)
		end).toThrow("Preset 'Base', source 'Footsteps-KAFMR': adds insert 'Tone' without an Effect")
	end)

	it("leaves buses and Main alone", function()
		local resolved =
			resolve(registry({ { Name = "Base", Sources = { [FOOTSTEPS] = { Volume = 0.2 } } } }), { "Base" }, BUSES)
		expect(resolved.Buses.SFX.Volume).toBe(1)
		expect(resolved.Main.Volume).toBe(1)
	end)
end)
