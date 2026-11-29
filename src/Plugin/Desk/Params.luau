--!strict
--[[
	The parameters the desk shows for each insert type, with the range a slider covers and how its value reads. Only
	numeric properties that exist on the instance are shown (checked at runtime); an Equalizer's gains and MidRange are
	drawn by the EQ graph instead.

	Ranges are the desk's travel, not engine limits: the engine clamps what it doesn't accept.
]]

export type Unit = "dB" | "Hz" | "s" | "ratio" | "x" | ""

export type Param = {
	Name: string,
	Min: number,
	Max: number,
	Unit: Unit,
	-- Travel on a log scale (frequencies)
	Log: boolean?,
}

local function p(name: string, min: number, max: number, unit: Unit, log: boolean?): Param
	return { Name = name, Min = min, Max = max, Unit = unit, Log = log }
end

local BY_CLASS: { [string]: { Param } } = {
	AudioEqualizer = {
		p("LowGain", -80, 10, "dB"),
		p("MidGain", -80, 10, "dB"),
		p("HighGain", -80, 10, "dB"),
	},
	AudioCompressor = {
		p("Threshold", -60, 0, "dB"),
		p("Ratio", 1, 50, "ratio"),
		p("Attack", 0, 1, "s"),
		p("Release", 0, 1, "s"),
		p("MakeupGain", 0, 30, "dB"),
	},
	AudioReverb = {
		p("DecayTime", 0.1, 20, "s"),
		p("DecayRatio", 0.1, 2, "x"),
		p("Density", 0, 1, ""),
		p("Diffusion", 0, 1, ""),
		p("DryLevel", -80, 20, "dB"),
		p("WetLevel", -80, 20, "dB"),
		p("EarlyDelayTime", 0, 0.3, "s"),
		p("LateDelayTime", 0, 0.1, "s"),
		p("HighCutFrequency", 20, 20000, "Hz", true),
		p("LowShelfFrequency", 20, 1000, "Hz", true),
		p("LowShelfGain", -36, 12, "dB"),
		p("ReferenceFrequency", 20, 20000, "Hz", true),
	},
	AudioEcho = {
		p("DelayTime", 0, 2, "s"),
		p("Feedback", 0, 1, ""),
		p("DryLevel", -80, 10, "dB"),
		p("WetLevel", -80, 10, "dB"),
		p("RampTime", 0, 1, "s"),
	},
	AudioLimiter = {
		p("MaxLevel", -60, 0, "dB"),
		p("Release", 0, 1, "s"),
	},
	AudioDistortion = { p("Level", 0, 1, "") },
	AudioChorus = { p("Depth", 0, 1, ""), p("Mix", 0, 1, ""), p("Rate", 0, 20, "Hz") },
	AudioFlanger = { p("Depth", 0, 1, ""), p("Mix", 0, 1, ""), p("Rate", 0, 20, "Hz") },
	AudioTremolo = {
		p("Depth", 0, 1, ""),
		p("Duty", 0, 1, ""),
		p("Frequency", 0, 20, "Hz"),
		p("Shape", 0, 1, ""),
		p("Skew", -1, 1, ""),
	},
	AudioPitchShifter = { p("Pitch", 0.5, 2, "x") },
	AudioGate = { p("Attack", 0, 1, "s"), p("Release", 0, 1, "s") },
}

-- What the "+" stage offers, in this order
local ADDABLE = {
	"Equalizer",
	"Compressor",
	"Reverb",
	"Echo",
	"Chorus",
	"Flanger",
	"Distortion",
	"Tremolo",
	"PitchShifter",
	"Limiter",
	"Gate",
}

local function format(param: Param, value: number): string
	local unit = param.Unit
	if unit == "dB" then
		local rounded = math.round(value * 10) / 10
		if rounded == 0 then
			return "0.0 dB"
		end
		return string.format("%s%.1f dB", if rounded > 0 then "+" else "−", math.abs(rounded))
	elseif unit == "Hz" then
		if value >= 1000 then
			return string.format("%.2f kHz", value / 1000)
		end
		return string.format("%d Hz", math.round(value))
	elseif unit == "s" then
		if value < 1 then
			return string.format("%d ms", math.round(value * 1000))
		end
		return string.format("%.2f s", value)
	elseif unit == "ratio" then
		return string.format("%.1f : 1", value)
	elseif unit == "x" then
		return string.format("%.2f×", value)
	end
	return string.format("%.2f", value)
end

-- Where `value` sits on the slider, 0 to 1, and back
local function positionOf(param: Param, value: number): number
	if param.Log then
		local low, high = math.log(param.Min), math.log(param.Max)
		return math.clamp((math.log(math.max(value, param.Min)) - low) / (high - low), 0, 1)
	end
	return math.clamp((value - param.Min) / (param.Max - param.Min), 0, 1)
end

local function valueAt(param: Param, position: number): number
	local clamped = math.clamp(position, 0, 1)
	if param.Log then
		return param.Min * (param.Max / param.Min) ^ clamped
	end
	return param.Min + (param.Max - param.Min) * clamped
end

-- One wheel notch: 0.5 dB, or 1% of the travel
local function step(param: Param, value: number, direction: number): number
	if param.Unit == "dB" then
		return math.clamp(value + direction * 0.5, param.Min, param.Max)
	end
	return valueAt(param, positionOf(param, value) + direction * 0.01)
end

-- The parameters to show for an insert instance: those it has, numeric
local function forInstance(instance: Instance): { Param }
	local shown = {}
	local candidates: { Param } = BY_CLASS[instance.ClassName] or {}
	for _, param in candidates do
		local ok, value = pcall(function()
			return (instance :: any)[param.Name]
		end)
		if ok and typeof(value) == "number" then
			table.insert(shown, param)
		end
	end
	return shown
end

return table.freeze({
	ForInstance = forInstance,
	Addable = ADDABLE,
	Format = format,
	PositionOf = positionOf,
	ValueAt = valueAt,
	Step = step,
})
