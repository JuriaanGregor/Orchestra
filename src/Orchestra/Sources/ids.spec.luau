--!strict
-- Instance requires: Jest 3.10 doesn't support require-by-string
local JestGlobals = require(game:GetService("ReplicatedStorage").DevPackages.JestGlobals)
local describe, it, expect = JestGlobals.describe, JestGlobals.it, JestGlobals.expect

local ids = require(script.Parent.ids)

describe("ids.ALPHABET", function()
	it("is 19 letters, without the look-alikes", function()
		expect(#ids.ALPHABET).toBe(19)
		for _, letter in { "I", "J", "L", "O", "Q", "U", "V" } do
			expect(string.find(ids.ALPHABET, letter, 1, true)).toBeNil()
		end
	end)
end)

describe("ids.parse and isValid", function()
	it("splits a name and a code", function()
		local name, code = ids.parse("Footsteps-KAFMR")
		expect(name).toBe("Footsteps")
		expect(code).toBe("KAFMR")
		expect(ids.isValid("Door2-BCDEF")).toBe(true)
	end)

	it("refuses malformed IDs", function()
		for _, bad in
			{
				"Footsteps",
				"Footsteps-",
				"-KAFMR",
				"Footsteps-KAFM", -- 4 letters
				"Footsteps-KAFMRT", -- 6 letters
				"Footsteps-kafmr", -- lower case
				"Footsteps-KAFMO", -- O isn't a code letter
				"Foot steps-KAFMR",
				"2Footsteps-KAFMR", -- the name starts with a digit
				"Foot-steps-KAFMR",
				string.rep("A", 21) .. "-KAFMR", -- the name is too long
			}
		do
			expect(ids.isValid(bad)).toBe(false)
		end
		expect(ids.isValid(42)).toBe(false)
		expect(ids.isValid(nil)).toBe(false)
	end)

	it("checks the format only, so a blocklisted code already in use stays valid", function()
		-- SEXTB contains a blocklisted word: it can't be made or typed in, but an ID that has it keeps working
		expect(ids.isValid("Spec-SEXTB")).toBe(true)
	end)
end)

describe("ids.isValidStream", function()
	it("takes 3 code letters", function()
		expect(ids.isValidStream("TKM")).toBe(true)
		expect(ids.isValidStream("TK")).toBe(false)
		expect(ids.isValidStream("TKMN")).toBe(false)
		expect(ids.isValidStream("TKO")).toBe(false)
		expect(ids.isValidStream("tkm")).toBe(false)
	end)
end)

describe("ids.normalize", function()
	it("trims and puts the code in upper case, keeping the name as typed", function()
		expect(ids.normalize("  footsteps-kafmr ")).toBe("footsteps-KAFMR")
	end)

	it("says which letter isn't used", function()
		local id, problem = ids.normalize("Footsteps-KAFMO")
		expect(id).toBeNil()
		expect(problem).toBe("O isn't used in codes")
	end)

	it("refuses blocklisted codes, the wrong length and malformed names", function()
		local _, blocked = ids.normalize("Spec-SEXTB")
		expect(blocked).toBe("The code can't contain SEX")
		local _, short = ids.normalize("Spec-KAF")
		expect(short).toBe("A code has 5 letters")
		local _, noHyphen = ids.normalize("Footsteps")
		expect(noHyphen).toMatch("joined by a hyphen")
		local _, badName = ids.normalize("Foot steps-KAFMR")
		expect(badName).toMatch("letters and digits")
	end)
end)

describe("ids.nameFrom", function()
	it("makes an ID name from a sound's name", function()
		expect(ids.nameFrom("Sword swing")).toBe("SwordSwing")
		expect(ids.nameFrom("door-creak (old)")).toBe("DoorCreakOld")
		expect(ids.nameFrom("")).toBe("Source")
		expect(ids.nameFrom("2 bells")).toBe("Source2Bells")
		expect(#ids.nameFrom(string.rep("Long", 10))).toBe(ids.NAME_MAX)
	end)

	it("always gives a name newId takes", function()
		for _, text in { "Sword swing", "", "2 bells", "!!!", "Ünïcode" } do
			expect(ids.isValid(ids.newId(ids.nameFrom(text)))).toBe(true)
		end
	end)
end)

describe("ids.newId", function()
	it("makes valid IDs with the name given", function()
		local random = Random.new(7)
		for _ = 1, 200 do
			local id = ids.newId("Footsteps", random)
			expect(ids.isValid(id)).toBe(true)
			expect(string.sub(id, 1, 10)).toBe("Footsteps-")
		end
	end)

	it("never returns a taken ID", function()
		-- Take the first draw of a seed, then draw again from the same seed
		local first = ids.newId("Spec", Random.new(99))
		local again = ids.newId("Spec", Random.new(99), { [first] = true })
		expect(again).never.toBe(first)
	end)

	it("refuses a name that isn't an ID name", function()
		expect(function()
			ids.newId("Sword swing")
		end).toThrow()
	end)
end)

describe("ids.newStreamId", function()
	it("makes valid stream IDs that aren't taken", function()
		local first = ids.newStreamId("KAFMR", Random.new(5))
		expect(ids.isValidStream(first)).toBe(true)
		local again = ids.newStreamId("KAFMR", Random.new(5), { [first] = true })
		expect(again).never.toBe(first)
	end)
end)

describe("ids.format", function()
	it("shows the stream ID after the source ID", function()
		expect(ids.format("Footsteps-KAFMR")).toBe("Footsteps-KAFMR")
		expect(ids.format("Footsteps-KAFMR", "TKM")).toBe("Footsteps-KAFMR · TKM")
	end)
end)
