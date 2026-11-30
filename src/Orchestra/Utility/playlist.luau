--!strict
--[[
	Playlists for an AudioPlayer: several assets for one sound, for variance in audio design (footsteps, impacts,
	barks). Pure, apart from Random, so it's easy to test. The runtime that plays them is Orchestra.Playlists.

	Each playlist picks its next asset its own way:
	- Random: any asset but the one that just played (with one asset, that one again)
	- Shuffle: every asset once in a random order, then a new order that doesn't start with the last one
	- Sequential: in order, wrapping around

	A playlist is kept on the AudioPlayer as attributes (see encode / decode), so the game, Orchestra and the Studio
	plugin's desk all read and change the same one.
]]

local HttpService = game:GetService("HttpService")

export type Mode = "Random" | "Shuffle" | "Sequential"

export type State = {
	Assets: { string },
	Mode: Mode,
	-- The index of the asset playing now; 0 before the first pick
	Current: number,
	-- Shuffle: the order still to play
	Bag: { number },
}

local MODES: { [string]: boolean } = { Random = true, Shuffle = true, Sequential = true }

local playlist = {}

playlist.MODES = { "Random", "Shuffle", "Sequential" } :: { Mode }

function playlist.isMode(value: any): boolean
	return typeof(value) == "string" and MODES[value] == true
end

-- A new playlist; nothing picked yet
function playlist.new(assets: { string }, mode: Mode?): State
	assert(typeof(assets) == "table", "playlist.new: expected a list of assets")
	assert(mode == nil or playlist.isMode(mode), "playlist.new: mode is Random, Shuffle or Sequential")
	return { Assets = table.clone(assets), Mode = mode or "Random", Current = 0, Bag = {} }
end

local function shuffled(count: number, random: Random, avoidFirst: number): { number }
	local order = table.create(count)
	for index = 1, count do
		order[index] = index
	end
	for index = count, 2, -1 do
		local other = random:NextInteger(1, index)
		order[index], order[other] = order[other], order[index]
	end
	-- Don't start a new round with the asset that ended the last one
	if count > 1 and order[1] == avoidFirst then
		order[1], order[2] = order[2], order[1]
	end
	return order
end

-- Picks the next asset, moving the playlist on. Nil for an empty playlist
function playlist.next(state: State, random: Random?): string?
	local count = #state.Assets
	if count == 0 then
		state.Current = 0
		return nil
	end
	local rng = random or Random.new()

	local index: number
	if state.Mode == "Sequential" then
		index = (state.Current % count) + 1
	elseif state.Mode == "Shuffle" then
		if #state.Bag == 0 then
			state.Bag = shuffled(count, rng, state.Current)
		end
		index = table.remove(state.Bag, 1) :: number
	else
		if count == 1 then
			index = 1
		elseif state.Current == 0 then
			-- The first pick: any of them
			index = rng:NextInteger(1, count)
		else
			-- Any but the current one: pick from the others
			index = rng:NextInteger(1, count - 1)
			if index >= state.Current then
				index += 1
			end
		end
	end

	state.Current = index
	return state.Assets[index]
end

-- The asset playing now, or nil before the first pick
function playlist.current(state: State): string?
	return if state.Current > 0 then state.Assets[state.Current] else nil
end

-- The attribute value for a list of assets: JSON, as attributes can't hold tables
function playlist.encode(assets: { string }): string
	return HttpService:JSONEncode(assets)
end

-- A list of assets from its attribute value; empty when it isn't one
function playlist.decode(value: any): { string }
	if typeof(value) ~= "string" or value == "" then
		return {}
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, value)
	if not ok or typeof(decoded) ~= "table" then
		return {}
	end
	local assets = {}
	for _, item in decoded do
		if typeof(item) == "string" and item ~= "" then
			table.insert(assets, item)
		end
	end
	return assets
end

-- An asset as an AudioPlayer takes it: `rbxassetid://123` from 123, "123" or "rbxassetid://123"; nil when it isn't one
function playlist.normalize(asset: any): string?
	if typeof(asset) == "number" then
		return if asset > 0 and asset % 1 == 0 then "rbxassetid://" .. string.format("%d", asset) else nil
	elseif typeof(asset) ~= "string" then
		return nil
	end
	local trimmed = string.match(asset, "^%s*(.-)%s*$") or ""
	if string.match(trimmed, "^%d+$") then
		return "rbxassetid://" .. trimmed
	elseif string.match(trimmed, "^rbxassetid://%d+$") or string.match(trimmed, "^rbxasset://.+") then
		return trimmed
	end
	return nil
end

return table.freeze(playlist)
