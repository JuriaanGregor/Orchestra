--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local serialize = require(script.Parent.serialize)

local function lines(...: string): string
	return table.concat({ ... }, "\n") .. "\n"
end

local function contains(source: string, text: string): boolean
	return string.find(source, text, 1, true) ~= nil
end

describe("serialize", function()
	describe("definition", function()
		it("writes a preset without effects: no requires, a blank line before the description", function()
			local source = serialize.definition({
				Name = "Console",
				Extends = "Base",
				Main = { Inserts = { { Id = "Glue", Props = { Ratio = 1.5 } } } },
			}, {
				ModuleName = "Console",
				Header = { "-- Demo preset." },
				Description = { "-- TV speakers" },
			})

			expect(source).toBe(
				lines(
					"--!nonstrict",
					"-- Demo preset.",
					"",
					"-- TV speakers",
					"return {",
					'\tExtends = "Base",',
					"\tMain = {",
					'\t\tInserts = { { Id = "Glue", Props = { Ratio = 1.5 } } },',
					"\t},",
					"}"
				)
			)
		end)

		it("writes the requires when an insert names an effect, and only the lists it uses", function()
			local source = serialize.definition({
				Name = "Mobile",
				Extends = "Base",
				Main = {
					Inserts = {
						{ Id = "Glue", Props = { Ratio = 6 } } :: any,
						{ Id = "Presence", Effect = "Equalizer", After = "Glue", Props = { MidGain = 3 } },
					},
				},
			}, { ModuleName = "Mobile" })

			expect(source).toBe(
				lines(
					"--!nonstrict",
					'local ReplicatedStorage = game:GetService("ReplicatedStorage")',
					"",
					"local Enums = require(ReplicatedStorage.Packages.Orchestra).Enums",
					"local Effect = Enums.Effect",
					"",
					"return {",
					'\tExtends = "Base",',
					"\tMain = {",
					"\t\tInserts = {",
					'\t\t\t{ Id = "Glue", Props = { Ratio = 6 } },',
					'\t\t\t{ Id = "Presence", Effect = Effect.Equalizer, After = "Glue", Props = { MidGain = 3 } },',
					"\t\t},",
					"\t},",
					"}"
				)
			)
		end)

		it("breaks a line that would pass 120 columns, and declares Effect and Transform together", function()
			local source = serialize.definition({
				Name = "Base",
				Transition = { Time = 0.5 },
				Buses = {
					Music = {
						Volume = 1,
						Inserts = {
							{
								Id = "Tone",
								Effect = "Equalizer",
								Props = { LowGain = 0, MidGain = 0, HighGain = 0 },
							},
						},
					},
				},
				Main = { Inserts = { { Id = "Ceiling", Effect = "Limiter" } } },
			}, { ModuleName = "Base" })

			expect(source).toBe(
				lines(
					"--!nonstrict",
					'local ReplicatedStorage = game:GetService("ReplicatedStorage")',
					"",
					"local Enums = require(ReplicatedStorage.Packages.Orchestra).Enums",
					"local Effect, Transform = Enums.Effect, Enums.Transform",
					"",
					"return {",
					"\tTransition = { Time = 0.5 },",
					"\tBuses = {",
					"\t\tMusic = {",
					"\t\t\tVolume = 1,",
					"\t\t\tInserts = {",
					'\t\t\t\t{ Id = "Tone", Effect = Effect.Equalizer, Props = { HighGain = 0, LowGain = 0, MidGain = 0 } },',
					"\t\t\t},",
					"\t\t},",
					"\t},",
					"\tMain = {",
					'\t\tInserts = { { Id = "Ceiling", Effect = Transform.Limiter } },',
					"\t},",
					"}"
				)
			)
		end)

		it("writes the header straight above return when there's no description", function()
			local source = serialize.definition(
				{ Name = "Headphones", Main = { Inserts = { { Id = "Glue", Bypass = true } } } },
				{ ModuleName = "Headphones", Header = { "-- Demo output profile." } }
			)

			expect(source).toBe(
				lines(
					"--!nonstrict",
					"-- Demo output profile.",
					"return {",
					"\tMain = {",
					'\t\tInserts = { { Id = "Glue", Bypass = true } },',
					"\t},",
					"}"
				)
			)
		end)

		it("keeps Name only when it differs from the module, and writes Device", function()
			local preset = { Name = "Mobile Loud", Device = "Mobile", Extends = "Mobile" }

			expect(serialize.definition(preset, { ModuleName = "Mobile Loud" })).toBe(
				lines("--!nonstrict", "return {", '\tDevice = "Mobile",', '\tExtends = "Mobile",', "}")
			)

			expect(serialize.definition(preset, { ModuleName = "Loud" })).toBe(
				lines(
					"--!nonstrict",
					"return {",
					'\tName = "Mobile Loud",',
					'\tDevice = "Mobile",',
					'\tExtends = "Mobile",',
					"}"
				)
			)
		end)

		it("writes buses sorted, one per line, with transitions in field order", function()
			local source = serialize.definition({
				Name = "PauseMenu",
				Transition = { EasingStyle = Enum.EasingStyle.Quad, Time = 0.2 },
				Buses = {
					SFX = { Volume = 0 },
					Music = { Volume = 0.3, Transition = { Time = 2 } },
				},
			}, { ModuleName = "PauseMenu" })

			expect(source).toBe(
				lines(
					"--!nonstrict",
					"return {",
					"\tTransition = { Time = 0.2, EasingStyle = Enum.EasingStyle.Quad },",
					"\tBuses = {",
					"\t\tMusic = { Volume = 0.3, Transition = { Time = 2 } },",
					"\t\tSFX = { Volume = 0 },",
					"\t},",
					"}"
				)
			)
		end)

		it("rounds numbers to 3 decimals and drops trailing zeros", function()
			local source = serialize.definition({
				Name = "Snap",
				Buses = {
					Music = { Volume = 0.6499999761581421 },
					SFX = { Volume = 1.0004 },
					UI = { Volume = -0.0001 },
				},
			}, { ModuleName = "Snap" })

			expect(contains(source, "Music = { Volume = 0.65 }")).toBe(true)
			expect(contains(source, "SFX = { Volume = 1 }")).toBe(true)
			expect(contains(source, "UI = { Volume = 0 }")).toBe(true)
		end)

		it("brackets keys that aren't identifiers, and escapes strings", function()
			local source = serialize.definition({
				Name = 'Say "hi"\n',
				Buses = { ["Footsteps 2"] = { Volume = 1 }, ["end"] = { Volume = 1 } },
			}, { ModuleName = "Other" })

			expect(contains(source, '\tName = "Say \\"hi\\"\\n",')).toBe(true)
			expect(contains(source, '\t\t["Footsteps 2"] = { Volume = 1 },')).toBe(true)
			expect(contains(source, '\t\t["end"] = { Volume = 1 },')).toBe(true)
		end)

		it("writes Roblox values in props", function()
			local source = serialize.definition({
				Name = "Odd",
				Main = {
					Inserts = {
						{
							Id = "Tone",
							Props = { MidRange = NumberRange.new(400, 4000), Shape = Enum.EasingStyle.Sine },
						},
					},
				},
			}, { ModuleName = "Odd" })

			expect(contains(source, "MidRange = NumberRange.new(400, 4000)")).toBe(true)
			expect(contains(source, "Shape = Enum.EasingStyle.Sine")).toBe(true)
		end)

		it("requires Orchestra from the path it's given", function()
			local source = serialize.definition(
				{ Name = "Base", Main = { Inserts = { { Id = "Ceiling", Effect = "Limiter" } } } },
				{
					ModuleName = "Base",
					Orchestra = { Service = "ServerStorage", Path = { "My Packages", "Orchestra" } },
				}
			)

			expect(contains(source, 'local ServerStorage = game:GetService("ServerStorage")')).toBe(true)
			expect(contains(source, 'require(ServerStorage["My Packages"].Orchestra).Enums')).toBe(true)
		end)

		it("keeps the directives it's given", function()
			local source = serialize.definition(
				{ Name = "Base" },
				{ ModuleName = "Base", Directives = { "--!strict" } }
			)

			expect(source).toBe(lines("--!strict", "return {}"))
		end)

		it("errors on an unknown effect, or a value it can't write", function()
			expect(function()
				serialize.definition({ Name = "X", Main = { Inserts = { { Id = "A", Effect = "Phaser" } } } })
			end).toThrow("unknown effect or transform 'Phaser'")

			expect(function()
				serialize.definition({
					Name = "X",
					Main = { Inserts = { { Id = "A", Props = { Size = UDim2.new() } } } },
				})
			end).toThrow("Can't write a UDim2 value")
		end)
	end)

	describe("analyze", function()
		it("reads the directives, header and description of a demo preset, and calls it plain", function()
			local analysis = serialize.analyze(
				lines(
					"--!nonstrict",
					"-- Demo preset.",
					'local ReplicatedStorage = game:GetService("ReplicatedStorage")',
					"",
					"local Enums = require(ReplicatedStorage.Packages.Orchestra).Enums",
					"local Effect, Transform = Enums.Effect, Enums.Transform",
					"",
					"-- The full mix",
					"-- with two lines",
					"return {",
					'\tExtends = "Base",',
					"}"
				)
			)

			expect(analysis).toEqual({
				Directives = { "--!nonstrict" },
				Header = { "-- Demo preset." },
				Description = { "-- The full mix", "-- with two lines" },
				Plain = true,
			})
		end)

		it("doesn't take the header for a description when it sits right above return", function()
			local analysis = serialize.analyze(lines("--!nonstrict", "-- Output profile.", "return {}"))

			expect(analysis.Header).toEqual({ "-- Output profile." })
			expect(analysis.Description).toEqual({})
			expect(analysis.Plain).toBe(true)
		end)

		it("keeps a block comment header whole", function()
			local analysis = serialize.analyze(lines("--[[", "\tNotes", "]]", "return {}"))

			expect(analysis.Header).toEqual({ "--[[", "\tNotes", "]]" })
			expect(analysis.Plain).toBe(true)
		end)

		it("calls a module with its own code not plain", function()
			local withHelper =
				serialize.analyze(lines("local function gain(db) return 10 ^ (db / 20) end", "return {}"))
			local afterReturn = serialize.analyze(lines("return {", "}", "local x = 1"))
			local computed = serialize.analyze(lines("return makePreset()"))
			local noReturn = serialize.analyze(lines("-- nothing"))

			expect(withHelper.Plain).toBe(false)
			expect(afterReturn.Plain).toBe(false)
			expect(computed.Plain).toBe(false)
			expect(noReturn.Plain).toBe(false)
		end)

		it("reads a module it wrote back the same", function()
			local options = {
				ModuleName = "Mobile",
				Header = { "-- Demo preset." },
				Description = { "-- Small speakers" },
			}
			local source = serialize.definition({
				Name = "Mobile",
				Extends = "Base",
				Main = { Inserts = { { Id = "Presence", Effect = "Equalizer" } } },
			}, options)

			local analysis = serialize.analyze(source)

			expect(analysis.Header).toEqual(options.Header)
			expect(analysis.Description).toEqual(options.Description)
			expect(analysis.Plain).toBe(true)
		end)
	end)
end)
