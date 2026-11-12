--!strict
--[[
	A console fader law: where a gain in dB sits on a fader's travel, and back. Positions run from 0 (top) to 1
	(bottom). Most of the travel sits around unity (0 dB), like a desk fader: fine control where you mix, coarse at
	the bottom.

	The top is +9.54 dB, an AudioFader's maximum Volume of 3. The bottom is silence (-infinity).
]]

local MAX_DECIBELS = 20 * math.log10(3)

-- Breakpoints, top to bottom: { dB, position }. Linear in dB between them
local LAW: { { number } } = {
	{ MAX_DECIBELS, 0 },
	{ 5, 0.1 },
	{ 0, 0.25 },
	{ -5, 0.37 },
	{ -10, 0.48 },
	{ -20, 0.64 },
	{ -30, 0.76 },
	{ -40, 0.86 },
	{ -60, 0.95 },
}

-- The last stretch, from -60 dB down to silence, covers this many dB before the fader hits the bottom
local TAIL_DECIBELS = 30
local TAIL_TOP = 0.95

local function positionOf(decibels: number): number
	if decibels >= MAX_DECIBELS then
		return 0
	end

	for index = 1, #LAW - 1 do
		local upper, lower = LAW[index], LAW[index + 1]
		if decibels <= upper[1] and decibels >= lower[1] then
			local amount = (upper[1] - decibels) / (upper[1] - lower[1])
			return upper[2] + (lower[2] - upper[2]) * amount
		end
	end

	-- Below -60 dB: into the tail, down to the bottom
	if decibels == -math.huge then
		return 1
	end
	local amount = math.min(1, (-60 - decibels) / TAIL_DECIBELS)
	return TAIL_TOP + (1 - TAIL_TOP) * amount
end

local function decibelsAt(position: number): number
	local clamped = math.clamp(position, 0, 1)
	if clamped >= 1 then
		return -math.huge
	end

	for index = 1, #LAW - 1 do
		local upper, lower = LAW[index], LAW[index + 1]
		if clamped >= upper[2] and clamped <= lower[2] then
			local amount = (clamped - upper[2]) / (lower[2] - upper[2])
			return upper[1] + (lower[1] - upper[1]) * amount
		end
	end

	local amount = (clamped - TAIL_TOP) / (1 - TAIL_TOP)
	return -60 - TAIL_DECIBELS * amount
end

-- The scale marks a fader shows, top to bottom
export type Mark = { Decibels: number, Label: string }

local MARKS: { Mark } = table.freeze({
	{ Decibels = MAX_DECIBELS, Label = "+9" },
	{ Decibels = 5, Label = "+5" },
	{ Decibels = 0, Label = "0" },
	{ Decibels = -5, Label = "−5" },
	{ Decibels = -10, Label = "−10" },
	{ Decibels = -20, Label = "−20" },
	{ Decibels = -30, Label = "−30" },
	{ Decibels = -40, Label = "−40" },
	{ Decibels = -60, Label = "−60" },
	{ Decibels = -math.huge, Label = "−∞" },
})

return table.freeze({
	MaxDecibels = MAX_DECIBELS,
	PositionOf = positionOf,
	DecibelsAt = decibelsAt,
	Marks = MARKS,
})
