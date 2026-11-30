--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

local CollectionService = game:GetService("CollectionService")

local Playlists = require(script.Parent) :: any

local playlists: any
local folder: Folder

local function player(): AudioPlayer
	local made = Instance.new("AudioPlayer")
	made.Parent = folder
	return made
end

local function settle()
	task.wait()
	task.wait()
end

beforeEach(function()
	folder = Instance.new("Folder")
	folder.Name = "PlaylistsSpec"
	folder.Parent = workspace
	playlists = Playlists.new(Random.new(5))
	playlists:Watch()
end)

afterEach(function()
	playlists:Destroy()
	folder:Destroy()
end)

describe("Playlists", function()
	it("keeps the playlist on the player and picks the first asset", function()
		local steps = player()
		playlists:Set(steps, { 11, "22", "rbxassetid://33" } :: { any }, "Sequential")
		expect(steps.Asset).toBe("rbxassetid://11")
		expect(CollectionService:HasTag(steps, Playlists.TAG)).toBe(true)
		expect(playlists:Get(steps)).toEqual({
			Assets = { "rbxassetid://11", "rbxassetid://22", "rbxassetid://33" },
			Mode = "Sequential",
			Current = "rbxassetid://11",
		})
	end)

	it("doesn't pick twice when the watcher sees the new playlist", function()
		local steps = player()
		playlists:Set(steps, { 11, 22, 33 }, "Sequential")
		settle()
		expect(steps.Asset).toBe("rbxassetid://11")
	end)

	it("moves on with Next, in the playlist's own way", function()
		local steps = player()
		playlists:Set(steps, { 11, 22, 33 }, "Sequential")
		playlists:Next(steps)
		expect(steps.Asset).toBe("rbxassetid://22")
		playlists:Next(steps)
		playlists:Next(steps)
		expect(steps.Asset).toBe("rbxassetid://11")
	end)

	it("picks again when the playlist is changed on the instance, as the desk does", function()
		local steps = player()
		playlists:Set(steps, { 11, 22 }, "Sequential")
		steps:SetAttribute(Playlists.ASSETS_ATTRIBUTE, '["rbxassetid://44","rbxassetid://55"]')
		settle()
		expect(steps.Asset).toBe("rbxassetid://44")
	end)

	it("keeps the asset when it's still in a changed playlist", function()
		local steps = player()
		playlists:Set(steps, { 11, 22 }, "Sequential")
		playlists:Next(steps)
		steps:SetAttribute(Playlists.ASSETS_ATTRIBUTE, '["rbxassetid://11","rbxassetid://22","rbxassetid://33"]')
		settle()
		expect(steps.Asset).toBe("rbxassetid://22")
	end)

	it("clears the playlist and keeps the asset", function()
		local steps = player()
		playlists:Set(steps, { 11, 22 })
		local asset = steps.Asset
		playlists:Clear(steps)
		expect(playlists:Get(steps)).toBeNil()
		expect(steps.Asset).toBe(asset)
		expect(CollectionService:HasTag(steps, Playlists.TAG)).toBe(false)
	end)

	it("refuses what isn't an asset id or a mode", function()
		local steps = player()
		expect(function()
			playlists:Set(steps, { "footsteps" })
		end).toThrow()
		expect(function()
			playlists:Set(steps, { 11 }, "Loud")
		end).toThrow()
		expect(function()
			playlists:Set(Instance.new("AudioFader") :: any, { 11 })
		end).toThrow()
	end)
end)
