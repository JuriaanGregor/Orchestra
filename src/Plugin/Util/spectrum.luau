--!strict
--[[
	Turns an AudioAnalyzer's spectrum into what an RTA shows. Pure, so it's easy to test.

	- bands: the analyzer's bins run evenly from 0 Hz to the Nyquist frequency; a display runs logarithmically. Each band
	  averages the power of every bin in its share of the log range (a low band can fall between bins: it takes the
	  nearest), so the curve doesn't jump about the way a single bin per band does.
	- ballistics: a level rises straight away and falls back at a steady rate, like a meter's release. The peak hold
	  stays at the highest level for a moment, then falls back slowly.
	- curve: smooth tangents for a Path2D through the points (Catmull-Rom), so the outline is a curve, not a zigzag.
]]

export type Ballistics = {
	-- dB per band, after release
	Level: { number },
	-- dB per band, the peak hold
	Peak: { number },
	-- Seconds each band's peak has been held
	Held: { number },
}

local SILENCE = -120

local spectrum = {}

spectrum.SILENCE = SILENCE

--[[
	The level in dB of `count` bands between `minFrequency` and `maxFrequency` (log spaced), from `bins`: magnitudes from
	0 Hz to `nyquist`, evenly spaced.
]]
function spectrum.bands(
	bins: { number },
	count: number,
	minFrequency: number,
	maxFrequency: number,
	nyquist: number
): { number }
	local result = table.create(count, SILENCE)
	local binCount = #bins
	if binCount == 0 then
		return result
	end
	local binWidth = nyquist / binCount
	local ratio = maxFrequency / minFrequency

	for band = 1, count do
		local low = minFrequency * ratio ^ ((band - 1) / count)
		local high = minFrequency * ratio ^ (band / count)
		-- The bins that start inside [low, high); the small nudges keep a band edge that lands on a bin edge (but comes
		-- out of the maths a hair off) on the right side of it
		local first = math.clamp(math.floor(low / binWidth + 1e-9) + 1, 1, binCount)
		local last = math.clamp(math.floor(high / binWidth - 1e-9) + 1, first, binCount)

		local power, samples = 0, 0
		for bin = first, last do
			local magnitude = bins[bin]
			power += magnitude * magnitude
			samples += 1
		end
		local mean = if samples > 0 then power / samples else 0
		result[band] = if mean > 0 then 10 * math.log10(mean) else SILENCE
	end
	return result
end

function spectrum.newBallistics(count: number): Ballistics
	return { Level = table.create(count, SILENCE), Peak = table.create(count, SILENCE), Held = table.create(count, 0) }
end

--[[
	Moves the levels towards `target` (dB per band) over `deltaTime` seconds: up at once, down at `release` dB per
	second. Peaks stay for `hold` seconds, then fall at `peakRelease` dB per second.
]]
function spectrum.step(
	state: Ballistics,
	target: { number },
	deltaTime: number,
	release: number,
	hold: number,
	peakRelease: number
)
	for band, value in target do
		local level = state.Level[band] or SILENCE
		level = if value >= level then value else math.max(value, level - release * deltaTime)
		state.Level[band] = level

		local peak = state.Peak[band] or SILENCE
		if level >= peak then
			state.Peak[band] = level
			state.Held[band] = 0
		else
			local held = (state.Held[band] or 0) + deltaTime
			state.Held[band] = held
			if held > hold then
				state.Peak[band] = math.max(level, peak - peakRelease * deltaTime)
			end
		end
	end
end

-- `values` smoothed across neighbouring bands (1-2-1), `passes` times
function spectrum.smooth(values: { number }, passes: number?): { number }
	local current = values
	for _ = 1, passes or 1 do
		local nextValues = table.create(#current)
		for index, value in current do
			local before = current[index - 1] or value
			local after = current[index + 1] or value
			nextValues[index] = (before + 2 * value + after) / 4
		end
		current = nextValues
	end
	return current
end

-- The height at `x` (0 to 1) of a curve through `heights`, one per band centred in its share: linear between points
function spectrum.sample(heights: { number }, x: number): number
	local count = #heights
	if count == 0 then
		return 0
	end
	local position = math.clamp(x * count + 0.5, 1, count)
	local below = math.floor(position)
	local above = math.min(below + 1, count)
	local blend = position - below
	return heights[below] * (1 - blend) + heights[above] * blend
end

-- A level in dB as a height from 0 to 1, between `floor` (0) and `ceiling` (1) dB
function spectrum.height(decibels: number, floor: number, ceiling: number): number
	return math.clamp((decibels - floor) / (ceiling - floor), 0, 1)
end

--[[
	Smooth tangents for a curve through `points` (x, y pairs in 0 to 1): for each point, the offset of its left and right
	Bezier handles. Catmull-Rom, scaled by `tension` (1 is the usual; less is tighter).
]]
function spectrum.tangents(points: { Vector2 }, tension: number?): { { Left: Vector2, Right: Vector2 } }
	local scale = (tension or 1) / 6
	local result = table.create(#points)
	for index, point in points do
		local before = points[index - 1] or point
		local after = points[index + 1] or point
		local direction = (after - before) * scale
		result[index] = { Left = -direction, Right = direction }
	end
	return result
end

return table.freeze(spectrum)
