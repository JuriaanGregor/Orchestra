--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local blocklist = require(script.Parent.blocklist)
local ids = require(script.Parent.ids)

describe("blocklist", function()
	it("only holds words a code can spell", function()
		local unspellable = {}
		for _, word in blocklist do
			if not ids.isCodeLetters(word) then
				table.insert(unspellable, word)
			end
		end
		expect(unspellable).toEqual({})
	end)

	it("has no duplicates", function()
		local seen = {}
		for _, word in blocklist do
			expect(seen[word]).toBeNil()
			seen[word] = true
		end
	end)

	it("never turns up in new codes, nor in a code followed by its stream ID", function()
		local random = Random.new(1234)
		for _ = 1, 5000 do
			local id = ids.newId("Spec", random)
			local _, code = ids.parse(id)
			local streamId = ids.newStreamId(code :: string, random)
			expect(ids.isClean(code :: string)).toBe(true)
			expect(ids.isClean((code :: string) .. streamId)).toBe(true)
		end
	end)
end)
