--!strict
--[[
	Finds the sources that feed a mix bus, from the audio graph the game already built.

	A sound reaches a bus two ways:
	- 3D: through an AudioEmitter whose AudioInteractionGroup is the bus name; the bus's listener hears it
	- 2D: wired straight into the bus's inserts (Orchestra.Inserts[bus].In)

	From each of those, the wires are followed back (through effects, faders, splitters, anything) to the streams that
	start the sound: AudioPlayer, AudioDeviceInput (a mic) or AudioTextToSpeech. Each stream is one source, however many
	emitters it reaches: a player split into a left and a right emitter is still one source. Listeners are where other
	buses begin, so the walk stops there.

	Discovery only reads the graph; it changes nothing.
]]

export type Kind = "Player" | "Mic input" | "TTS"
export type Space = "2D" | "3D"

export type Source = {
	-- The stream that starts the sound
	Root: Instance,
	Name: string,
	Kind: Kind,
	-- 3D when it reaches the bus through an emitter (heard in the world), 2D when wired straight in
	Space: Space,
	Emitters: { AudioEmitter },
}

local KINDS: { [string]: Kind } = {
	AudioPlayer = "Player",
	AudioDeviceInput = "Mic input",
	AudioTextToSpeech = "TTS",
}

-- Names Roblox gives new instances: a source called this shows its parent's name instead
local DEFAULT_NAMES = { AudioPlayer = true, AudioDeviceInput = true, AudioTextToSpeech = true }

local function inputPins(instance: Instance): { string }
	local ok, pins = pcall(function()
		return (instance :: any):GetInputPins()
	end)
	return if ok and typeof(pins) == "table" then pins else {}
end

local function wiresInto(instance: Instance, pin: string): { Wire }
	local ok, wires = pcall(function()
		return (instance :: any):GetConnectedWires(pin)
	end)
	return if ok and typeof(wires) == "table" then wires else {}
end

-- The streams that feed `start`, walking back along every input wire. `skip` is left out (the bus's own listener)
local function rootsOf(start: Instance, skip: Instance?): { Instance }
	local roots: { Instance } = {}
	local visited: { [Instance]: boolean } = {}

	local function walk(instance: Instance)
		if visited[instance] or instance == skip then
			return
		end
		visited[instance] = true

		if KINDS[instance.ClassName] then
			table.insert(roots, instance)
			return
		end
		if instance:IsA("AudioListener") then
			return
		end

		for _, pin in inputPins(instance) do
			for _, wire in wiresInto(instance, pin) do
				local source = wire.SourceInstance
				if source then
					walk(source)
				end
			end
		end
	end

	walk(start)
	return roots
end

local function displayName(root: Instance): string
	if DEFAULT_NAMES[root.Name] and root.Parent then
		return root.Parent.Name
	end
	return root.Name
end

--[[
	The sources feeding `bus`. `emitterRoot` is searched for emitters (the workspace); `inserts` is the bus's insert
	chain input, for 2D sources; `listener` is the bus's own listener, left out. Sorted by name.
]]
local function discover(bus: string, emitterRoot: Instance, inserts: Instance?, listener: Instance?): { Source }
	local byRoot: { [Instance]: Source } = {}
	local order: { Source } = {}

	local function add(root: Instance, space: Space, emitter: AudioEmitter?)
		local found = byRoot[root]
		if not found then
			local created: Source = {
				Root = root,
				Name = displayName(root),
				Kind = KINDS[root.ClassName],
				Space = space,
				Emitters = {},
			}
			byRoot[root] = created
			table.insert(order, created)
			found = created
		end
		-- Heard in the world somewhere wins: a source reaching the bus both ways is 3D
		if space == "3D" then
			found.Space = "3D"
		end
		if emitter and not table.find(found.Emitters, emitter) then
			table.insert(found.Emitters, emitter)
		end
	end

	for _, descendant in emitterRoot:GetDescendants() do
		if descendant:IsA("AudioEmitter") and descendant.AudioInteractionGroup == bus then
			for _, root in rootsOf(descendant) do
				add(root, "3D", descendant)
			end
		end
	end

	if inserts then
		for _, root in rootsOf(inserts, listener) do
			add(root, "2D", nil)
		end
	end

	table.sort(order, function(a, b)
		return a.Name < b.Name
	end)
	return order
end

return discover
