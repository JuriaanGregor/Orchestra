--!strict
--[[
	How Orchestra meters levels, after Allen & Heath's digital desks. Used by the Studio plugin's desk.

	- Level meters read 0 dB at the reference level, -18 dBFS: the level a bus should average around. That leaves 18 dB
	  of headroom above it (the top of the meter is 0 dBFS) and the rest of the scale below it to fade into.
	- Pk lights when a peak reaches -3 dBFS, close to clipping, and stays lit for a moment so short peaks are seen.

	Roblox mixes in floating point: a signal above 0 dBFS between two stages comes back undamaged when a later stage
	turns it down (measured: +25.8 dBFS at Master, then cut, lost nothing). Only what leaves Master can clip, so Pk on
	Main is the one that counts; on a bus it warns that the bus is running hot.

	All levels here are in dB; convert analyzer amplitudes with Utility/volume's ToDecibels first.
]]

-- dBFS that reads as 0 dB on a level meter
local REFERENCE = -18

-- dBFS at which Pk lights, and how many seconds it stays lit
local PEAK_WARNING = -3
local PEAK_HOLD = 2

-- A level meter's scale, relative to the reference: 0 dBFS at the top (+18), amber in the headroom above 0, red from
-- where Pk lights (-3 dBFS = +15)
local LEVEL = table.freeze({
	Min = -40,
	Max = -REFERENCE,
	Warn = 0,
	Clip = PEAK_WARNING - REFERENCE,
})

-- Converts dBFS to the meter's dB (relative to the reference)
local function fromFullScale(dbfs: number): number
	return dbfs - REFERENCE
end

-- How far up a level meter `decibels` (relative to the reference) reaches, from 0 (bottom, or silence) to 1 (top)
local function levelPosition(decibels: number): number
	if decibels ~= decibels or decibels <= LEVEL.Min then
		return 0
	end
	return math.clamp((decibels - LEVEL.Min) / (LEVEL.Max - LEVEL.Min), 0, 1)
end

-- The colour zone of a level (relative to the reference): "Normal", "Warn" above 0 dB, "Clip" from +15 dB
local function levelZone(decibels: number): "Normal" | "Warn" | "Clip"
	if decibels >= LEVEL.Clip then
		return "Clip"
	elseif decibels > LEVEL.Warn then
		return "Warn"
	end
	return "Normal"
end

return table.freeze({
	Reference = REFERENCE,
	PeakWarning = PEAK_WARNING,
	PeakHold = PEAK_HOLD,
	Level = LEVEL,
	FromFullScale = fromFullScale,
	LevelPosition = levelPosition,
	LevelZone = levelZone,
})
