--!strict
--[[
	Walks the audio graph the game built, along its wires. Reads only; changes nothing. Used by discover (back from a
	bus to its streams) and by source channels (forward from a stream to its bus).

	No requires: discover.spec loads this through discover, and Jest 3.10 doesn't support require-by-string.
]]

-- The streams that start a sound
local STREAMS = {
	AudioPlayer = true,
	AudioDeviceInput = true,
	AudioTextToSpeech = true,
}

local function pins(instance: Instance, method: "GetInputPins" | "GetOutputPins"): { string }
	local ok, found = pcall(function()
		return (instance :: any)[method](instance)
	end)
	return if ok and typeof(found) == "table" then found else {}
end

local function wiresOn(instance: Instance, pin: string): { Wire }
	local ok, wires = pcall(function()
		return (instance :: any):GetConnectedWires(pin)
	end)
	return if ok and typeof(wires) == "table" then wires else {}
end

local trace = {}

trace.STREAMS = STREAMS

-- The streams that feed `start`, walking back along every input wire. `skip` is left out (a bus's own listener)
function trace.rootsOf(start: Instance, skip: Instance?): { Instance }
	local roots: { Instance } = {}
	local visited: { [Instance]: boolean } = {}

	local function walk(instance: Instance)
		if visited[instance] or instance == skip then
			return
		end
		visited[instance] = true

		if STREAMS[instance.ClassName] then
			table.insert(roots, instance)
			return
		end
		if instance:IsA("AudioListener") then
			return
		end

		for _, pin in pins(instance, "GetInputPins") do
			for _, wire in wiresOn(instance, pin) do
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

--[[
	The bus `root` plays through, walking forward along every output wire: through an AudioEmitter whose
	AudioInteractionGroup is a bus (3D), or into a bus's inserts (2D). `inserts` maps each bus to its insert chain's
	input. 3D wins when it reaches a bus both ways. Returns nil when it reaches no bus, for example before it's wired.
]]
function trace.busOf(root: Instance, inserts: { [string]: Instance }): (string?, ("2D" | "3D")?)
	local busByInput: { [Instance]: string } = {}
	for bus, input in inserts do
		busByInput[input] = bus
	end

	local visited: { [Instance]: boolean } = {}
	local found3D: string? = nil
	local found2D: string? = nil

	local function walk(instance: Instance)
		if visited[instance] then
			return
		end
		visited[instance] = true

		if instance:IsA("AudioEmitter") then
			local group = instance.AudioInteractionGroup
			if inserts[group] and not found3D then
				found3D = group
			end
			return
		end
		local bus = busByInput[instance]
		if bus then
			found2D = found2D or bus
			return
		end
		if instance:IsA("AudioListener") then
			return
		end

		for _, pin in pins(instance, "GetOutputPins") do
			for _, wire in wiresOn(instance, pin) do
				local target = wire.TargetInstance
				if wire.SourceInstance == instance and target then
					walk(target)
				end
			end
		end
	end

	walk(root)
	if found3D then
		return found3D, "3D"
	elseif found2D then
		return found2D, "2D"
	end
	return nil, nil
end

-- The emitters `root` reaches, walking forward along every output wire
function trace.emittersOf(root: Instance): { AudioEmitter }
	local found: { AudioEmitter } = {}
	local visited: { [Instance]: boolean } = {}

	local function walk(instance: Instance)
		if visited[instance] then
			return
		end
		visited[instance] = true

		if instance:IsA("AudioEmitter") then
			table.insert(found, instance)
			return
		end
		if instance:IsA("AudioListener") then
			return
		end

		for _, pin in pins(instance, "GetOutputPins") do
			for _, wire in wiresOn(instance, pin) do
				local target = wire.TargetInstance
				if wire.SourceInstance == instance and target then
					walk(target)
				end
			end
		end
	end

	walk(root)
	return found
end

return table.freeze(trace)
