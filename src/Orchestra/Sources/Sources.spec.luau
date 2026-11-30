--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect, beforeEach, afterEach =
	JestGlobals.describe, JestGlobals.it, JestGlobals.expect, JestGlobals.beforeEach, JestGlobals.afterEach

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sources = require(script.Parent) :: any

-- Lets tag and ancestry signals arrive (they may be deferred)
local function settle()
	task.wait()
	task.wait()
end

local sources: any
local world: Folder
local storage: Folder
local events: { string }

local function player(name: string, parent: Instance): AudioPlayer
	local instance = Instance.new("AudioPlayer")
	instance.Name = name
	instance.Parent = parent
	return instance
end

beforeEach(function()
	world = Instance.new("Folder")
	world.Name = "SourcesSpecWorld"
	world.Parent = workspace
	storage = Instance.new("Folder")
	storage.Name = "SourcesSpecStorage"
	storage.Parent = ReplicatedStorage

	sources = Sources.new(Random.new(42))
	events = {}
	sources.StreamAdded:Connect(function(id: string, instance: Instance, streamId: string)
		table.insert(events, "+" .. id .. " " .. instance.Name .. " " .. streamId)
	end)
	sources.StreamRemoved:Connect(function(id: string, instance: Instance, streamId: string)
		table.insert(events, "-" .. id .. " " .. instance.Name .. " " .. streamId)
	end)
	sources:Watch()
end)

afterEach(function()
	sources:Destroy()
	world:Destroy()
	storage:Destroy()
end)

describe("Sources:Tag", function()
	it("sets the attribute and the tag", function()
		local footsteps = player("Footsteps", world)
		sources:Tag(footsteps, "Footsteps-KAFMR", "TKM")
		expect(footsteps:GetAttribute(Sources.ATTRIBUTE)).toBe("Footsteps-KAFMR")
		expect(footsteps:GetAttribute(Sources.STREAM_ATTRIBUTE)).toBe("TKM")
		expect(game:GetService("CollectionService"):HasTag(footsteps, Sources.TAG)).toBe(true)
		expect(sources:GetId(footsteps)).toBe("Footsteps-KAFMR")
	end)

	it("refuses malformed IDs and instances that can't carry one", function()
		local footsteps = player("Footsteps", world)
		expect(function()
			sources:Tag(footsteps, "footsteps")
		end).toThrow()
		expect(function()
			sources:Tag(footsteps, "Footsteps-KAFMR", "TK")
		end).toThrow()
		expect(function()
			sources:Tag(Instance.new("AudioFader"), "Footsteps-KAFMR")
		end).toThrow()
	end)
end)

describe("Sources:NewId", function()
	it("names the ID after the sound and never hands out one in use", function()
		local id = sources:NewId("Sword swing")
		expect(string.sub(id, 1, 11)).toBe("SwordSwing-")
		sources:Tag(player("Sword", world), id)

		-- The same seed would draw the same code first: it's taken now, so it draws another
		local again = Sources.new(Random.new(42))
		expect(again:NewId("Sword swing")).never.toBe(id)
		again:Destroy()
	end)
end)

describe("streams", function()
	it("follows streams as they appear and go", function()
		local a = player("A", world)
		local b = player("B", world)
		sources:Tag(a, "Zombie-KAFMR")
		sources:Tag(b, "Zombie-KAFMR")
		settle()
		expect(#sources:GetInstances("Zombie-KAFMR")).toBe(2)
		expect(sources:GetIds()).toEqual({ "Zombie-KAFMR" })

		b:Destroy()
		settle()
		expect(sources:GetInstances("Zombie-KAFMR")).toEqual({ a })
		expect(#events).toBe(3)
		expect(string.sub(events[3], 1, 15)).toBe("-Zombie-KAFMR B")
	end)

	it("gives every stream its own stream ID, and a clone a fresh one", function()
		local template = player("Zombie", storage)
		sources:Tag(template, "Zombie-KAFMR", "TKM")
		settle()
		-- A template outside the world isn't a stream
		expect(#sources:GetInstances("Zombie-KAFMR")).toBe(0)

		local first = template:Clone()
		first.Parent = world
		local second = template:Clone()
		second.Parent = world
		settle()

		expect(sources:GetStreamId(first)).toBe("TKM")
		local secondCopy = sources:GetStreamId(second)
		expect(secondCopy).never.toBe("TKM")
		expect(Sources.Ids.isValidStream(secondCopy)).toBe(true)
		expect(second:GetAttribute(Sources.STREAM_ATTRIBUTE)).toBe(secondCopy)
	end)

	it("keeps a stream's stream ID when it streams out and back in", function()
		local placed = player("Bell", world)
		sources:Tag(placed, "Bell-BCDEF", "MNP")
		settle()

		-- Streaming out removes it from the game; streaming in makes a new instance with the same attributes
		local saved = placed:Clone()
		placed:Destroy()
		settle()
		local clone = player("Clone", world)
		sources:Tag(clone, "Bell-BCDEF")
		settle()
		-- A stream made meanwhile doesn't take MNP: it's reserved for the placed stream
		expect(sources:GetStreamId(clone)).never.toBe("MNP")

		saved.Parent = world
		settle()
		expect(sources:GetStreamId(saved)).toBe("MNP")
	end)

	it("moves a stream when its ID changes, and drops it when it leaves the world or is untagged", function()
		local door = player("Door", world)
		sources:Tag(door, "Door-BCDEF")
		settle()
		door:SetAttribute(Sources.ATTRIBUTE, "Door-GHKMN")
		settle()
		expect(#sources:GetInstances("Door-BCDEF")).toBe(0)
		expect(sources:GetInstances("Door-GHKMN")).toEqual({ door })

		door.Parent = storage
		settle()
		expect(#sources:GetInstances("Door-GHKMN")).toBe(0)
		door.Parent = world
		settle()
		expect(#sources:GetInstances("Door-GHKMN")).toBe(1)

		sources:Untag(door)
		settle()
		expect(#sources:GetInstances("Door-GHKMN")).toBe(0)
	end)

	it("ignores tagged instances with a malformed ID", function()
		local bad = player("Bad", world)
		bad:SetAttribute(Sources.ATTRIBUTE, "not an id")
		game:GetService("CollectionService"):AddTag(bad, Sources.TAG)
		settle()
		expect(sources:GetIds()).toEqual({})
	end)
end)
