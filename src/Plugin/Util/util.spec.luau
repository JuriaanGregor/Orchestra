--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local paths = require(script.Parent.paths)
local hash = require(script.Parent.hash)
local changes = require(script.Parent.changes)

describe("paths", function()
	it("maps per-player clones back to their Starter containers", function()
		expect(paths.toEdit({ "Players", "Ana", "PlayerScripts", "Client", "Presets", "Mobile" }, "Ana")).toEqual({
			"StarterPlayer",
			"StarterPlayerScripts",
			"Client",
			"Presets",
			"Mobile",
		})
		expect(paths.toEdit({ "Players", "Ana", "PlayerGui", "Presets", "Base" }, "Ana")).toEqual({
			"StarterGui",
			"Presets",
			"Base",
		})
		expect(paths.toEdit({ "Workspace", "Ana", "Presets", "Base" }, "Ana")).toEqual({
			"StarterPlayer",
			"StarterCharacterScripts",
			"Presets",
			"Base",
		})
	end)

	it("leaves shared containers, and other players, alone", function()
		expect(paths.toEdit({ "ReplicatedStorage", "Presets", "Base" }, "Ana")).toEqual({
			"ReplicatedStorage",
			"Presets",
			"Base",
		})
		expect(paths.toEdit({ "Workspace", "Speaker", "Base" }, "Ana")).toEqual({ "Workspace", "Speaker", "Base" })
	end)

	it("finds an instance by its path, and builds the path back", function()
		local root = Instance.new("Folder")
		local folder = Instance.new("Folder")
		folder.Name = "My.Presets"
		folder.Parent = root
		local module = Instance.new("ModuleScript")
		module.Name = "Base"
		module.Parent = folder

		expect(paths.find({ "My.Presets", "Base" }, root)).toBe(module)
		expect(paths.find({ "My.Presets", "Nope" }, root)).toBe(nil)
		expect(paths.pathOf(module, root)).toEqual({ "My.Presets", "Base" })
		expect(paths.pathOf(root, folder)).toBe(nil)

		root:Destroy()
	end)
end)

describe("hash", function()
	it("matches FNV-1a test vectors", function()
		expect(hash("")).toBe("811c9dc5")
		expect(hash("a")).toBe("e40c292c")
		expect(hash("foobar")).toBe("bf9cf968")
	end)

	it("changes when one character does", function()
		expect(hash("return { Volume = 0.8 }")).never.toBe(hash("return { Volume = 0.7 }"))
	end)
end)

describe("changes", function()
	it("lists changed, added and removed values, in definition order", function()
		local before = {
			Name = "Mobile",
			Extends = "Base",
			Buses = { Music = { Volume = 0.8, Inserts = { { Id = "Tone", Props = { LowGain = -12 } } } } },
			Main = { Inserts = { { Id = "Glue", Props = { Ratio = 6 } } } },
		}
		local after = {
			Name = "Mobile",
			Extends = "Base",
			Transition = { EasingStyle = Enum.EasingStyle.Quad },
			Buses = {
				Music = {
					Volume = 0.65,
					Transition = { Time = 2 },
					Inserts = { { Id = "Tone", Props = { LowGain = -12, HighGain = 2 } } },
				},
			},
			Main = { Inserts = { { Id = "Air", Effect = "Equalizer", After = "Glue" } } },
		}

		expect(changes.compare(before, after)).toEqual({
			{ Path = { "Transition", "EasingStyle" }, After = "Quad" } :: any,
			{ Path = { "Music", "Volume" }, Before = "0.8 (−1.9 dB)", After = "0.65 (−3.7 dB)" },
			{ Path = { "Music", "Transition", "Time" }, After = "2" },
			{ Path = { "Music", "Tone", "HighGain" }, After = "2" },
			{ Path = { "Main", "Air", "Effect" }, After = "Equalizer" },
			{ Path = { "Main", "Air", "After" }, After = "Glue" },
			{ Path = { "Main", "Glue", "Ratio" }, Before = "6" },
		})
	end)

	it("lists sources by their source ID, after the buses and Main", function()
		local before = {
			Name = "Desktop",
			Sources = { ["Torch-BDFHW"] = { Volume = 1 } },
		}
		local after = {
			Name = "Desktop",
			Main = { Volume = 0.9 },
			Sources = {
				["Torch-BDFHW"] = { Name = "Torches", Volume = 0.5 },
				["Footsteps-KAFMR"] = { Inserts = { { Id = "Tone", Effect = "Equalizer", Props = { LowGain = -4 } } } },
			},
		}

		expect(changes.compare(before, after)).toEqual({
			{ Path = { "Main", "Volume" }, After = "0.9 (−0.9 dB)" } :: any,
			{ Path = { "Footsteps-KAFMR", "Tone", "Effect" }, After = "Equalizer" },
			{ Path = { "Footsteps-KAFMR", "Tone", "LowGain" }, After = "-4" },
			{ Path = { "Torch-BDFHW", "Name" }, After = "Torches" },
			{ Path = { "Torch-BDFHW", "Volume" }, Before = "1 (0.0 dB)", After = "0.5 (−6.0 dB)" },
		})
	end)

	it("lists every value of a new module", function()
		expect(changes.compare(nil, { Name = "Paused", Buses = { SFX = { Volume = 0 } } })).toEqual({
			{ Path = { "SFX", "Volume" }, After = "0 (−∞ dB)" },
		})
	end)

	it("numbers an Id that's removed and added back", function()
		local rows = changes.compare(nil, {
			Name = "X",
			Main = { Inserts = { { Id = "Glue", Remove = true } :: any, { Id = "Glue", Effect = "Compressor" } } },
		})

		expect(rows).toEqual({
			{ Path = { "Main", "Glue" }, After = "removed" } :: any,
			{ Path = { "Main", "Glue #2", "Effect" }, After = "Compressor" },
		})
	end)

	it("shows volumes in dB, with unity as 0", function()
		expect(changes.volume(1)).toBe("1 (0.0 dB)")
		expect(changes.volume(2)).toBe("2 (+6.0 dB)")
	end)
end)
