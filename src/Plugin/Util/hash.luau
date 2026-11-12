--!strict
--[[
	A 32-bit FNV-1a hash of a string, as 8 hex digits. Used to tell whether a preset module's source changed between
	the playtest that stored it and the Publish. Not for security.
]]

local OFFSET = 2166136261
-- The FNV prime, 16777619, is 2^24 + 403: multiplying in two parts keeps every step exact in a double
local PRIME_LOW = 403

local function hash(text: string): string
	local value = OFFSET
	for index = 1, #text do
		value = bit32.bxor(value, string.byte(text, index))
		value = (value * PRIME_LOW + bit32.lshift(value, 24)) % 4294967296
	end

	return string.format("%08x", value)
end

return hash
