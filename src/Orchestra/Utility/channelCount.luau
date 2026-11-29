--!strict
--[[
	Tells mono from stereo by listening: Roblox doesn't report how many channels an audio asset has, so the left and
	right sides of a stream are measured over the same frames (an AudioChannelSplitter into two analyzers).

	- Mono: both sides carry exactly the same level (a mono source played on both sides), or one side is silent while
	  the other plays.
	- Stereo: the sides differ.
	- nil: not enough signal to tell, so the caller tries again later.

	Measured in Studio: a stereo track's sides differ by up to 60% frame to frame; the same track mixed down to mono
	differs by 0.
]]

-- Below this RMS amplitude a side counts as silent
local SILENT = 1e-4
-- Sides closer than this (relative) on every frame count as the same signal
local SAME = 1e-3
-- A side this much quieter than the other (relative) counts as missing
local ONE_SIDED = 0.01
-- How many frames with signal it takes to decide
local NEEDED = 20

local function classify(left: { number }, right: { number }): ("Mono" | "Stereo")?
	local frames = 0
	local largestDifference = 0
	local sumLeft, sumRight = 0, 0

	for index = 1, math.min(#left, #right) do
		local l, r = left[index], right[index]
		local louder = math.max(l, r)
		if louder > SILENT then
			frames += 1
			sumLeft += l
			sumRight += r
			largestDifference = math.max(largestDifference, math.abs(l - r) / louder)
		end
	end

	if frames < NEEDED then
		return nil
	end

	local quieter, louder = math.min(sumLeft, sumRight), math.max(sumLeft, sumRight)
	if quieter / louder < ONE_SIDED then
		return "Mono"
	end
	if largestDifference < SAME then
		return "Mono"
	end
	return "Stereo"
end

return table.freeze({
	Classify = classify,
	Needed = NEEDED,
})
