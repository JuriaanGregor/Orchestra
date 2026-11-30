--!strict
--[[
	Source IDs and stream IDs: their format, checking, typing in, and making new ones. Pure, apart from Random.

	A source ID is a readable name and a code, joined by a hyphen: `Footsteps-KAFMR`.
	- The name: letters and digits, starting with a letter, up to 20 characters. Chosen when the ID is made.
	- The code: 5 letters from ALPHABET, which leaves out letters easy to mistake for another (I J L, O Q, U V).
	A stream ID tells the streams of one source apart: 3 letters from the same alphabet, shown as `Footsteps-KAFMR · TKM`.

	New codes never contain a blocklisted word, nor does a code followed by its stream ID. Checking the format of an
	existing ID (isValid) leaves the blocklist out, so adding a word never breaks IDs already in use.

	See docs/design/source-ids.md.
]]

-- Instance require: Jest 3.10 doesn't support require-by-string, and ids.spec loads this module
local blocklist = require(script.Parent.blocklist)

local ALPHABET = "ABCDEFGHKMNPRSTWXYZ"
local LEFT_OUT = "IJLOQUV"
local CODE_LENGTH = 5
local STREAM_LENGTH = 3
local NAME_MAX = 20
local MAX_DRAWS = 1000

local letters: { string } = {}
local inAlphabet: { [string]: boolean } = {}
for index = 1, #ALPHABET do
	local letter = string.sub(ALPHABET, index, index)
	table.insert(letters, letter)
	inAlphabet[letter] = true
end

local ids = {}

ids.ALPHABET = ALPHABET
ids.CODE_LENGTH = CODE_LENGTH
ids.STREAM_LENGTH = STREAM_LENGTH
ids.NAME_MAX = NAME_MAX

-- Whether `text` is made only of code letters (any length, at least one)
function ids.isCodeLetters(text: string): boolean
	if #text == 0 then
		return false
	end
	for index = 1, #text do
		if not inAlphabet[string.sub(text, index, index)] then
			return false
		end
	end
	return true
end

-- Whether `text` contains no blocklisted word. Returns the word it found as well
function ids.isClean(text: string): (boolean, string?)
	for _, word in blocklist do
		if string.find(text, word, 1, true) then
			return false, word
		end
	end
	return true, nil
end

local function isValidName(name: string): boolean
	return #name >= 1 and #name <= NAME_MAX and string.match(name, "^%a%w*$") ~= nil
end

-- Splits a source ID into its name and code, or nil when it isn't one. Checks the format only, not the blocklist
function ids.parse(id: string): (string?, string?)
	if typeof(id) ~= "string" then
		return nil, nil
	end
	local name, code = string.match(id, "^(%w+)%-(%u+)$")
	if not name or not code or not isValidName(name) or #code ~= CODE_LENGTH or not ids.isCodeLetters(code) then
		return nil, nil
	end
	return name, code
end

-- Whether `id` is a well-formed source ID
function ids.isValid(id: any): boolean
	return ids.parse(id) ~= nil
end

-- Whether `streamId` is a well-formed stream ID
function ids.isValidStream(streamId: any): boolean
	return typeof(streamId) == "string" and #streamId == STREAM_LENGTH and ids.isCodeLetters(streamId)
end

-- Why `code` isn't a good code, for someone typing one in, or nil when it is
local function codeProblem(code: string, length: number): string?
	for index = 1, #code do
		local letter = string.sub(code, index, index)
		if string.find(LEFT_OUT, letter, 1, true) then
			return string.format("%s isn't used in codes", letter)
		elseif not inAlphabet[letter] then
			return string.format("'%s' isn't a code letter: codes use %s", letter, ALPHABET)
		end
	end
	if #code ~= length then
		return string.format("A code has %d letters", length)
	end
	local clean, word = ids.isClean(code)
	if not clean then
		return string.format("The code can't contain %s", word :: string)
	end
	return nil
end

--[[
	Reads a source ID someone typed: trims it and puts the code in upper case. Returns the ID, or nil and why not.
	Unlike isValid, it refuses blocklisted codes: a typed code is a new code.
]]
function ids.normalize(text: string): (string?, string?)
	local trimmed = string.match(text, "^%s*(.-)%s*$") or ""
	local name, code = string.match(trimmed, "^(.-)%-([^%-]*)$")
	if not name or not code then
		return nil, "An ID is a name and a code joined by a hyphen, like Footsteps-KAFMR"
	end
	if not isValidName(name) then
		return nil,
			string.format("The name uses letters and digits, starts with a letter, and has at most %d", NAME_MAX)
	end
	code = string.upper(code)
	local problem = codeProblem(code, CODE_LENGTH)
	if problem then
		return nil, problem
	end
	return name .. "-" .. code, nil
end

-- Makes an ID name from a sound's name: "Sword swing" becomes "SwordSwing"
function ids.nameFrom(text: string): string
	local parts = {}
	for word in string.gmatch(text, "%w+") do
		table.insert(parts, string.upper(string.sub(word, 1, 1)) .. string.sub(word, 2))
	end
	local name = table.concat(parts)
	if name == "" then
		name = "Source"
	elseif not string.match(name, "^%a") then
		name = "Source" .. name
	end
	return string.sub(name, 1, NAME_MAX)
end

local function draw(random: Random, length: number): string
	local picked = table.create(length)
	for index = 1, length do
		picked[index] = letters[random:NextInteger(1, #letters)]
	end
	return table.concat(picked)
end

--[[
	Makes a new source ID with `name` (a valid ID name; see nameFrom). Never returns one in `taken`, and its code never
	contains a blocklisted word.
]]
function ids.newId(name: string, random: Random?, taken: { [string]: boolean }?): string
	assert(isValidName(name), "ids.newId: not an ID name, see ids.nameFrom")
	local rng = random or Random.new()
	for _ = 1, MAX_DRAWS do
		local code = draw(rng, CODE_LENGTH)
		local id = name .. "-" .. code
		if ids.isClean(code) and not (taken and taken[id]) then
			return id
		end
	end
	error("ids.newId: couldn't find a free ID for " .. name)
end

--[[
	Makes a new stream ID for a stream of the source with `code`. Never returns one in `taken`, and neither the stream ID nor
	the code followed by it contains a blocklisted word.
]]
function ids.newStreamId(code: string, random: Random?, taken: { [string]: boolean }?): string
	local rng = random or Random.new()
	for _ = 1, MAX_DRAWS do
		local streamId = draw(rng, STREAM_LENGTH)
		if ids.isClean(code .. streamId) and not (taken and taken[streamId]) then
			return streamId
		end
	end
	error("ids.newStreamId: couldn't find a free stream ID")
end

-- How the desk shows an ID: `Footsteps-KAFMR`, or with a stream ID, `Footsteps-KAFMR · TKM`
function ids.format(id: string, streamId: string?): string
	return if streamId then id .. " · " .. streamId else id
end

return table.freeze(ids)
