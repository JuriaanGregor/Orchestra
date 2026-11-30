--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect, afterEach = JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.afterEach

local tagging = require(script.Parent.tagging)
local paths = require(script.Parent.paths)

describe("tagging", function()
	it("knows what can carry a source ID", function()
		expect(tagging.isTaggable("AudioPlayer")).toBe(true)
		expect(tagging.isTaggable("AudioEmitter")).toBe(true)
		expect(tagging.isTaggable("AudioFader")).toBe(false)
		expect(tagging.isTaggable("Sound")).toBe(false)
	end)

	it("names a sound after its parent while it has the default name", function()
		expect(tagging.displayName("AudioPlayer", "AudioPlayer", "Torch")).toBe("Torch")
		expect(tagging.displayName("Crackle", "AudioPlayer", "Torch")).toBe("Crackle")
		expect(tagging.displayName("AudioPlayer", "AudioPlayer", nil)).toBe("AudioPlayer")
	end)

	it("names a group after its first sound, without the number", function()
		expect(tagging.groupName("Lantern2", 3)).toBe("Lantern")
		expect(tagging.groupName("Torch_04", 2)).toBe("Torch")
		expect(tagging.groupName("Lantern2", 1)).toBe("Lantern2")
		expect(tagging.groupName("Door", 2)).toBe("Door")
		expect(tagging.groupName("42", 2)).toBe("42")
	end)

	it("finds the streams that play a different sound from the rest", function()
		local mixed, odd = tagging.oddOnes({ "rbxassetid://1", "rbxassetid://1", "rbxassetid://2" })
		expect(mixed).toBe(true)
		expect(odd).toEqual({ false, false, true })

		-- A tie: the first stream's sound counts as the source's
		local _, tie = tagging.oddOnes({ "a", "b" })
		expect(tie).toEqual({ false, true })

		local same, none = tagging.oddOnes({ "a", "a" })
		expect(same).toBe(false)
		expect(none).toEqual({ false, false })
	end)

	it("writes the line to add for a sound the game creates", function()
		expect(tagging.codeLine("Torch-BDFHW", "AudioPlayer")).toBe('Orchestra.Sources:Tag(player, "Torch-BDFHW")')
		expect(tagging.codeLine("Voice-KMNPR", "AudioTextToSpeech")).toBe(
			'Orchestra.Sources:Tag(textToSpeech, "Voice-KMNPR")'
		)
		expect(tagging.codeLine("Door-BCDEF", "AudioEmitter")).toBe('Orchestra.Sources:Tag(emitter, "Door-BCDEF")')
	end)
end)

describe("paths.findAll", function()
	local root: Folder? = nil
	afterEach(function()
		if root then
			root:Destroy()
			root = nil
		end
	end)

	local function folder(name: string, parent: Instance?): Folder
		local made = Instance.new("Folder")
		made.Name = name
		made.Parent = parent
		return made
	end

	it("finds one instance when every name is unique", function()
		local top = folder("Top")
		root = top
		local leaf = folder("Leaf", folder("Middle", top))
		local found, count = paths.findAll({ "Middle", "Leaf" }, top)
		expect(found).toBe(leaf)
		expect(count).toBe(1)
	end)

	it("counts how many instances a path could mean", function()
		local top = folder("Top")
		root = top
		folder("Leaf", folder("Torch", top))
		folder("Leaf", folder("Torch", top))
		local found, count = paths.findAll({ "Torch", "Leaf" }, top)
		expect(found).never.toBeNil()
		expect(count).toBe(2)
	end)

	it("finds nothing for a path that leads nowhere", function()
		local top = folder("Top")
		root = top
		local found, count = paths.findAll({ "Gone" }, top)
		expect(found).toBeNil()
		expect(count).toBe(0)
	end)
end)
