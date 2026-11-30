--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local playlist = require(script.Parent.playlist)

local ASSETS = { "rbxassetid://1", "rbxassetid://2", "rbxassetid://3", "rbxassetid://4" }

describe("playlist", function()
	it("plays in order and wraps around", function()
		local state = playlist.new(ASSETS, "Sequential")
		local picks = {}
		for _ = 1, 6 do
			table.insert(picks, playlist.next(state))
		end
		expect(picks).toEqual({ ASSETS[1], ASSETS[2], ASSETS[3], ASSETS[4], ASSETS[1], ASSETS[2] })
		expect(playlist.current(state)).toBe(ASSETS[2])
	end)

	it("never picks the same asset twice in a row at random, and reaches every one", function()
		local state = playlist.new(ASSETS, "Random")
		local random = Random.new(3)
		local seen = {}
		local last = nil
		for _ = 1, 400 do
			local pick = playlist.next(state, random)
			expect(pick).never.toBe(last)
			seen[pick :: string] = true
			last = pick
		end
		for _, asset in ASSETS do
			expect(seen[asset]).toBe(true)
		end
	end)

	it("shuffles every asset once per round, without starting a round on the last one", function()
		local state = playlist.new(ASSETS, "Shuffle")
		local random = Random.new(11)
		local last = nil
		for _ = 1, 50 do
			local round = {}
			for _ = 1, #ASSETS do
				local pick = playlist.next(state, random) :: string
				expect(round[pick]).toBeNil()
				round[pick] = true
				if last then
					expect(pick).never.toBe(last)
				end
				last = nil
			end
			last = playlist.current(state)
		end
	end)

	it("plays a single asset every time, and nothing for an empty playlist", function()
		local single = playlist.new({ ASSETS[1] }, "Random")
		expect(playlist.next(single)).toBe(ASSETS[1])
		expect(playlist.next(single)).toBe(ASSETS[1])
		expect(playlist.next(playlist.new({}, "Shuffle"))).toBeNil()
	end)

	it("defaults to Random and refuses an unknown mode", function()
		expect(playlist.new(ASSETS).Mode).toBe("Random")
		expect(function()
			playlist.new(ASSETS, "Loud" :: any)
		end).toThrow()
	end)

	it("round-trips through its attribute value, dropping anything that isn't an asset", function()
		expect(playlist.decode(playlist.encode(ASSETS))).toEqual(ASSETS)
		expect(playlist.decode('["rbxassetid://5", 7, ""]')).toEqual({ "rbxassetid://5" })
		expect(playlist.decode("not json")).toEqual({})
		expect(playlist.decode(nil)).toEqual({})
	end)

	it("normalizes asset ids as they're typed", function()
		expect(playlist.normalize(123)).toBe("rbxassetid://123")
		expect(playlist.normalize(" 123 ")).toBe("rbxassetid://123")
		expect(playlist.normalize("rbxassetid://9")).toBe("rbxassetid://9")
		expect(playlist.normalize("footsteps")).toBeNil()
		expect(playlist.normalize(1.5)).toBeNil()
	end)
end)
