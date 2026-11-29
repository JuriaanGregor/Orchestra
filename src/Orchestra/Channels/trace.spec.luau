--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

local trace = require(script.Parent.trace)

local root: Folder
local inserts: { [string]: Instance }

local function make(className: string, name: string): any
	local instance = Instance.new(className :: any)
	instance.Name = name
	instance.Parent = root
	return instance
end

local function wire(from: Instance, to: Instance)
	local w = Instance.new("Wire")
	w.SourceInstance = from
	w.TargetInstance = to
	w.Parent = root
end

beforeEach(function()
	-- In the world, so GetConnectedWires reports the wires
	root = Instance.new("Folder")
	root.Name = "TraceSpec"
	root.Parent = workspace
	inserts = { SFX = make("AudioFader", "Inserts:SFX"), UI = make("AudioFader", "Inserts:UI") }
end)

afterEach(function()
	root:Destroy()
end)

describe("trace.busOf", function()
	it("finds the bus through an emitter's interaction group, past effects (3D)", function()
		local player = make("AudioPlayer", "Steps")
		local eq = make("AudioEqualizer", "Tone")
		local emitter = make("AudioEmitter", "Emitter")
		emitter.AudioInteractionGroup = "SFX"
		wire(player, eq)
		wire(eq, emitter)
		expect({ trace.busOf(player, inserts) }).toEqual({ "SFX", "3D" })
	end)

	it("finds a bus wired straight into its inserts (2D)", function()
		local player = make("AudioPlayer", "Click")
		wire(player, inserts.UI)
		expect({ trace.busOf(player, inserts) }).toEqual({ "UI", "2D" })
	end)

	it("prefers 3D when a stream reaches a bus both ways", function()
		local player = make("AudioPlayer", "Both")
		local emitter = make("AudioEmitter", "Emitter")
		emitter.AudioInteractionGroup = "SFX"
		wire(player, inserts.UI)
		wire(player, emitter)
		expect({ trace.busOf(player, inserts) }).toEqual({ "SFX", "3D" })
	end)

	it("finds nothing before the stream is wired, or for a group that isn't a bus", function()
		local loose = make("AudioPlayer", "Loose")
		expect({ trace.busOf(loose, inserts) }).toEqual({})

		local player = make("AudioPlayer", "Elsewhere")
		local emitter = make("AudioEmitter", "Emitter")
		emitter.AudioInteractionGroup = "NotABus"
		wire(player, emitter)
		expect({ trace.busOf(player, inserts) }).toEqual({})
	end)
end)

describe("trace.rootsOf", function()
	it("walks back to the streams, past a splitter, once each", function()
		local player = make("AudioPlayer", "Theme")
		local split = make("AudioChannelSplitter", "Split")
		local emitter = make("AudioEmitter", "Emitter")
		wire(player, split)
		local w = Instance.new("Wire")
		w.SourceInstance = split
		w.SourceName = "Left"
		w.TargetInstance = emitter
		w.Parent = root
		expect(trace.rootsOf(emitter)).toEqual({ player })
	end)
end)
