--!strict
--[[
	Paths to instances as lists of names from below `game`, and mapping them from a playtest back to edit mode.

	A playtest clones some containers per player, so a preset module isn't at the same place in both DataModels:

	- Players.<player>.PlayerScripts.X  →  StarterPlayer.StarterPlayerScripts.X
	- Players.<player>.PlayerGui.X      →  StarterGui.X
	- Workspace.<player>.X (character)  →  StarterPlayer.StarterCharacterScripts.X

	Everything else (ReplicatedStorage, ServerStorage, ...) has the same path in both.
]]

export type Path = { string }

local function slice(path: Path, from: number): Path
	return table.move(path, from, #path, 1, {})
end

local function join(prefix: Path, rest: Path): Path
	local result = table.clone(prefix)
	table.move(rest, 1, #rest, #result + 1, result)
	return result
end

-- The edit-mode path for a path seen in a playtest. `playerName` is the local player's name
local function toEdit(path: Path, playerName: string): Path
	if path[1] == "Players" and path[2] == playerName then
		if path[3] == "PlayerScripts" then
			return join({ "StarterPlayer", "StarterPlayerScripts" }, slice(path, 4))
		elseif path[3] == "PlayerGui" then
			return join({ "StarterGui" }, slice(path, 4))
		end
	elseif path[1] == "Workspace" and path[2] == playerName then
		return join({ "StarterPlayer", "StarterCharacterScripts" }, slice(path, 3))
	end

	return table.clone(path)
end

-- The names of `instance` and its ancestors below `root` (default `game`), or nil if it isn't under it
local function pathOf(instance: Instance, root: Instance?): Path?
	local stop = root or game
	local path = {}
	local current: Instance? = instance
	while current and current ~= stop do
		table.insert(path, 1, current.Name)
		current = current.Parent
	end

	return if current == stop then path else nil
end

-- Follows `path` down from `root` (default `game`). With two children of the same name, the first is used
local function find(path: Path, root: Instance?): Instance?
	local current: Instance? = root or game
	for _, name in path do
		if not current then
			return nil
		end
		current = current:FindFirstChild(name)
	end

	return current
end

-- Like find, but also says how many instances the path could mean: more than 1 when a level has several children with
-- the same name (find takes the first), 0 when it leads nowhere
local function findAll(path: Path, root: Instance?): (Instance?, number)
	local current: Instance? = root or game
	local count = 1
	for _, name in path do
		if not current then
			return nil, 0
		end
		local matches = 0
		for _, child in current:GetChildren() do
			if child.Name == name then
				matches += 1
			end
		end
		if matches == 0 then
			return nil, 0
		end
		count *= matches
		current = current:FindFirstChild(name)
	end

	return current, count
end

local function format(path: Path): string
	return table.concat(path, " › ")
end

return table.freeze({
	toEdit = toEdit,
	pathOf = pathOf,
	find = find,
	findAll = findAll,
	format = format,
})
