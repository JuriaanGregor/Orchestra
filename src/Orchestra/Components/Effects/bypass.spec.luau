--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach

local bypass = require(script.Parent.bypass)

-- Every effect class the components wrap
local EFFECT_CLASSES = {
	"AudioChorus",
	"AudioCompressor",
	"AudioDistortion",
	"AudioEcho",
	"AudioEqualizer",
	"AudioFlanger",
	"AudioPitchShifter",
	"AudioReverb",
	"AudioTremolo",
}

-- A minimal effect component around a real instance, with the mixin applied as the effect classes do
local Effect = {}
Effect.__index = Effect
bypass.mixin(Effect)

local folder: Folder? = nil
local function component(className: string): any
	if not folder then
		folder = Instance.new("Folder")
	end
	local instance = Instance.new(className :: any)
	instance.Parent = folder
	return setmetatable({ Instance = instance }, Effect)
end

afterEach(function()
	if folder then
		folder:Destroy()
		folder = nil
	end
end)

describe("Effect bypass", function()
	it("bypasses every effect class and puts it back in", function()
		for _, className in EFFECT_CLASSES do
			local effect = component(className)
			expect(effect:IsBypassed()).toBe(false)

			effect:SetBypass(true)
			expect(effect.Instance.Bypass).toBe(true)
			expect(effect:IsBypassed()).toBe(true)

			effect:SetBypass(false)
			expect(effect.Instance.Bypass).toBe(false)
		end
	end)

	it("keeps the effect's settings and wires while bypassed", function()
		local eq = component("AudioEqualizer")
		eq.Instance.LowGain = -6
		local fader = Instance.new("AudioFader")
		fader.Parent = eq.Instance.Parent
		local wire = Instance.new("Wire")
		wire.SourceInstance = eq.Instance
		wire.TargetInstance = fader
		wire.Parent = fader

		eq:SetBypass(true)
		eq:SetBypass(false)

		expect(eq.Instance.LowGain).toBe(-6)
		expect(wire.Parent).toBe(fader)
		expect(wire.SourceInstance).toBe(eq.Instance)
		expect(wire.TargetInstance).toBe(fader)
	end)

	it("reads a Bypass set on the instance", function()
		local reverb = component("AudioReverb")
		reverb.Instance.Bypass = true
		expect(reverb:IsBypassed()).toBe(true)
	end)

	it("refuses a value that isn't a boolean", function()
		local echo = component("AudioEcho")
		expect(function()
			echo:SetBypass("yes" :: any)
		end).toThrow()
		expect(echo:IsBypassed()).toBe(false)
	end)
end)
