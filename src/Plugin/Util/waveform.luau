--!strict
--[[
	Shaping an AudioPlayer's waveform for the Player panel's timeline. Pure, so it's easy to test.

	- heights: samples (amplitudes) as bar heights from 0 to 1, on a dB scale relative to the loudest sample, so quiet
	  passages still show; lightly smoothed so the bars read as a shape rather than noise
	- rulerStep: a tick spacing in seconds that gives a handful of ticks for an asset's length
]]

local waveform = {}

-- How far below the loudest sample the scale reaches, in dB, and the shortest bar
local RANGE = 42
local MIN_HEIGHT = 0.06

local STEPS = { 0.25, 0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600 }

function waveform.heights(samples: { any }): { number }
	local count = #samples
	local raw = table.create(count, 0)
	local loudest = 0
	for index, sample in samples do
		local value = if typeof(sample) == "number" then math.abs(sample) else 0
		raw[index] = value
		loudest = math.max(loudest, value)
	end

	local heights = table.create(count, MIN_HEIGHT)
	if loudest <= 0 then
		return heights
	end
	for index, value in raw do
		local decibels = if value > 0 then 20 * math.log10(value / loudest) else -RANGE
		heights[index] = math.clamp((decibels + RANGE) / RANGE, 0, 1)
	end

	-- A light 1-2-1 smoothing, keeping each bar's own peak mostly
	local smoothed = table.create(count, MIN_HEIGHT)
	for index = 1, count do
		local before = heights[index - 1] or heights[index]
		local after = heights[index + 1] or heights[index]
		local blend = (before + 2 * heights[index] + after) / 4
		smoothed[index] = math.max(MIN_HEIGHT, math.max(blend, heights[index] * 0.95))
	end
	return smoothed
end

-- A tick spacing in seconds that gives at most `most` ticks over `length` seconds
function waveform.rulerStep(length: number, most: number?): number
	local limit = most or 8
	for _, step in STEPS do
		if length / step <= limit then
			return step
		end
	end
	return STEPS[#STEPS]
end

return table.freeze(waveform)
