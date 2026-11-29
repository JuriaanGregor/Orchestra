--!strict
--[[
	The edit-mode side: checks a pending store against the place and writes it into its preset module.

	inspect reports whether an entry can be published, and the before/after rows. Statuses:
	- Ready
	- Conflict: the module's source changed since the store (edited, or synced from disk). Publish anyway overwrites
	- NotPlain: the module has code of its own, which Publish would replace. Publish anyway overwrites
	- Missing: the module (or, for a new one, its folder) isn't there
	- NameTaken: a new module's name is used in its folder
	- OtherPlace: stored in another place

	publish regenerates the module source (keeping its comments and its require of Orchestra) and writes it. Two-way
	sync (Rojo or Studio's script sync) carries it to disk. Studio's undo history doesn't record script source edits,
	so each publish is kept in PublishHistory, and undo takes it back from there.
]]

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ScriptEditorService = game:GetService("ScriptEditorService")

local Dependencies = require(script.Parent.Dependencies)
local serialize = Dependencies.serialize

local PendingStores = require(script.Parent.PendingStores)
local PublishHistory = require(script.Parent.PublishHistory)
local changes = require(script.Parent.Util.changes)
local hash = require(script.Parent.Util.hash)
local paths = require(script.Parent.Util.paths)

-- Where a generated module requires Orchestra from, as the serializer takes it
type OrchestraPath = { Service: string, Path: { string } }

export type Status = "Ready" | "Conflict" | "NotPlain" | "Missing" | "NameTaken" | "OtherPlace"

export type Inspection = {
	Status: Status,
	-- Why it isn't Ready, in a sentence
	Message: string?,
	-- Whether "Publish anyway" can override the status
	Forceable: boolean,
	Rows: { changes.Row },
	-- The module to rewrite, or the folder to create it in
	Module: ModuleScript?,
	Folder: Instance?,
}

local MESSAGES: { [Status]: string } = {
	Conflict = "The module changed since this was stored. Publishing overwrites those changes.",
	NotPlain = "The module has code of its own besides the preset table. Publishing replaces it.",
	Missing = "The module isn't in this place anymore.",
	NameTaken = "Its folder already has something with this name.",
	OtherPlace = "Stored in another place.",
}

---------------------------------------------------------------------
-- Reading modules

-- Turns Orchestra Enums items (cyclic tables with a Name and an EnumType) into their names
local function plain(value: any): any
	if typeof(value) ~= "table" then
		return value
	end

	if typeof(value.Name) == "string" and typeof(value.EnumType) == "table" then
		return value.Name
	end

	local result = {}
	for key, item in value do
		result[key] = plain(item)
	end
	return result
end

-- The definition a module holds now, read from a fresh copy so require's cache doesn't give an old one
local function read(module: ModuleScript): { [string]: any }?
	local copy = module:Clone()
	local ok, result = pcall(require, copy)
	copy:Destroy()

	if not ok or typeof(result) ~= "table" then
		return nil
	end

	local definition = plain(result)
	definition.Name = definition.Name or module.Name
	return definition
end

---------------------------------------------------------------------
-- Where Orchestra is

-- The Orchestra path a module requires, from its `local X = game:GetService("X")` and `require(X.A.B).Enums`
local function requiredPath(source: string): OrchestraPath?
	local services: { [string]: string } = {}
	for name, service in string.gmatch(source, 'local ([%a_][%w_]*) = game:GetService%("([%w_]+)"%)') do
		services[name :: string] = service :: string
	end

	local root, rest = string.match(source, "require%(([%a_][%w_]*)([^%)]*)%)%.Enums")
	local service = root and services[root]
	if not service then
		return nil
	end

	local path = {}
	local remaining = rest :: string
	while #remaining > 0 do
		local name, after = string.match(remaining, "^%.([%a_][%w_]*)(.*)$")
		if not name then
			name, after = string.match(remaining, '^%["([^"]*)"%](.*)$')
		end
		if not name then
			return nil
		end
		table.insert(path, name :: string)
		remaining = after :: string
	end

	return { Service = service, Path = path }
end

-- Where the generated module should require Orchestra from: what the module (or its neighbours) require now, else
-- ReplicatedStorage.Packages.Orchestra, else the first ModuleScript named Orchestra in ReplicatedStorage
local function orchestraPath(module: ModuleScript?, folder: Instance?): OrchestraPath?
	local candidates: { Instance } = {}
	if module then
		table.insert(candidates, module)
	end
	if folder then
		for _, child in folder:GetChildren() do
			table.insert(candidates, child)
		end
	end

	for _, candidate in candidates do
		if candidate:IsA("ModuleScript") then
			local found = requiredPath(candidate.Source)
			if found then
				return found
			end
		end
	end

	local packages = ReplicatedStorage:FindFirstChild("Packages")
	if packages and packages:FindFirstChild("Orchestra") then
		return nil -- the serializer's default
	end

	for _, descendant in ReplicatedStorage:GetDescendants() do
		if descendant.Name == "Orchestra" and descendant:IsA("ModuleScript") then
			local path = paths.pathOf(descendant, ReplicatedStorage)
			if path then
				return { Service = "ReplicatedStorage", Path = path }
			end
		end
	end

	return nil
end

---------------------------------------------------------------------
local Publish = {}

-- The definition a module holds now (plain: effects by name), or nil when it can't be read
Publish.read = read

function Publish.inspect(entry: PendingStores.Entry): Inspection
	local function result(status: Status, rows: { changes.Row }, module: ModuleScript?, folder: Instance?): Inspection
		return {
			Status = status,
			Message = MESSAGES[status],
			Forceable = status == "Conflict" or status == "NotPlain",
			Rows = rows,
			Module = module,
			Folder = folder,
		}
	end

	if not PendingStores.isThisPlace(entry) then
		return result("OtherPlace", changes.compare(nil, entry.Definition))
	end

	if entry.Kind == "New" then
		local folderPath = table.move(entry.ModulePath, 1, #entry.ModulePath - 1, 1, {})
		local folder = paths.find(folderPath)
		local rows = changes.compare(nil, entry.Definition)
		if not folder then
			return result("Missing", rows)
		end
		if folder:FindFirstChild(entry.ModulePath[#entry.ModulePath]) then
			return result("NameTaken", rows, nil, folder)
		end
		return result("Ready", rows, nil, folder)
	end

	local found = paths.find(entry.ModulePath)
	if not found or not found:IsA("ModuleScript") then
		return result("Missing", changes.compare(nil, entry.Definition))
	end

	local module = found :: ModuleScript
	local rows = changes.compare(read(module), entry.Definition)

	if entry.SourceHash and hash(module.Source) ~= entry.SourceHash then
		return result("Conflict", rows, module)
	end
	if not serialize.analyze(module.Source).Plain then
		return result("NotPlain", rows, module)
	end

	return result("Ready", rows, module)
end

-- Writes the entry into its module and removes it from the pending stores. `force` publishes over a Conflict or
-- NotPlain status. Errors if it can't be published.
function Publish.publish(plugin: Plugin, entry: PendingStores.Entry, force: boolean?): ModuleScript
	local inspection = Publish.inspect(entry)
	if inspection.Status ~= "Ready" and not (force and inspection.Forceable) then
		error(inspection.Message or inspection.Status, 0)
	end

	local moduleName = entry.ModulePath[#entry.ModulePath]
	local module = inspection.Module
	local analysis = if module then serialize.analyze(module.Source) else nil

	local source = serialize.definition(entry.Definition, {
		ModuleName = moduleName,
		Directives = if analysis and #analysis.Directives > 0 then analysis.Directives else nil,
		Header = analysis and analysis.Header,
		Description = analysis and analysis.Description,
		Orchestra = orchestraPath(module, inspection.Folder),
	})

	local previousSource = if module then module.Source else nil

	local ok, problem = pcall(function()
		if module then
			-- Works when the script is open in an editor, where setting Source directly would be refused
			ScriptEditorService:UpdateSourceAsync(module, function()
				return source
			end)
		else
			local created = Instance.new("ModuleScript")
			created.Name = moduleName
			created.Source = source
			created.Parent = inspection.Folder
			module = created
		end
	end)

	if not ok then
		error(string.format("Couldn't write %s: %s", entry.Preset, tostring(problem)), 0)
	end

	PublishHistory.add(plugin, {
		Id = HttpService:GenerateGUID(false),
		Preset = entry.Preset,
		ModulePath = entry.ModulePath,
		PreviousSource = previousSource,
		WrittenHash = hash(source),
		Entry = entry,
		Place = PendingStores.place(),
		PublishedAt = os.time(),
	})
	PendingStores.remove(plugin, entry.Id)

	return module :: ModuleScript
end

function Publish.discard(plugin: Plugin, entry: PendingStores.Entry)
	PendingStores.remove(plugin, entry.Id)
end

-- Whether a publish can be undone now, and why not
function Publish.canUndo(record: PublishHistory.Record): (boolean, string?)
	if not PendingStores.isThisPlace(record.Entry) then
		return false, "Published in another place."
	end

	local found = paths.find(record.ModulePath)
	if not found or not found:IsA("ModuleScript") then
		return false, "The module isn't there anymore."
	end

	if hash((found :: ModuleScript).Source) ~= record.WrittenHash then
		return false, "The module changed after this publish, so Undo would overwrite that."
	end

	return true, nil
end

-- Takes a publish back: the module gets its previous source (or is removed, if the publish created it), and the
-- store goes back on the pending list. Errors if the module changed since.
function Publish.undo(plugin: Plugin, record: PublishHistory.Record)
	local ok, reason = Publish.canUndo(record)
	if not ok then
		error(reason, 0)
	end

	local module = paths.find(record.ModulePath) :: ModuleScript
	local previous = record.PreviousSource

	local written, problem = pcall(function()
		if previous then
			ScriptEditorService:UpdateSourceAsync(module, function()
				return previous
			end)
		else
			module:Destroy()
		end
	end)

	if not written then
		error(string.format("Couldn't undo %s: %s", record.Preset, tostring(problem)), 0)
	end

	PublishHistory.remove(plugin, record.Id)

	-- Back on the pending list, against the module as it is again, unless a newer store for it is waiting
	if PendingStores.find(plugin, record.Preset) then
		return
	end

	local entry = table.clone(record.Entry)
	if previous then
		entry.SourceHash = hash(previous)
	end
	PendingStores.put(plugin, entry)
end

return Publish
