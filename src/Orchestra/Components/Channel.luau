--!strict

-- Import > Packages
local Dependencies = require("../Dependencies")
local t = Dependencies.t
local Trove = Dependencies.Trove

-- Import > Package
local Fader = require("./Fader")
local InsertChain = require("./InsertChain")
local Wire = require("./Wire")

---------------------------------------------------------------------
local Channel = {}
Channel.__index = Channel

--[=[
	@class Channel
	@tag Base

	A source made into a desk channel: its stream gets an insert chain, a fader and a mute stage, spliced in right after
	it. Made by [Orchestra:AdoptSource] when a source found on a bus (see [Orchestra:GetSources]) is first processed.

	```
	before:  stream → (the game's graph: effects, emitters, the bus)
	after:   stream → Inserts → Fader → Mute → (the same graph)
	```

	Every wire that left the stream now leaves the Mute stage, so the rest of the game's graph is untouched. Destroying
	the channel puts those wires back on the stream.
]=]

--[=[
	@prop Root Instance
	@within Channel
	@readonly

	The stream the channel was made from: an AudioPlayer, AudioDeviceInput or AudioTextToSpeech.
]=]

--[=[
	@prop Name string
	@within Channel
	@readonly
]=]

--[=[
	@prop Bus string
	@within Channel
	@readonly

	The bus it was found on.
]=]

--[=[
	@prop Channels "Mono" | "Stereo"
	@within Channel
	@readonly

	Mono or stereo, as declared when it was adopted.
]=]

--[=[
	@prop Inserts InsertChain
	@within Channel
	@readonly
]=]

--[=[
	@prop Fader Fader
	@within Channel
	@readonly

	The channel's own fader, between its inserts and its mute.
]=]

--[=[
	@prop Mute Fader
	@within Channel
	@readonly

	The mute stage: 1, or 0 while the channel is muted (by its own mute or another channel's solo). Driven by the desk.
]=]

--[=[
	@prop Out AudioFader
	@within Channel
	@readonly

	Where the channel's signal leaves: the Mute stage.
]=]

export type Props = {
	Name: string,
	Bus: string,
	Channels: ("Mono" | "Stereo")?,
}

local tNew = t.tuple(
	t.Instance,
	t.Instance,
	t.strictInterface({
		Name = t.string,
		Bus = t.string,
		Channels = t.optional(t.literal("Mono", "Stereo")),
	})
)

-- The wires leaving `instance`'s output pins
local function outgoingWires(instance: Instance): { Wire }
	local found: { Wire } = {}
	local ok, pins = pcall(function()
		return (instance :: any):GetOutputPins()
	end)
	for _, pin in if ok and typeof(pins) == "table" then pins else { "Output" } do
		local listed, wires = pcall(function()
			return (instance :: any):GetConnectedWires(pin)
		end)
		if listed and typeof(wires) == "table" then
			for _, wire in wires do
				if wire.SourceInstance == instance and not table.find(found, wire) then
					table.insert(found, wire)
				end
			end
		end
	end
	return found
end

--[=[
	@within Channel
	Splices a channel in after `root`. Use [Orchestra:AdoptSource], which registers it with the desk.

	@param root Instance -- The stream
	@param parent Instance -- Where the channel's folder is created
	@param props { Name: string, Bus: string, Channels: ("Mono" | "Stereo")? }
	@return Channel
]=]
function Channel.new(root: Instance, parent: Instance, props: Props)
	assert(tNew(root, parent, props))

	local self = {}
	self.Type = "Base"
	self.ClassName = "Channel"
	self.Root = root
	self.Name = props.Name
	self.Bus = props.Bus
	self.Channels = props.Channels or "Mono"

	self._trove = Trove.new()
	self._destroyed = false

	local folder = Instance.new("Folder")
	folder.Name = props.Name
	folder.Parent = parent
	self.Instance = folder

	self.Inserts = self._trove:Construct(InsertChain, folder, { Name = "Inserts" })
	self.Fader = self._trove:Construct(Fader, folder, { Name = "Fader" })
	self.Mute = self._trove:Construct(Fader, folder, { Name = "Mute" })
	self.Out = self.Mute.Instance

	self.Inserts.Routing:WireTo(self.Fader.In)
	self.Fader.Routing:WireTo(self.Mute.In)

	-- Move the stream's outgoing wires onto the channel, then feed the stream into it
	self._moved = outgoingWires(root)
	for _, wire in self._moved do
		wire.SourceInstance = self.Out
	end
	self._trove:Construct(Wire, folder, {
		SourceInstance = root,
		TargetInstance = self.Inserts.In,
		Name = "Stream -> Inserts",
	})

	self._trove:Add(folder)

	return setmetatable(self :: any, Channel)
end

function Channel:__tostring()
	return string.format("Channel<%s on %s>", self.Name, self.Bus)
end

--[=[
	@within Channel
	Removes the channel: the wires it took over go back on the stream, and its inserts, fader and mute are destroyed.
]=]
function Channel:Destroy()
	if self._destroyed then
		return
	end
	self._destroyed = true

	for _, wire in self._moved :: { Wire } do
		if wire.Parent and wire.SourceInstance == (self.Out :: Instance) then
			wire.SourceInstance = self.Root
		end
	end

	self._trove:Destroy()
end

return Channel
