--!strict
--[[
	Level taps for the desk's meters: an AudioAnalyzer wired off any audio instance, read every frame. The same way the
	test environment's debug panel meters a bus, done from the plugin so the game needs no metering code.

	The analyzers live in one folder the desk owns (SoundService.OrchestraDeskTaps) and go when the desk closes. A tap
	reads what leaves the instance's output pin: after a fader, the level after that fader.
]]

local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Dependencies = require(script.Parent.Parent.Dependencies)
local metering = Dependencies.metering
local volume = Dependencies.volume
local channelCount = Dependencies.channelCount

-- How long a mono/stereo check listens before giving up for now
local DETECT_FRAMES = 240

export type Reading = {
	-- dB relative to the meter reference (0 dB = -18 dBFS)
	Rms: number,
	Peak: number,
	-- Pk: the peak reached the warning level within the hold time
	PeakLit: boolean,
}

type Tap = {
	Analyzer: AudioAnalyzer,
	Source: Instance,
	Reading: Reading,
	LastWarning: number,
	Listeners: { (Reading) -> () },
}

local Taps = {}
Taps.__index = Taps

function Taps.new()
	local self = setmetatable({}, Taps)

	local folder = Instance.new("Folder")
	folder.Name = "OrchestraDeskTaps"
	folder.Parent = SoundService
	self._folder = folder
	self._taps = {} :: { [Instance]: Tap }

	self._connection = RunService.Heartbeat:Connect(function()
		self:_read()
	end)

	return self
end

local SILENT: Reading = { Rms = -math.huge, Peak = -math.huge, PeakLit = false }

function Taps._read(self: any)
	local now = os.clock()
	for source, tap in self._taps :: { [Instance]: Tap } do
		if not source.Parent then
			continue
		end

		local analyzer = tap.Analyzer
		local peak = metering.FromFullScale(volume.ToDecibels(analyzer.PeakLevel))
		if peak >= metering.PeakWarning - metering.Reference then
			tap.LastWarning = now
		end

		local reading: Reading = {
			Rms = metering.FromFullScale(volume.ToDecibels(analyzer.RmsLevel)),
			Peak = peak,
			PeakLit = now - tap.LastWarning < metering.PeakHold,
		}
		tap.Reading = reading

		for _, listener in tap.Listeners do
			listener(reading)
		end
	end
end

-- Calls `listener` every frame with the level leaving `source`. Returns a function that stops listening; the
-- analyzer goes when its last listener stops.
function Taps.listen(self: any, source: Instance, listener: (Reading) -> ()): () -> ()
	local taps = self._taps :: { [Instance]: Tap }
	local tap = taps[source]

	if not tap then
		local analyzer = Instance.new("AudioAnalyzer")
		analyzer.Name = source.Name
		analyzer.Parent = self._folder

		local wire = Instance.new("Wire")
		wire.SourceInstance = source
		wire.TargetInstance = analyzer
		wire.Parent = analyzer

		tap = {
			Analyzer = analyzer,
			Source = source,
			Reading = SILENT,
			LastWarning = -math.huge,
			Listeners = {},
		}
		taps[source] = tap
	end

	local current = tap :: Tap
	table.insert(current.Listeners, listener)

	return function()
		local index = table.find(current.Listeners, listener)
		if index then
			table.remove(current.Listeners, index)
		end
		if #current.Listeners == 0 and taps[source] == current then
			taps[source] = nil
			current.Analyzer:Destroy()
		end
	end
end

-- An analyzer with its spectrum on, for the EQ's RTA. The caller destroys it.
function Taps.spectrum(self: any, source: Instance): AudioAnalyzer
	local analyzer = Instance.new("AudioAnalyzer")
	analyzer.Name = source.Name .. ":Spectrum"
	analyzer.SpectrumEnabled = true
	analyzer.Parent = self._folder

	local wire = Instance.new("Wire")
	wire.SourceInstance = source
	wire.TargetInstance = analyzer
	wire.Parent = analyzer

	return analyzer
end

-- Listens to `source`'s left and right sides to tell mono from stereo (see Utility/channelCount), then calls `done`
-- with "Mono", "Stereo", or nil when there wasn't enough signal. Returns a function that stops listening early.
function Taps.detectChannels(self: any, source: Instance, done: (("Mono" | "Stereo")?) -> ()): () -> ()
	local probe = Instance.new("Folder")
	probe.Name = source.Name .. ":Channels"
	probe.Parent = self._folder

	local splitter = Instance.new("AudioChannelSplitter")
	splitter.Layout = Enum.AudioChannelLayout.Stereo
	splitter.Parent = probe
	local left = Instance.new("AudioAnalyzer")
	left.Parent = probe
	local right = Instance.new("AudioAnalyzer")
	right.Parent = probe

	local function wire(from: Instance, to: Instance, pin: string?)
		local w = Instance.new("Wire")
		w.SourceInstance = from
		w.TargetInstance = to
		if pin then
			w.SourceName = pin
		end
		w.Parent = probe
	end
	wire(source, splitter)
	wire(splitter, left, "Left")
	wire(splitter, right, "Right")

	local lefts, rights = {}, {}
	local connection: RBXScriptConnection? = nil
	local finished = false

	local function finish(result: ("Mono" | "Stereo")?)
		if finished then
			return
		end
		finished = true
		if connection then
			connection:Disconnect()
		end
		probe:Destroy()
		done(result)
	end

	connection = RunService.Heartbeat:Connect(function()
		table.insert(lefts, left.RmsLevel)
		table.insert(rights, right.RmsLevel)
		if #lefts % 10 == 0 then
			local result: ("Mono" | "Stereo")? = channelCount.Classify(lefts, rights) :: any
			if result then
				finish(result)
				return
			end
		end
		if #lefts >= DETECT_FRAMES then
			finish(nil)
		end
	end)

	return function()
		if not finished then
			finished = true
			if connection then
				connection:Disconnect()
			end
			probe:Destroy()
		end
	end
end

function Taps.Destroy(self: any)
	self._connection:Disconnect()
	self._folder:Destroy()
	table.clear(self._taps)
end

return Taps
