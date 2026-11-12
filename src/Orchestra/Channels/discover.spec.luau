--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local discover = require(script.Parent.discover)

local function wire(from: Instance, to: Instance, parent: Instance, sourceName: string?)
	local w = Instance.new("Wire")
	w.SourceInstance = from
	w.TargetInstance = to
	if sourceName then
		w.SourceName = sourceName
	end
	w.Parent = parent
	return w
end

local function make(className: string, name: string, parent: Instance): any
	local instance = Instance.new(className :: any)
	instance.Name = name
	instance.Parent = parent
	return instance
end

-- A small scene: the demo's shape (player → EQ → splitter → two emitters) and a few more
local function scene()
	local root = Instance.new("Folder")
	root.Name = "DiscoverSpec"
	root.Parent = workspace

	local speaker = make("Part", "Speaker", root)
	local player = make("AudioPlayer", "Theme", speaker)
	local eq = make("AudioEqualizer", "Tone", speaker)
	local splitter = make("AudioChannelSplitter", "Split", speaker)
	local left = make("AudioEmitter", "Left", speaker)
	local right = make("AudioEmitter", "Right", speaker)
	left.AudioInteractionGroup = "Music"
	right.AudioInteractionGroup = "Music"
	wire(player, eq, speaker)
	wire(eq, splitter, speaker)
	wire(splitter, left, speaker, "Left")
	wire(splitter, right, speaker, "Right")

	-- A source on another bus, and one on no bus
	local door = make("Part", "Door", root)
	local creak = make("AudioPlayer", "AudioPlayer", door)
	local doorEmitter = make("AudioEmitter", "Emitter", door)
	doorEmitter.AudioInteractionGroup = "SFX"
	wire(creak, doorEmitter, door)
	local lonely = make("AudioPlayer", "Lonely", root)
	local lonelyEmitter = make("AudioEmitter", "LonelyEmitter", root)
	wire(lonely, lonelyEmitter, root)

	-- 2D: a stinger wired straight into the Music inserts, next to the bus listener
	local inserts = make("AudioFader", "Inserts:Music.In", root)
	local listener = make("AudioListener", "Listener:Music", root)
	local stinger = make("AudioPlayer", "Stinger", root)
	wire(listener, inserts, root)
	wire(stinger, inserts, root)

	return root, inserts, listener
end

describe("discover", function()
	it("finds each stream once, however many emitters it reaches", function()
		local root, inserts, listener = scene()

		local sources = discover("Music", root, inserts, listener)

		local names = {}
		for _, source in sources do
			table.insert(names, source.Name .. ":" .. source.Space .. ":" .. #source.Emitters)
		end
		expect(names).toEqual({ "Stinger:2D:0", "Theme:3D:2" })

		root:Destroy()
	end)

	it(
		"only finds sources on the bus asked for, named after their parent when the stream has a default name",
		function()
			local root = scene()

			local sources = discover("SFX", root)

			expect(#sources).toBe(1)
			expect(sources[1].Name).toBe("Door")
			expect(sources[1].Kind).toBe("Player")

			root:Destroy()
		end
	)

	it("stops at listeners and doesn't loop on a cycle", function()
		local root = Instance.new("Folder")
		root.Parent = workspace
		local a = make("AudioFader", "A", root)
		local b = make("AudioFader", "B", root)
		local emitter = make("AudioEmitter", "E", root)
		emitter.AudioInteractionGroup = "UI"
		wire(a, b, root)
		wire(b, a, root)
		wire(b, emitter, root)

		expect(discover("UI", root)).toEqual({})

		root:Destroy()
	end)
end)
