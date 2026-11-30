--!strict

-- Roblox Services
local TweenService = game:GetService("TweenService")

-- Import > Packages
local Dependencies = require("./Dependencies")
local t = Dependencies.t
local Promise = Dependencies.Promise
local Trove = Dependencies.Trove

-- Import > Package
local resolve = require("@self/resolve")
local layers = require("@self/layers")
local diff = require("@self/diff")
local edit = require("@self/edit")
local detectPlatform = require("./Utility/detectPlatform")
local ids = require("./Sources/ids")
local Enums = require("./Enums")

export type Definition = resolve.Definition
export type Resolved = resolve.Resolved
export type ResolvedInsert = resolve.ResolvedInsert
export type InsertEntry = resolve.InsertEntry
export type Transition = resolve.Transition
export type Platform = detectPlatform.Platform
export type Changes = edit.Changes

-- How long a chain fades out (and back in) while its inserts are rebuilt
local DIP_TIME = 0.05

-- Properties a preset can't set on an insert: the chain owns these
local RESERVED_PROPS = { Name = true, Parent = true, Archivable = true }

-- Names a preset can't have: `Main` is the Main layer's chain key, and `Devices` is the module in a presets folder
-- that picks each device type's active preset
local RESERVED_NAMES = { Main = true, Devices = true }

-- The module RegisterFolder reads the active preset per device type from
local DEVICES_MODULE = "Devices"

-- t
local tVolume = t.numberConstrained(0, 3)
local function tInsertType(value: any): (boolean, string?)
	if Enums.Effect:BelongsTo(value) or Enums.Transform:BelongsTo(value) then
		return true
	end

	return false, "Effect must be an Enums.Effect or Enums.Transform item"
end
local tInsertEntry = t.strictInterface({
	Id = t.string,
	Effect = t.optional(tInsertType),
	Props = t.optional(t.map(t.string, t.any)),
	Bypass = t.optional(t.boolean),
	Remove = t.optional(t.literal(true)),
	After = t.optional(t.string),
})
local tTransition = t.strictInterface({
	Time = t.optional(t.numberMin(0)),
	EasingStyle = t.optional(t.enum(Enum.EasingStyle)),
	EasingDirection = t.optional(t.enum(Enum.EasingDirection)),
})
local tGain = t.strictInterface({
	Volume = t.optional(tVolume),
	Inserts = t.optional(t.array(tInsertEntry)),
	Transition = t.optional(tTransition),
})
local function tSourceId(value: any): (boolean, string?)
	if ids.isValid(value) then
		return true
	end

	return false,
		string.format("%q isn't a source ID (a name and a 5-letter code, like Footsteps-KAFMR)", tostring(value))
end
local tSource = t.strictInterface({
	Name = t.optional(t.string),
	Volume = t.optional(tVolume),
	Inserts = t.optional(t.array(tInsertEntry)),
	Transition = t.optional(tTransition),
})
local tPlatform = t.literal("Mobile", "Desktop", "Console")
local tDefinition = t.strictInterface({
	Name = t.string,
	Extends = t.optional(t.string),
	Device = t.optional(tPlatform),
	Transition = t.optional(tTransition),
	Buses = t.optional(t.map(t.string, tGain)),
	Main = t.optional(tGain),
	Sources = t.optional(t.map(tSourceId, tSource)),
})
local tDevices = t.strictInterface({
	Mobile = t.optional(t.string),
	Desktop = t.optional(t.string),
	Console = t.optional(t.string),
})
local tPush = t.tuple(
	t.string,
	t.optional(t.strictInterface({
		Priority = t.optional(t.number),
	}))
)

-- Copies a gain and its insert entries. Effect items are kept by reference: they're compared by identity
local function copyGain(gain: resolve.Gain): resolve.Gain
	local copy = table.clone(gain)

	if gain.Transition then
		copy.Transition = table.clone(gain.Transition)
	end

	if gain.Inserts then
		local inserts = {}
		for _, entry in gain.Inserts do
			local entryCopy = table.clone(entry)
			if entry.Props then
				entryCopy.Props = table.clone(entry.Props)
			end
			table.insert(inserts, entryCopy)
		end
		copy.Inserts = inserts
	end

	return copy
end

-- Copies a definition so later changes to the caller's table don't leak in
local function copyDefinition(definition: Definition): Definition
	local copy = table.clone(definition)

	if definition.Transition then
		copy.Transition = table.clone(definition.Transition)
	end

	if definition.Main then
		copy.Main = copyGain(definition.Main)
	end

	if definition.Buses then
		local buses = {}
		for bus, gain in definition.Buses do
			buses[bus] = copyGain(gain)
		end
		copy.Buses = buses
	end

	if definition.Sources then
		local sources = {}
		for id, gain in definition.Sources do
			sources[id] = copyGain(gain)
		end
		copy.Sources = sources
	end

	return copy
end

-- Copies a resolved mix. Effect items are kept by reference
local function copyResolvedGain(gain: resolve.ResolvedGain): resolve.ResolvedGain
	local inserts = {}
	for _, insert in gain.Inserts do
		table.insert(inserts, {
			Id = insert.Id,
			Effect = insert.Effect,
			Props = table.clone(insert.Props),
			Sources = table.clone(insert.Sources),
			AddedBy = insert.AddedBy,
		})
	end

	local transitionSources = {}
	for field, source in gain.Sources.Transition do
		transitionSources[field] = table.clone(source)
	end

	return {
		Name = gain.Name,
		Volume = gain.Volume,
		Inserts = inserts,
		Transition = table.clone(gain.Transition),
		BusTransition = table.clone(gain.BusTransition),
		Sources = { Volume = gain.Sources.Volume, Name = gain.Sources.Name, Transition = transitionSources },
	}
end

local function copyResolved(resolved: Resolved): Resolved
	local buses = {}
	for bus, gain in resolved.Buses do
		buses[bus] = copyResolvedGain(gain)
	end

	local sources = {}
	for id, gain in resolved.Sources do
		sources[id] = copyResolvedGain(gain)
	end

	return {
		Layers = table.clone(resolved.Layers),
		Buses = buses,
		Main = copyResolvedGain(resolved.Main),
		Sources = sources,
		Transition = table.clone(resolved.Transition),
		LayerTransition = table.clone(resolved.LayerTransition),
		LayerTransitionSources = table.clone(resolved.LayerTransitionSources),
	}
end

---------------------------------------------------------------------
-- Insert properties

-- The Roblox class an Effect or Transform item creates, for example Enums.Effect.Reverb -> AudioReverb
local function classNameOf(effect: any): string
	return "Audio" .. effect.Name
end

-- One unparented instance per class, to read property names and default values from
local templates: { [string]: Instance } = {}

-- Returns whether the class has the property, and its default value
local function defaultOf(className: string, key: string): (boolean, any)
	local template = templates[className]
	if not template then
		template = Instance.new(className :: any)
		templates[className] = template
	end

	return pcall(function()
		return (template :: any)[key]
	end)
end

-- Errors if a property doesn't exist on the insert's class, is reserved, or gets a value of the wrong type
local function checkProps(effect: any, props: { [string]: any }, context: string)
	local className = classNameOf(effect)

	for key, value in props do
		if RESERVED_PROPS[key] then
			error(string.format("%s: '%s' can't be set by a preset", context, key), 0)
		end

		local exists, default = defaultOf(className, key)
		if not exists then
			error(string.format("%s: %s has no property '%s'", context, className, key), 0)
		end

		if typeof(value) ~= typeof(default) then
			error(
				string.format("%s: %s.%s takes a %s, got a %s", context, className, key, typeof(default), typeof(value)),
				0
			)
		end
	end
end

-- Register-time checks on one insert list: unique Ids, and the props of entries that name their Effect
local function checkEntries(entries: { InsertEntry }, presetName: string, where: string)
	local seen = {}

	for _, entry in entries do
		local context = string.format("Preset '%s', %s, insert '%s'", presetName, where, entry.Id)

		if seen[entry.Id] then
			error(string.format("%s: Id is listed twice", context), 0)
		end
		seen[entry.Id] = true

		if entry.Effect and entry.Props then
			checkProps(entry.Effect, entry.Props, context)
		end
	end
end

---------------------------------------------------------------------
local Presets = {}
Presets.__index = Presets

--[=[
	@class Presets
	@tag Engine

	Presets describe a mix as data: a volume and a list of inserts (effects and transforms) per mix bus and for the
	Main layer. Reached through `Orchestra.Presets`.

	The active mix is merged from these layers, later ones winning:

	1. The **platform preset**: picked for the detected [Presets.Platform] (`Mobile`, `Desktop` or `Console`). By
	default that's the preset with the platform's name, falling back to `Base`; `Orchestra:Start({ Presets = ... })`
	maps platforms to other names.
	2. The **output profile**: a preset the player picks in settings, such as `Headphones`, see
	[Presets:SetOutputProfile].
	3. The **snapshots**: temporary states the game pushes and pops, such as `PauseMenu` or `Underwater`, see
	[Presets:Push]. Lowest `Priority` first, so the highest wins.

	A preset can `Extends` another: the parent is merged first. Anything no layer sets stays at volume 1, with no
	inserts.

	A device type can have several presets. `Device = "Mobile"` marks a preset as one of Mobile's, and the active one
	is picked by [Presets:SetDevicePreset], the [Orchestra:Start] mapping, or a presets folder's `Devices` module (see
	[Presets:RegisterFolder]). `Main` and `Devices` can't be preset names.

	```lua
	local Effect = Orchestra.Enums.Effect
	local Transform = Orchestra.Enums.Transform

	Orchestra.Presets:Register({
		Name = "Base",
		Transition = { Time = 0.5 },
		Buses = {
			Music = { Volume = 0.8, Inserts = {
				{ Id = "Tone", Effect = Effect.Equalizer, Props = { LowGain = 0 } },
			} },
		},
		Main = { Inserts = {
			{ Id = "Glue", Effect = Effect.Compressor, Props = { Ratio = 2 } },
			{ Id = "Ceiling", Effect = Transform.Limiter },
		} },
	})

	Orchestra.Presets:Register({
		Name = "Mobile",
		Extends = "Base",
		Buses = {
			Music = { Inserts = { { Id = "Tone", Props = { LowGain = -6 } } } },
		},
		Main = { Inserts = {
			{ Id = "Glue", Props = { Ratio = 4 } },
			{ Id = "Presence", Effect = Effect.Equalizer, After = "Glue", Props = { MidGain = 2 } },
		} },
	})

	Orchestra:Start() -- applies Mobile on phones, Base elsewhere
	```

	**Inserts** merge by `Id`. Each entry is `{ Id, Effect?, Props?, Bypass?, Remove?, After? }`:

	- A new `Id` adds an insert: `Effect` is an [Enums.Effect] or [Enums.Transform] item, `Props` are properties of
	its instance (`AudioEqualizer`, `AudioLimiter`, ...), placed after the insert named by `After` or at the end.
	- A known `Id` changes its `Props`, or turns it off with `Bypass = true` (the instance's `Bypass` property).
	- `Remove = true` takes it out.
	- An insert keeps the type and position it was added with. To change either, remove it and add a new `Id`.

	**Sources** set the mix of the game's own sounds, by source ID (see [Sources]): `Sources = { ["Footsteps-KAFMR"] =
	{ Name = "Footsteps", Volume = 0.8, Inserts = { ... } } }`. They layer like buses, and `Name` is what the desk
	shows. Every stream of a source shares its mix. A source no layer mentions keeps the sound as the game made it.

	**Transitions** can be set on a preset (`Transition`), on one of its buses or Main (`Buses.Music.Transition`),
	and as a default in [Orchestra:Start]. For each bus the most specific wins: the bus's own, then the layer's, then
	the default, then 0.5 seconds. Each field (`Time`, `EasingStyle`, `EasingDirection`) resolves on its own.

	When the mix changes, numeric properties tween over the bus's transition; other properties switch when it ends. If the
	inserts themselves change, the chain fades out for 0.05 seconds, is rebuilt, and fades back in. Inserts are reused
	by `Id`, and a property no layer sets anymore goes back to its default.

	Presets own the mix bus Faders, Master, and the inserts they create. Use [Orchestra:SetPlayerVolume] for player
	settings, and your own Faders for game logic. Inserts you add to a chain yourself stay after the preset's.
]=]

--[=[
	@prop Platform "Mobile" | "Desktop" | "Console" | nil
	@within Presets
	@readonly

	The platform whose preset is applied. Detected by [Orchestra:Start] unless forced; `nil` before that.
]=]

--[=[
	@prop OutputProfile string?
	@within Presets
	@readonly

	The active output profile, see [Presets:SetOutputProfile].
]=]

--[=[
	@prop Changed RBXScriptSignal
	@within Presets
	@readonly

	Fires after the mix is applied (at Start, and on every change), when the new mix starts tweening, not when the
	tweens end. It passes nothing: call [Presets:GetResolved] for the mix.
]=]

--[=[
	@class SnapshotHandle
	@tag Engine

	A pushed snapshot, returned by [Presets:Push].
]=]

--[=[
	@prop Name string
	@within SnapshotHandle
	@readonly

	The snapshot's preset name.
]=]

--[=[
	@prop Priority number
	@within SnapshotHandle
	@readonly

	Its priority: higher priorities are merged later, so they win.
]=]

--[=[
	@prop Active boolean
	@within SnapshotHandle
	@readonly

	Whether it's still pushed.
]=]

--[=[
	@prop Applied Promise
	@within SnapshotHandle
	@readonly

	Resolves when the push has finished tweening; right away before [Orchestra:Start].
]=]

--[=[
	@function Pop
	@within SnapshotHandle

	Takes the snapshot out of the mix and tweens back. Popping twice does nothing.

	@return Promise -- Resolves when the tweens complete
]=]

type SnapshotEntry = layers.Snapshot & {
	Handle: any,
}

function Presets.new(engine: any)
	local self = {}
	self.ClassName = "Presets"

	self._engine = engine
	self._registry = {} :: { [string]: Definition }
	self._platformPresets = {} :: { [string]: string }
	-- The active preset per device type from a presets folder's Devices module, and from SetDevicePreset
	self._devices = {} :: { [string]: string }
	self._deviceOverrides = {} :: { [string]: string }
	-- The ModuleScript each preset was registered from, by name (RegisterFolder only)
	self._sources = {} :: { [string]: ModuleScript }
	self._devicesSource = nil :: ModuleScript?
	-- The global default transition, from Orchestra:Start
	self._globalTransition = nil :: Transition?
	-- The open edit session, see Presets:Edit
	self._session = nil :: any
	-- The goal each Fader was last sent to, by Fader, so re-applying doesn't restart running tweens
	self._applied = setmetatable({} :: { [any]: number }, { __mode = "k" })
	self._resolved = nil :: Resolved?
	self._started = false
	-- The inserts each chain got from presets, by chain key (a bus name, or Main): see _applyInserts
	self._chains = {} :: { [string]: ChainState }

	-- Pushed snapshots, in push order
	self._snapshots = {} :: { SnapshotEntry }
	self._pushCount = 0

	self._changedEvent = Instance.new("BindableEvent")
	self.Changed = self._changedEvent.Event

	self.Platform = nil :: Platform?
	self.OutputProfile = nil :: string?

	return setmetatable(self :: any, Presets)
end

function Presets:__tostring()
	return string.format("Presets<%s, %s>", tostring(self.Platform), tostring(self.OutputProfile))
end

--[=[
	@within Presets
	Registers a preset, replacing any preset with the same name. Errors if the definition is malformed: an unknown
	field, a volume outside 0 - 3, an insert `Id` listed twice in one list, or a property its `Effect` doesn't have.
	Bus names, `Extends`, and the merge rules for inserts are checked when the preset is applied.

	After [Orchestra:Start], the mix is applied again, so re-registering a preset updates the live mix. If the new mix
	doesn't resolve (for example an override names a property its insert doesn't have), the previous definition is put
	back, the live mix is left as it was, and it errors. [Presets:SetPlatform] and [Presets:SetOutputProfile] do the
	same.

	@param definition { Name: string, Extends: string?, Transition: { Time: number?, EasingStyle: Enum.EasingStyle?, EasingDirection: Enum.EasingDirection? }?, Buses: { [string]: { Volume: number?, Inserts: { InsertEntry }? } }?, Main: { Volume: number?, Inserts: { InsertEntry }? }? }
]=]
function Presets:Register(definition: Definition)
	self:_registerAll({ definition }, "Presets:Register")

	-- Registered from code now, not from a module
	if typeof(definition) == "table" then
		self._sources[definition.Name] = nil
	end
end

--[=[
	@within Presets
	Registers every preset in a folder: each ModuleScript returns one preset definition. A preset without a `Name` is
	named after its ModuleScript. Folders inside `folder` are searched too; ModuleScripts inside a ModuleScript are
	left alone, so a preset module can keep helpers as children.

	```
	ReplicatedStorage
	└─ Presets
	   ├─ Base          -- return { Buses = { ... } }
	   ├─ Mobile        -- return { Extends = "Base", ... }
	   └─ Snapshots
	      └─ PauseMenu
	```

	```lua
	Orchestra.Presets:RegisterFolder(ReplicatedStorage.Presets)
	Orchestra:Start()
	```

	A ModuleScript named `Devices` directly in `folder` isn't a preset: it picks the active preset per device type,
	for device types with more than one preset. It returns `{ Mobile: string?, Desktop: string?, Console: string? }`.
	A device type it leaves out uses the preset named after it, then `Base`. The [Orchestra:Start] mapping and
	[Presets:SetDevicePreset] beat it.

	```lua
	-- Presets/Devices
	return { Mobile = "Mobile Loud" }
	```

	Every preset is checked before any is registered, and after [Orchestra:Start] the mix is applied once, after all
	of them are in. If one fails (a module errors or returns something else than a table, a definition is malformed, two
	modules use the same name, or the new mix doesn't resolve), none are kept and it errors.

	@param folder Instance
	@return { string } -- The names registered, in the order the modules were found
]=]
function Presets:RegisterFolder(folder: Instance): { string }
	assert(t.Instance(folder))

	local modules: { ModuleScript } = {}
	local devicesModule = folder:FindFirstChild(DEVICES_MODULE)
	if devicesModule and not devicesModule:IsA("ModuleScript") then
		devicesModule = nil
	end

	local function collect(parent: Instance)
		local children = parent:GetChildren()
		table.sort(children, function(a, b)
			return a.Name < b.Name
		end)

		for _, child in children do
			if child == devicesModule then
				continue
			elseif child:IsA("ModuleScript") then
				table.insert(modules, child)
			elseif child:IsA("Folder") then
				collect(child)
			end
		end
	end
	collect(folder)

	local function load(module: ModuleScript): any
		local loaded, result = pcall(require :: any, module)
		if not loaded then
			error(
				string.format("Presets:RegisterFolder - %s failed to load: %s", module:GetFullName(), tostring(result)),
				3
			)
		end

		if typeof(result) ~= "table" then
			error(
				string.format(
					"Presets:RegisterFolder - %s must return a table, got a %s",
					module:GetFullName(),
					typeof(result)
				),
				3
			)
		end

		return result
	end

	local definitions: { Definition } = {}
	local sources: { [string]: ModuleScript } = {}
	for _, module in modules do
		local definition = table.clone(load(module))
		if definition.Name == nil then
			definition.Name = module.Name
		end
		table.insert(definitions, definition)
		if typeof(definition.Name) == "string" then
			sources[definition.Name] = module
		end
	end

	local devices = nil
	if devicesModule then
		devices = table.clone(load(devicesModule :: ModuleScript))
		local ok, message = tDevices(devices)
		if not ok then
			error(string.format("Presets:RegisterFolder - %s: %s", devicesModule:GetFullName(), tostring(message)), 2)
		end
	end

	self:_registerAll(definitions, "Presets:RegisterFolder", devices)

	for name, module in sources do
		self._sources[name] = module
	end
	if devicesModule then
		self._devicesSource = devicesModule
	end

	local names = {}
	for _, definition in definitions do
		table.insert(names, definition.Name)
	end
	return names
end

-- Checks a definition: its shape (t), unique insert Ids, and the props of inserts that name their Effect
local function validateDefinition(definition: any): string?
	local ok, message = tDefinition(definition)
	if not ok then
		local name = if typeof(definition) == "table" and typeof(definition.Name) == "string"
			then definition.Name
			else "?"
		return string.format("Invalid preset '%s': %s", name, tostring(message))
	end

	if RESERVED_NAMES[definition.Name] then
		return string.format("'%s' is reserved and can't be a preset name", definition.Name)
	end

	local checked, checkError = pcall(function()
		if definition.Buses then
			for bus, gain in definition.Buses do
				if gain.Inserts then
					checkEntries(gain.Inserts, definition.Name, string.format("bus '%s'", bus))
				end
			end
		end

		if definition.Main and definition.Main.Inserts then
			checkEntries(definition.Main.Inserts, definition.Name, "Main")
		end

		if definition.Sources then
			for id, gain in definition.Sources do
				if gain.Inserts then
					checkEntries(gain.Inserts, definition.Name, string.format("source '%s'", id))
				end
			end
		end
	end)

	return if checked then nil else tostring(checkError)
end

-- Registers definitions all or nothing: each is checked first, then all are stored, and after Start the mix is
-- applied once. If that fails, every previous definition is put back.
function Presets:_registerAll(definitions: { Definition }, context: string, devices: { [string]: string }?)
	local seen: { [string]: boolean } = {}
	for _, definition in definitions do
		local problem = validateDefinition(definition)
		if problem then
			error(string.format("%s - %s", context, problem), 3)
		end

		if seen[definition.Name] then
			error(string.format("%s - Preset '%s' is defined twice", context, definition.Name), 3)
		end
		seen[definition.Name] = true
	end

	-- What each name held before (nil: it wasn't registered), so a restore can put it back
	local registry: { [string]: Definition? } = self._registry
	local previous: { { Name: string, Definition: Definition? } } = {}
	for _, definition in definitions do
		table.insert(previous, { Name = definition.Name, Definition = registry[definition.Name] })
		registry[definition.Name] = table.freeze(copyDefinition(definition))
	end

	local previousDevices = self._devices

	local function restore()
		for _, entry in previous do
			registry[entry.Name] = entry.Definition
		end
		self._devices = previousDevices
	end

	if devices then
		for device, name in devices do
			local definition = registry[name]
			local problem = if not definition
				then string.format("the Devices module names unknown preset '%s' for %s", name, device)
				elseif definition.Device and definition.Device ~= device then string.format(
					"the Devices module makes '%s' the %s preset, but it's a %s preset",
					name,
					device,
					definition.Device
				)
				else nil

			if problem then
				restore()
				error(string.format("%s - %s", context, problem), 3)
			end
		end

		self._devices = table.clone(devices)
	end

	if self._started then
		self:_applyOrRestore(restore, context, nil, 4)
	end
end

-- Applies the mix with tweens. If the new mix doesn't resolve, `restore` undoes the change that caused it and the
-- error is raised: the live mix is untouched, since every check runs before anything changes
function Presets:_applyOrRestore(
	restore: () -> (),
	context: string,
	override: TransitionOverride?,
	level: number?,
	instant: boolean?
)
	local ok, result = pcall(self._apply, self, instant == true, override)
	if not ok then
		restore()
		error(string.format("%s - %s", context, tostring(result)), level or 3)
	end

	return result
end

--[=[
	@within Presets
	Returns whether a preset with this name is registered.

	@param name string
	@return boolean
]=]
function Presets:Has(name: string): boolean
	return self._registry[name] ~= nil
end

--[=[
	@within Presets
	Returns the preset names that make up the mix, in merge order, before `Extends` chains are expanded: the platform
	preset (if any), the output profile (if any), then the snapshots.

	@return { string }
]=]
function Presets:GetLayers(): { string }
	return layers(self:_platformPresetName(), self.OutputProfile, self._snapshots)
end

--[=[
	@within Presets
	Pushes a snapshot: a preset merged on top of everything else until it's popped, for a temporary state such as a
	pause menu or being underwater. Higher `Priority` wins (default 0); on a tie, the later push wins. Pushing a
	snapshot that's already pushed keeps one copy in the mix, at the highest place.

	The push and the pop tween over the snapshot's own `Transition` when it sets one, otherwise over the mix's.
	Before [Orchestra:Start], the snapshot waits and is applied by Start. Errors if no preset has that name, or the
	new mix doesn't resolve (the snapshot is then not pushed).

	A snapshot is usually a small preset without `Extends`: extending `Base` would merge Base over the platform
	preset again.

	```lua
	local paused = Orchestra.Presets:Push("PauseMenu", { Priority = 10 })
	-- later
	paused:Pop()
	```

	@param name string -- A registered preset
	@param options { Priority: number? }?
	@return SnapshotHandle
]=]
function Presets:Push(name: string, options: { Priority: number? }?)
	assert(tPush(name, options))

	if not self._registry[name] then
		error(string.format("Presets:Push - Unknown preset '%s'", name), 2)
	end

	local order: number = (self._pushCount :: number) + 1
	self._pushCount = order

	local handle = {
		Name = name,
		Priority = if options and options.Priority then options.Priority else 0,
		Active = true,
		Applied = nil :: any,
	}

	local entry: SnapshotEntry = {
		Name = name,
		Priority = handle.Priority,
		Order = order,
		Handle = handle,
	}

	local function remove()
		local index = table.find(self._snapshots, entry)
		if index then
			table.remove(self._snapshots, index)
		end
	end

	function handle.Pop(_self: any)
		if not handle.Active then
			return Promise.resolve()
		end

		handle.Active = false
		remove()

		if not self._started then
			return Promise.resolve()
		end

		return self:_applyOrRestore(function()
			handle.Active = true
			table.insert(self._snapshots, entry)
		end, "SnapshotHandle:Pop", self:_transitionOf(name))
	end

	table.insert(self._snapshots, entry)

	if self._started then
		handle.Applied = self:_applyOrRestore(function()
			handle.Active = false
			remove()
		end, "Presets:Push", self:_transitionOf(name))
	else
		handle.Applied = Promise.resolve()
	end

	return handle
end

--[=[
	@within Presets
	Returns the pushed snapshots, in merge order (the last one wins).

	@return { { Name: string, Priority: number } }
]=]
function Presets:GetSnapshots(): { { Name: string, Priority: number } }
	-- A snapshot pushed more than once is listed once, with the highest priority it was pushed with
	local highest: { [string]: number } = {}
	for _, entry in self._snapshots do
		highest[entry.Name] = math.max(highest[entry.Name] or -math.huge, entry.Priority)
	end

	local result = {}
	for _, name in layers(nil, nil, self._snapshots) do
		table.insert(result, { Name = name, Priority = highest[name] })
	end
	return result
end

export type TransitionOverride = {
	Layer: Transition?,
	Buses: { [string]: Transition },
	Main: Transition?,
}

-- The transitions a preset sets itself, merged up its Extends chain (the preset's own fields win), or nil if it sets
-- none: its layer Transition, and each bus's and Main's own Transition. A snapshot's push and pop tween with these.
function Presets:_transitionOf(name: string): TransitionOverride?
	local override: TransitionOverride = { Buses = {} }
	local found = false
	local current: string? = name
	local visited: { [string]: boolean } = {}

	-- Fields already set by a preset further down the chain win
	local function fill(target: { [string]: any }?, source: Transition?): { [string]: any }?
		if not source then
			return target
		end

		found = true
		local result = target or {}
		for key, value in source :: any do
			if result[key] == nil then
				result[key] = value
			end
		end
		return result
	end

	while current and not visited[current] do
		visited[current] = true

		local definition = self._registry[current]
		if not definition then
			break
		end

		override.Layer = fill(override.Layer :: any, definition.Transition) :: any
		if definition.Main then
			override.Main = fill(override.Main :: any, definition.Main.Transition) :: any
		end
		if definition.Buses then
			for bus, gain in definition.Buses do
				override.Buses[bus] = fill(override.Buses[bus] :: any, gain.Transition) :: any
			end
		end

		current = definition.Extends
	end

	return if found then override else nil
end

--[=[
	@within Presets
	Returns the mix as last applied: the merged layers (with `Extends` chains expanded), every bus and the Main layer
	with its volume and inserts, every source a layer mentions (by source ID, with its `Name`), and the transition.
	`nil` before [Orchestra:Start]. The table is a copy.

	@return { Layers: { string }, Buses: { [string]: { Volume: number, Inserts: { { Id: string, Effect: EnumItem, Props: { [string]: any } } } } }, Main: { Volume: number, Inserts: { { Id: string, Effect: EnumItem, Props: { [string]: any } } } }, Sources: { [string]: { Name: string?, Volume: number, Inserts: { { Id: string, Effect: EnumItem, Props: { [string]: any } } } } }, Transition: { Time: number } }?
]=]
function Presets:GetResolved(): Resolved?
	local resolved = self._resolved
	if not resolved then
		return nil
	end

	return copyResolved(resolved)
end

--[=[
	@within Presets
	Switches to another platform's preset, tweening to the new mix. Before [Orchestra:Start], this forces the platform
	Start would otherwise detect.

	@param platform "Mobile" | "Desktop" | "Console"
	@return Promise -- Resolves when every tween completes; right away before Start
]=]
function Presets:SetPlatform(platform: Platform)
	assert(tPlatform(platform))

	local previous = self.Platform
	self.Platform = platform

	if not self._started then
		return Promise.resolve()
	end

	return self:_applyOrRestore(function()
		self.Platform = previous
	end, "Presets:SetPlatform")
end

--[=[
	@within Presets
	Sets the output profile: a preset merged on top of the platform preset, for a listening setup the player picks in
	settings (the output device can't be detected). Pass `nil` to clear it. Errors if no preset has that name.

	```lua
	Orchestra.Presets:SetOutputProfile(if settings.Headphones then "Headphones" else nil)
	```

	@param name string? -- A registered preset, or nil
	@return Promise -- Resolves when every tween completes; right away before Start
]=]
function Presets:SetOutputProfile(name: string?)
	assert(t.optional(t.string)(name))

	if name and not self._registry[name] then
		error(string.format("Presets:SetOutputProfile - Unknown preset '%s'", name), 2)
	end

	local previous = self.OutputProfile
	self.OutputProfile = name

	if not self._started then
		return Promise.resolve()
	end

	return self:_applyOrRestore(function()
		self.OutputProfile = previous
	end, "Presets:SetOutputProfile")
end

--[=[
	@within Presets
	Makes `name` the active preset for a device type, for this session: it beats the `Presets` mapping in
	[Orchestra:Start] and the presets folder's `Devices` module (see [Presets:RegisterFolder]). Pass `nil` to go back
	to those. Tweens to the new mix when it's the current platform.

	Errors if no preset has that name, or the preset's `Device` is another device type.

	@param device "Mobile" | "Desktop" | "Console"
	@param name string? -- A registered preset, or nil
	@return Promise -- Resolves when every tween completes; right away before Start or for another platform
]=]
function Presets:SetDevicePreset(device: Platform, name: string?)
	assert(t.tuple(tPlatform, t.optional(t.string))(device, name))

	if name then
		local definition = self._registry[name]
		if not definition then
			error(string.format("Presets:SetDevicePreset - Unknown preset '%s'", name), 2)
		end

		if definition.Device and definition.Device ~= device then
			error(
				string.format(
					"Presets:SetDevicePreset - '%s' is a %s preset and can't be the %s preset",
					name,
					definition.Device,
					device
				),
				2
			)
		end
	end

	local previous = self._deviceOverrides[device]
	self._deviceOverrides[device] = name

	if not self._started then
		return Promise.resolve()
	end

	return self:_applyOrRestore(function()
		self._deviceOverrides[device] = previous
	end, "Presets:SetDevicePreset")
end

--[=[
	@within Presets
	Returns the active preset for a device type: the one [Presets:SetDevicePreset] picked, else the [Orchestra:Start]
	mapping, else the `Devices` module, else the preset named after the device type, else `Base`. `nil` if none
	exists.

	@param device "Mobile" | "Desktop" | "Console"
	@return string?
]=]
function Presets:GetDevicePreset(device: Platform): string?
	assert(tPlatform(device))

	return self:_devicePresetName(device)
end

--[=[
	@within Presets
	Returns the presets made for a device type, sorted by name: those whose `Device` is `device`, and the one named
	after it.

	@param device "Mobile" | "Desktop" | "Console"
	@return { string }
]=]
function Presets:GetDevicePresets(device: Platform): { string }
	assert(tPlatform(device))

	local names = {}
	for name, definition in self._registry do
		if definition.Device == device or (name == device and definition.Device == nil) then
			table.insert(names, name)
		end
	end
	table.sort(names)

	return names
end

--[=[
	@within Presets
	Returns the ModuleScript a preset was registered from by [Presets:RegisterFolder], or `nil` for a preset
	registered with [Presets:Register].

	@param name string
	@return ModuleScript?
]=]
function Presets:GetSource(name: string): ModuleScript?
	return self._sources[name]
end

--[=[
	@within Presets
	Returns the `Devices` ModuleScript [Presets:RegisterFolder] read, if any.

	@return ModuleScript?
]=]
function Presets:GetDevicesSource(): ModuleScript?
	return self._devicesSource
end

--[=[
	@within Presets
	Returns a copy of a registered preset's definition, or `nil`. Effect items are kept by reference.

	@param name string
	@return Definition?
]=]
function Presets:GetDefinition(name: string): Definition?
	local definition = self._registry[name]
	return if definition then copyDefinition(definition) else nil
end

-- The active preset for a device type: SetDevicePreset, else the Start mapping, else the Devices module, else one named
-- after the device type, else Base
function Presets:_devicePresetName(device: Platform): string?
	local chosen = self._deviceOverrides[device] or self._platformPresets[device] or self._devices[device]
	if chosen then
		return chosen
	end

	if self._registry[device] then
		return device
	end

	if self._registry.Base then
		return "Base"
	end

	return nil
end

-- The preset for the current platform
function Presets:_platformPresetName(): string?
	local platform = self.Platform
	if not platform then
		return nil
	end

	return self:_devicePresetName(platform)
end

-- Called by Orchestra:Start once the buses exist: picks the platform and applies the mix without tweening
function Presets:_start(platform: Platform?, platformPresets: { [string]: string }?, transition: Transition?)
	self._platformPresets = if platformPresets then table.clone(platformPresets) else {}
	self._globalTransition = if transition then table.clone(transition) else nil
	self.Platform = platform or self.Platform or detectPlatform()
	self._started = true

	self:_apply(true)
end

-- Resolves the layers, then sends every bus Fader and Master to its volume and every chain to its inserts, each
-- tweening with its own transition. `override` (a snapshot's transitions, for its push and pop) replaces the
-- fields it sets: its bus-level fields first, then its layer-level ones, then the resolved mix.
function Presets:_apply(instant: boolean, override: TransitionOverride?)
	local engine = self._engine

	-- A preset made for one device type can't be another's
	local platform = self.Platform
	local platformPreset = self:_platformPresetName()
	if platform and platformPreset then
		local definition = self._registry[platformPreset]
		if definition and definition.Device and definition.Device ~= platform then
			error(
				string.format(
					"Preset '%s' is a %s preset and can't be the %s preset",
					platformPreset,
					definition.Device,
					platform
				),
				0
			)
		end
	end

	local resolved =
		resolve(self._registry, self:GetLayers(), engine:GetBusNames(), { Transition = self._globalTransition })

	-- Check every insert's props before changing anything: entries that only override props are checked here
	local function checkGain(gain: resolve.ResolvedGain, where: string)
		for _, insert in gain.Inserts do
			-- One prop at a time, so the error names the preset that set it
			for key, value in insert.Props do
				local context =
					string.format("Preset '%s', %s, insert '%s'", insert.Sources[key] or "?", where, insert.Id)
				checkProps(insert.Effect, { [key] = value }, context)
			end
		end
	end

	for bus, gain in resolved.Buses do
		checkGain(gain, string.format("bus '%s'", bus))
	end
	checkGain(resolved.Main, "Main")
	for id, gain in resolved.Sources do
		checkGain(gain, string.format("source '%s'", id))
	end

	self._resolved = resolved

	-- The TweenInfo a bus (or Main) moves with, or nil to switch right away
	local function tweenInfoFor(key: string, gain: resolve.ResolvedGain): TweenInfo?
		if instant then
			return nil
		end

		local transition: { [string]: any } = table.clone(gain.Transition)
		if override then
			for field, value in (override.Layer or {}) :: any do
				transition[field] = value
			end
			local own = if key == "Main" then override.Main else override.Buses[key]
			for field, value in (own or {}) :: any do
				transition[field] = value
			end
		end

		if transition.Time == 0 then
			return nil
		end

		return TweenInfo.new(
			transition.Time,
			transition.EasingStyle or Enum.EasingStyle.Linear,
			transition.EasingDirection or Enum.EasingDirection.InOut
		)
	end

	local promises = {}

	local function send(fader: any, volume: number, tweenInfo: TweenInfo?)
		-- Already there, or a running tween is already heading there
		if not instant and self._applied[fader] == volume then
			return
		end

		self._applied[fader] = volume

		if tweenInfo then
			table.insert(promises, fader:Tween(volume, tweenInfo))
		else
			fader:Set(volume)
		end
	end

	local function sendInserts(key: string, chain: any, inserts: { ResolvedInsert }, tweenInfo: TweenInfo?)
		local promise = self:_applyInserts(key, chain, inserts, tweenInfo)
		if promise then
			table.insert(promises, promise)
		end
	end

	for bus, gain in resolved.Buses do
		local tweenInfo = tweenInfoFor(bus, gain)
		send(engine.Mixes[bus], gain.Volume, tweenInfo)
		sendInserts("Bus:" .. bus, engine.Inserts[bus], gain.Inserts, tweenInfo)
	end

	local mainTweenInfo = tweenInfoFor("Main", resolved.Main)
	send(engine.Master, resolved.Main.Volume, mainTweenInfo)
	sendInserts("Main", engine.MainInserts, resolved.Main.Inserts, mainTweenInfo)

	-- Sources: every live stream of a source the mix sets plays its mix, through its own channel
	for id, gain in resolved.Sources do
		local tweenInfo = tweenInfoFor(id, gain)
		for _, channel in engine.Channels:_adoptSource(id) do
			send(channel.Fader, gain.Volume, tweenInfo)
			sendInserts(channel.PresetKey, channel.Inserts, gain.Inserts, tweenInfo)
		end
	end

	-- A source the mix no longer sets goes back to how the game made it
	local layerTweenInfo = tweenInfoFor("", { Transition = resolved.Transition } :: any)
	for _, channel in engine.Channels:_sourceChannels() do
		if not resolved.Sources[channel.SourceId] then
			send(channel.Fader, 1, layerTweenInfo)
			sendInserts(channel.PresetKey, channel.Inserts, {}, layerTweenInfo)
		end
	end

	-- No arguments: a BindableEvent copies them, and Effect items are cyclic tables
	self._changedEvent:Fire()

	return Promise.all(promises)
end

-- Gives a source channel that just appeared its source's mix, right away. Channels calls this
function Presets:_applySourceChannel(channel: any)
	local resolved = self._resolved
	local gain = resolved and resolved.Sources[channel.SourceId]
	if not gain then
		return
	end

	self._applied[channel.Fader] = gain.Volume
	channel.Fader:Set(gain.Volume)
	self:_applyInserts(channel.PresetKey, channel.Inserts, gain.Inserts, nil)
end

-- Puts a channel that no longer plays a source's mix back to how the game made it: volume 1, no preset inserts
function Presets:_resetSourceChannel(channel: any)
	self._applied[channel.Fader] = 1
	channel.Fader:Set(1)
	if channel.PresetKey then
		self:_applyInserts(channel.PresetKey, channel.Inserts, {}, nil)
	end
end

-- Lets go of a channel that's gone: its fader and its chain state
function Presets:_forgetChannel(channel: any)
	self._applied[channel.Fader] = nil
	local key = channel.PresetKey
	local state = key and self._chains[key]
	if state then
		state.Trove:Destroy()
		self._chains[key] = nil
	end
end

---------------------------------------------------------------------
-- Edit sessions

--[=[
	@class EditSession
	@tag Engine

	Live edits to one preset, returned by [Presets:Edit]: what a desk does between recalling a scene and storing it.
	Every edit is heard right away (no transition) and is undone by [EditSession:Recall] until it's stored.

	Chains are named by bus, or `"Main"` for the Main layer and Master.

	```lua
	local session = Orchestra.Presets:Edit("Mobile")
	session:SetVolume("Music", 0.65)
	session:SetInsertProp("Main", "Glue", "Ratio", 4)

	local stored = session:Store() -- only what differs from Base
	session:End()
	```
]=]

--[=[
	@prop Target string
	@within EditSession
	@readonly

	The preset being edited.
]=]

--[=[
	@prop Active boolean
	@within EditSession
	@readonly

	False once [EditSession:End] has run.
]=]

--[=[
	@prop Dirty boolean
	@within EditSession
	@readonly

	Whether there are edits that aren't stored.
]=]

local tChain = t.string
local tEditField = t.literal("Time", "EasingStyle", "EasingDirection")

--[=[
	@within Presets
	Starts editing a preset live. The preset must be in the mix: the device preset, the output profile, a pushed
	snapshot, or a preset one of those extends. Only one session can be open at a time.

	Errors before [Orchestra:Start], for an unknown preset, a preset that isn't in the mix, or while another session
	is open.

	@param target string
	@return EditSession
]=]
function Presets:Edit(target: string)
	assert(t.string(target))

	if not self._started then
		error("Presets:Edit - Call Orchestra:Start first", 2)
	end

	if self._session then
		error(string.format("Presets:Edit - Already editing '%s'; End that session first", self._session.Target), 2)
	end

	local original = self._registry[target]
	if not original then
		error(string.format("Presets:Edit - Unknown preset '%s'", target), 2)
	end

	local resolved = self._resolved :: Resolved
	if not table.find(resolved.Layers, target) then
		error(
			string.format(
				"Presets:Edit - '%s' isn't in the mix (%s); make it the device preset, the output profile, or push it",
				target,
				table.concat(resolved.Layers, " > ")
			),
			2
		)
	end

	local presets = self
	local engine = self._engine

	-- The definition as last stored, and the working copy the edits go into
	local stored: Definition = original
	local working: Definition = copyDefinition(original)

	local session = {
		Target = target,
		Active = true,
		Dirty = false,
	}

	local function assertActive(context: string)
		if not session.Active then
			error(string.format("EditSession:%s - The session has ended", context), 3)
		end
	end

	-- A chain is a bus name, "Main", or a source ID: any well-formed one, since sources aren't declared up front
	local function assertChain(chain: string, context: string)
		if chain ~= edit.MAIN and not engine.Mixes[chain] and not edit.isSource(chain) then
			error(string.format("EditSession:%s - Unknown chain '%s'", context, chain), 3)
		end
	end

	-- The live inserts of a chain, as last applied
	local function liveInserts(chain: string): { ResolvedInsert }
		local mix = presets._resolved :: Resolved
		if chain == edit.MAIN then
			return mix.Main.Inserts
		elseif edit.isSource(chain) then
			local source = mix.Sources[chain]
			return if source then source.Inserts else {}
		end
		return mix.Buses[chain].Inserts
	end

	local function hasInsert(chain: string, id: string): boolean
		for _, insert in liveInserts(chain) do
			if insert.Id == id then
				return true
			end
		end
		return false
	end

	-- Applies one edit to a copy of the working definition and plays it. On an error, nothing changes
	local function change(context: string, apply: (definition: Definition) -> ())
		local candidate = copyDefinition(working)

		local ok: boolean, message: any = (pcall :: any)(apply, candidate)
		if not ok then
			error(string.format("EditSession:%s - %s", context, tostring(message)), 3)
		end

		local problem = validateDefinition(candidate)
		if problem then
			error(string.format("EditSession:%s - %s", context, problem), 3)
		end

		local before = presets._registry[target]
		presets._registry[target] = table.freeze(copyDefinition(candidate))
		presets:_applyOrRestore(function()
			presets._registry[target] = before
		end, "EditSession:" .. context, nil, 4, true)

		working = candidate
		session.Dirty = true
	end

	-- The resolved mix of `name`'s Extends chain alone, with `definition` registered as `name`
	local function resolveWith(name: string, definition: Definition, layerNames: { string }): Resolved
		local registry = table.clone(presets._registry)
		registry[name] = definition
		return resolve(registry, layerNames, engine:GetBusNames())
	end

	--[=[
		@within EditSession
		Sets a bus's volume, Master's for `"Main"`, or a source's for its source ID.

		@param chain string -- A bus name, "Main", or a source ID
		@param volume number -- 0 - 3
	]=]
	function session.SetVolume(_self: any, chain: string, volume: number)
		assertActive("SetVolume")
		assert(t.tuple(tChain, tVolume)(chain, volume))
		assertChain(chain, "SetVolume")

		change("SetVolume", function(definition)
			edit.setVolume(definition, chain, volume)
		end)
	end

	--[=[
		@within EditSession
		Sets the name the desk shows for a source, or with `nil` takes this preset's name for it off.

		@param id string -- A source ID
		@param name string?
	]=]
	function session.SetSourceName(_self: any, id: string, name: string?)
		assertActive("SetSourceName")
		assert(t.tuple(tSourceId, t.optional(t.string))(id, name))

		change("SetSourceName", function(definition)
			edit.setSourceName(definition, id, name)
		end)
	end

	--[=[
		@within EditSession
		Sets one field of a transition: the preset's own with `chain` nil, or a bus's (or Main's).

		@param chain string? -- A bus name, "Main", a source ID, or nil for the preset's Transition
		@param field "Time" | "EasingStyle" | "EasingDirection"
		@param value number | Enum.EasingStyle | Enum.EasingDirection
	]=]
	function session.SetTransition(_self: any, chain: string?, field: string, value: any)
		assertActive("SetTransition")
		assert(t.tuple(t.optional(tChain), tEditField)(chain, field))
		if chain then
			assertChain(chain, "SetTransition")
		end

		change("SetTransition", function(definition)
			edit.setTransition(definition, chain, field, value)
		end)
	end

	--[=[
		@within EditSession
		Sets a property of an insert in the mix, `Bypass` included. Errors if the chain has no insert with that Id,
		or the property doesn't exist on it.

		@param chain string -- A bus name, "Main", or a source ID
		@param id string
		@param prop string
		@param value any
	]=]
	function session.SetInsertProp(_self: any, chain: string, id: string, prop: string, value: any)
		assertActive("SetInsertProp")
		assert(t.tuple(tChain, t.string, t.string)(chain, id, prop))
		assertChain(chain, "SetInsertProp")

		if not hasInsert(chain, id) then
			error(string.format("EditSession:SetInsertProp - Chain '%s' has no insert '%s'", chain, id), 2)
		end

		change("SetInsertProp", function(definition)
			edit.setInsertProp(definition, chain, id, prop, value)
		end)
	end

	--[=[
		@within EditSession
		Adds an insert, after the one named by `after` or at the end of the preset's inserts.

		@param chain string -- A bus name, "Main", or a source ID
		@param id string -- Not used by any insert in the chain
		@param effect EnumItem -- An [Enums.Effect] or [Enums.Transform] item
		@param after string?
	]=]
	function session.AddInsert(_self: any, chain: string, id: string, effect: any, after: string?)
		assertActive("AddInsert")
		assert(t.tuple(tChain, t.string, tInsertType, t.optional(t.string))(chain, id, effect, after))
		assertChain(chain, "AddInsert")

		if hasInsert(chain, id) then
			error(string.format("EditSession:AddInsert - Chain '%s' already has an insert '%s'", chain, id), 2)
		end

		if after and not hasInsert(chain, after) then
			error(string.format("EditSession:AddInsert - Chain '%s' has no insert '%s'", chain, after), 2)
		end

		change("AddInsert", function(definition)
			edit.addInsert(definition, chain, id, effect, after)
		end)
	end

	--[=[
		@within EditSession
		Takes an insert out of the chain.

		@param chain string -- A bus name, "Main", or a source ID
		@param id string
	]=]
	function session.RemoveInsert(_self: any, chain: string, id: string)
		assertActive("RemoveInsert")
		assert(t.tuple(tChain, t.string)(chain, id))
		assertChain(chain, "RemoveInsert")

		if not hasInsert(chain, id) then
			error(string.format("EditSession:RemoveInsert - Chain '%s' has no insert '%s'", chain, id), 2)
		end

		change("RemoveInsert", function(definition)
			edit.removeInsert(definition, chain, id)
		end)
	end

	--[=[
		@within EditSession
		Returns the definition [EditSession:Store] would store: the edited preset, keeping only what differs from the
		presets it extends.

		@return Definition
	]=]
	function session.GetDefinition(_self: any): Definition
		local parentLayers = if working.Extends then { working.Extends } else {}
		local changes = edit.diff(resolveWith(target, working, parentLayers), resolveWith(target, working, { target }))

		return {
			Name = target,
			Extends = working.Extends,
			Device = working.Device,
			Transition = changes.Transition,
			Buses = changes.Buses,
			Main = changes.Main,
			Sources = changes.Sources,
		}
	end

	--[=[
		@within EditSession
		Stores the edits into the preset: it's registered again with [EditSession:GetDefinition], which sounds the
		same as the edits. Returns that definition.

		@return Definition
	]=]
	function session.Store(_self: any): Definition
		assertActive("Store")

		local definition = session.GetDefinition(session)
		local before = presets._registry[target]
		presets._registry[target] = table.freeze(copyDefinition(definition))
		presets:_applyOrRestore(function()
			presets._registry[target] = before
		end, "EditSession:Store", nil, 3, true)

		stored = presets._registry[target]
		working = copyDefinition(definition)
		session.Dirty = false

		return copyDefinition(definition)
	end

	--[=[
		@within EditSession
		Registers the edits as a new preset named `name`, and returns its definition. The session goes on editing
		the target, with the edits still live: recall them and push the new snapshot, or make the new preset a
		device's active preset, to hear it.

		With `Extends`, the new preset extends that preset and keeps only what differs from it (pass the target for
		a variation of it). Without, it holds only the edits, on top of whatever the target sets: the shape of a
		snapshot.

		Errors if `name` is taken or reserved.

		@param name string
		@param options { Device: ("Mobile" | "Desktop" | "Console")?, Extends: string? }?
		@return Definition
	]=]
	function session.StoreAs(_self: any, name: string, options: { Device: Platform?, Extends: string? }?): Definition
		assertActive("StoreAs")
		assert(t.tuple(
			t.string,
			t.optional(t.strictInterface({
				Device = t.optional(tPlatform),
				Extends = t.optional(t.string),
			}))
		)(name, options))

		if presets._registry[name] then
			error(string.format("EditSession:StoreAs - A preset named '%s' already exists", name), 2)
		end

		local extends = options and options.Extends
		local parent = if extends
			then resolveWith(target, stored, { extends })
			else resolveWith(target, stored, { target })
		local changes = edit.diff(parent, resolveWith(target, working, { target }))

		local definition: Definition = {
			Name = name,
			Extends = extends,
			Device = options and options.Device,
			Transition = changes.Transition,
			Buses = changes.Buses,
			Main = changes.Main,
			Sources = changes.Sources,
		}

		presets:_registerAll({ definition }, "EditSession:StoreAs")

		return copyDefinition(definition)
	end

	--[=[
		@within EditSession
		Throws away the edits since the last store, and goes back to the stored preset right away.
	]=]
	function session.Recall(_self: any)
		assertActive("Recall")

		if not session.Dirty then
			return
		end

		local before = presets._registry[target]
		presets._registry[target] = stored
		presets:_applyOrRestore(function()
			presets._registry[target] = before
		end, "EditSession:Recall", nil, 3, true)

		working = copyDefinition(stored)
		session.Dirty = false
	end

	--[=[
		@within EditSession
		Ends the session, recalling edits that aren't stored. Ending twice does nothing.
	]=]
	function session.End(_self: any)
		if not session.Active then
			return
		end

		session.Recall(session)
		session.Active = false
		if presets._session == session then
			(presets :: any)._session = nil
		end
	end

	self._session = session

	return session
end

--[=[
	@within Presets
	Returns the open [EditSession], if any.

	@return EditSession?
]=]
function Presets:GetEditSession()
	return self._session
end

---------------------------------------------------------------------
-- Inserts

type LiveInsert = {
	Id: string,
	Effect: any,
	Component: any,
	-- The props the presets set on it, so props that are no longer set go back to their default
	Props: { [string]: any },
}

type ChainState = {
	-- Live inserts in chain order
	Inserts: { LiveInsert },
	-- Cleaned on every apply: cancels the previous apply's dip and property tweens on this chain
	Trove: any,
}

local function isAlive(live: LiveInsert): boolean
	return live.Component.Instance.Parent ~= nil
end

-- Sends an insert to `props`. Props set before but not now go back to their class default. With `tweenInfo`, numbers
-- tween and everything else switches at the end; without it, all switch now.
function Presets:_setProps(state: ChainState, live: LiveInsert, props: { [string]: any }, tweenInfo: TweenInfo?)
	local instance = live.Component.Instance :: any
	local className = instance.ClassName

	local plan = diff.props(live.Props, props, function(key)
		return instance[key]
	end, function(key)
		local _, default = defaultOf(className, key)
		return default
	end, tweenInfo ~= nil)
	live.Props = table.clone(props)

	local tweened = plan.Tween

	local function setLater()
		for key, value in plan.Set do
			instance[key] = value
		end
	end

	if not tweenInfo or next(tweened) == nil then
		setLater()
		return nil
	end

	local promise = Promise.new(function(resolvePromise, _reject, onCancel)
		local tween = TweenService:Create(instance, tweenInfo, tweened)

		local connection
		connection = tween.Completed:Connect(function(playbackState: Enum.PlaybackState)
			connection:Disconnect()
			tween:Destroy()

			if playbackState == Enum.PlaybackState.Completed then
				setLater()
				resolvePromise()
			end
		end)

		onCancel(function()
			connection:Disconnect()
			tween:Cancel()
			tween:Destroy()
		end)

		tween:Play()
	end)

	return state.Trove:AddPromise(promise)
end

-- Creates the component for an insert: an effect or a transform, named after its Id
function Presets:_createInsert(insert: ResolvedInsert, chain: any): any
	local engine = self._engine
	local factory: any = if Enums.Effect:BelongsTo(insert.Effect) then engine.Effects else engine.Transforms

	return factory.new(insert.Effect, chain.Instance, { Name = insert.Id })
end

-- Brings a chain to `inserts`. Same Ids, types and order: props tween in place. Otherwise the chain dips, is rebuilt
-- (reusing inserts by Id and type), and comes back. Without `tweenInfo`, everything happens now.
function Presets:_applyInserts(key: string, chain: any, inserts: { ResolvedInsert }, tweenInfo: TweenInfo?)
	local state = self._chains[key]
	if not state then
		-- Presets never put inserts on this chain: leave it alone
		if #inserts == 0 then
			return nil
		end

		state = { Inserts = {}, Trove = Trove.new() }
		self._chains[key] = state
	end

	local chainState = state :: ChainState
	chainState.Trove:Clean()

	local function plan()
		local live = {}
		for _, current in chainState.Inserts do
			table.insert(live, { Id = current.Id, Effect = current.Effect, Alive = isAlive(current) })
		end
		local targets = {}
		for _, insert in inserts do
			table.insert(targets, { Id = insert.Id, Effect = insert.Effect })
		end
		return diff.chain(live, targets)
	end

	if plan().SameShape then
		local promises = {}

		for index, insert in inserts do
			local promise = self:_setProps(chainState, chainState.Inserts[index], insert.Props, tweenInfo)
			if promise then
				table.insert(promises, promise)
			end
		end

		-- An earlier apply was interrupted mid-dip
		if chain.Fader.Instance.Volume ~= 1 then
			if tweenInfo then
				table.insert(promises, chain.Fader:Tween(1, TweenInfo.new(DIP_TIME)))
			else
				chain.Fader:Set(1)
			end
		end

		return Promise.all(promises)
	end

	-- Planned again when it runs: after a dip, the live state may have changed
	local function rebuild()
		local chainPlan = plan()

		local previous: { [string]: LiveInsert } = {}
		local owned: { [any]: boolean } = {}
		for _, live in chainState.Inserts do
			previous[live.Id] = live
			owned[live.Component] = true
		end

		local nextInserts: { LiveInsert } = {}
		local components = {}

		for index, step in chainPlan.Steps do
			local insert = inserts[index]
			local live: LiveInsert = if step.Reuse
				then previous[step.Id]
				else {
					Id = insert.Id,
					Effect = insert.Effect,
					Component = self:_createInsert(insert, chain),
					Props = {},
				}

			self:_setProps(chainState, live, insert.Props, nil)
			table.insert(nextInserts, live)
			table.insert(components, live.Component)
		end

		-- Inserts added by hand stay after the preset's
		for _, insert in chain:GetInserts() do
			if not owned[insert] then
				table.insert(components, insert)
			end
		end

		-- Discarded inserts still in the chain come back from SetInserts; ones destroyed elsewhere are already gone
		for _, insert in chain:SetInserts(components) do
			insert:Destroy()
		end

		chainState.Inserts = nextInserts
	end

	if not tweenInfo then
		rebuild()
		chain.Fader:Set(1)
		return nil
	end

	local dipInfo = TweenInfo.new(DIP_TIME, Enum.EasingStyle.Linear)

	return chainState.Trove:AddPromise(chain.Fader:Tween(0, dipInfo):andThen(function()
		rebuild()
		return chain.Fader:Tween(1, dipInfo)
	end))
end

return Presets
