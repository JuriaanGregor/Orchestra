--!strict
--[[
	Writes a preset definition as the source of a preset ModuleScript, for the plugin's Publish. Pure, so it is easy
	to test.

	The definition is plain data: effects and transforms by name (`"Equalizer"`), as the Studio bridge sends them.
	The output has the shape of the demo presets:

		--!nonstrict
		-- <header comment, kept from the old module>
		local ReplicatedStorage = game:GetService("ReplicatedStorage")

		local Enums = require(ReplicatedStorage.Packages.Orchestra).Enums
		local Effect = Enums.Effect

		-- <description comment, kept from the old module>
		return {
			Extends = "Base",
			...
		}

	The requires are only written when an insert names an effect or transform. Output is deterministic, so storing
	the same mix twice gives the same file: fields in a fixed order, buses and props sorted by name, numbers rounded
	to 3 decimals.

	`analyze` reads an existing module's source: the comments to keep, and whether it's plain data (a single `return`
	of a table, after the standard requires). Publishing replaces everything but the comments, so a module that isn't
	plain would lose code.
]]

export type OrchestraPath = {
	-- The service the package is in, and the path from there
	Service: string,
	Path: { string },
}

export type Options = {
	-- The ModuleScript's name. `Name` is left out when it matches, since RegisterFolder names a preset after its module
	ModuleName: string?,
	-- Comment lines written at the top, under the directives
	Header: { string }?,
	-- Comment lines written right above `return`
	Description: { string }?,
	-- `--!` lines; defaults to `--!nonstrict`
	Directives: { string }?,
	-- Where the generated module requires Orchestra from; defaults to ReplicatedStorage.Packages.Orchestra
	Orchestra: OrchestraPath?,
}

export type Analysis = {
	Directives: { string },
	Header: { string },
	Description: { string },
	-- True when the module is only a `return` of a table after the standard header
	Plain: boolean,
}

-- Stylua's default column width, with tabs counted as 4
local WIDTH = 120
local TAB_WIDTH = 4

-- Which Enums list each name belongs to. Mirrors Enums.Effect and Enums.Transform: this module can't require
-- Enums, as Jest doesn't support require-by-string
local KINDS: { [string]: string } = {
	Chorus = "Effect",
	Compressor = "Effect",
	Distortion = "Effect",
	Echo = "Effect",
	Equalizer = "Effect",
	Flanger = "Effect",
	PitchShifter = "Effect",
	Reverb = "Effect",
	Tremolo = "Effect",
	ChannelMixer = "Transform",
	ChannelSplitter = "Transform",
	Limiter = "Transform",
	Gate = "Transform",
}

local KEYWORDS = {
	["and"] = true,
	["break"] = true,
	["do"] = true,
	["else"] = true,
	["elseif"] = true,
	["end"] = true,
	["false"] = true,
	["for"] = true,
	["function"] = true,
	["if"] = true,
	["in"] = true,
	["local"] = true,
	["nil"] = true,
	["not"] = true,
	["or"] = true,
	["repeat"] = true,
	["return"] = true,
	["then"] = true,
	["true"] = true,
	["until"] = true,
	["while"] = true,
	["continue"] = true,
}

local DEFINITION_KEYS = { "Name", "Device", "Extends", "Transition", "Buses", "Main", "Sources" }
-- Name: sources only
local GAIN_KEYS = { "Name", "Volume", "Transition", "Inserts" }
local ENTRY_KEYS = { "Id", "Effect", "After", "Remove", "Bypass", "Props" }
local TRANSITION_KEYS = { "Time", "EasingStyle", "EasingDirection" }

---------------------------------------------------------------------
-- Values

local function isIdentifier(name: string): boolean
	return string.match(name, "^[%a_][%w_]*$") ~= nil and not KEYWORDS[name]
end

local function quote(text: string): string
	local escaped = string.gsub(text, '[%c"\\]', function(char: string): string
		if char == "\n" then
			return "\\n"
		elseif char == "\t" then
			return "\\t"
		elseif char == "\r" then
			return "\\r"
		elseif char == '"' or char == "\\" then
			return "\\" .. char
		end
		return string.format("\\%03d", string.byte(char))
	end)

	return '"' .. escaped .. '"'
end

local function key(name: string): string
	return if isIdentifier(name) then name else "[" .. quote(name) .. "]"
end

local function number(value: number): string
	if value ~= value then
		error("Can't write NaN", 0)
	elseif value == math.huge then
		return "math.huge"
	elseif value == -math.huge then
		return "-math.huge"
	end

	local text = string.format("%.3f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	if text == "-0" then
		text = "0"
	end

	return text
end

local function scalar(value: any): string
	local kind = typeof(value)

	if kind == "number" then
		return number(value)
	elseif kind == "boolean" then
		return tostring(value)
	elseif kind == "string" then
		return quote(value)
	elseif kind == "EnumItem" then
		return tostring(value)
	elseif kind == "NumberRange" then
		return string.format("NumberRange.new(%s, %s)", number(value.Min), number(value.Max))
	elseif kind == "Vector2" then
		return string.format("Vector2.new(%s, %s)", number(value.X), number(value.Y))
	elseif kind == "Vector3" then
		return string.format("Vector3.new(%s, %s, %s)", number(value.X), number(value.Y), number(value.Z))
	elseif kind == "Color3" then
		return string.format("Color3.new(%s, %s, %s)", number(value.R), number(value.G), number(value.B))
	end

	error(string.format("Can't write a %s value", kind), 0)
end

---------------------------------------------------------------------
-- Layout

-- A table to write: its items in order, and whether it must break over lines
type Node = {
	Items: { { Key: string?, Value: Node | string } },
	Multiline: boolean?,
}

local function node(multiline: boolean?): Node
	return { Items = {}, Multiline = multiline }
end

local function add(target: Node, name: string?, value: (Node | string)?)
	if value ~= nil then
		table.insert(target.Items, { Key = name, Value = value })
	end
end

local function inline(value: Node | string): string?
	if typeof(value) == "string" then
		return value
	end

	local tableNode = value :: Node
	if tableNode.Multiline then
		return nil
	end

	if #tableNode.Items == 0 then
		return "{}"
	end

	local parts = {}
	for _, item in tableNode.Items do
		local text = inline(item.Value)
		if not text then
			return nil
		end
		table.insert(parts, if item.Key then key(item.Key) .. " = " .. text else text)
	end

	return "{ " .. table.concat(parts, ", ") .. " }"
end

-- Writes `value` after `prefix` (the key and " = ", or nothing) at `depth` tabs, followed by `suffix`
local function write(value: Node | string, depth: number, prefix: string, suffix: string): string
	local indent = string.rep("\t", depth)
	local text = inline(value)
	if text and depth * TAB_WIDTH + #prefix + #text + #suffix <= WIDTH then
		return indent .. prefix .. text .. suffix
	end

	local tableNode = value :: Node
	if #tableNode.Items == 0 then
		return indent .. prefix .. "{}" .. suffix
	end

	local lines = { indent .. prefix .. "{" }
	for _, item in tableNode.Items do
		local itemPrefix = if item.Key then key(item.Key) .. " = " else ""
		table.insert(lines, write(item.Value, depth + 1, itemPrefix, ","))
	end
	table.insert(lines, indent .. "}" .. suffix)

	return table.concat(lines, "\n")
end

---------------------------------------------------------------------
-- Definitions

local function sortedKeys(map: { [string]: any }): { string }
	local keys = {}
	for name in map do
		table.insert(keys, name)
	end
	table.sort(keys)
	return keys
end

local function transitionNode(transition: { [string]: any }?): Node?
	if not transition then
		return nil
	end

	local result = node()
	for _, name in TRANSITION_KEYS do
		local value = transition[name]
		add(result, name, if value ~= nil then scalar(value) else nil)
	end
	return result
end

local function propsNode(props: { [string]: any }?): Node?
	if not props then
		return nil
	end

	local result = node()
	for _, name in sortedKeys(props) do
		add(result, name, scalar(props[name]))
	end
	return result
end

local function entryNode(entry: { [string]: any }, used: { [string]: boolean }): Node
	local result = node()

	for _, name in ENTRY_KEYS do
		local value = entry[name]
		if value == nil then
			continue
		end

		if name == "Effect" then
			local kind = KINDS[value]
			if not kind then
				error(string.format("Insert '%s': unknown effect or transform '%s'", tostring(entry.Id), value), 0)
			end
			used[kind] = true
			add(result, name, kind .. "." .. value)
		elseif name == "Props" then
			add(result, name, propsNode(value))
		else
			add(result, name, scalar(value))
		end
	end

	return result
end

local function gainNode(gain: { [string]: any }, used: { [string]: boolean }, multiline: boolean?): Node
	local result = node(multiline)

	for _, name in GAIN_KEYS do
		local value = gain[name]
		if value == nil then
			continue
		end

		if name == "Volume" or name == "Name" then
			add(result, name, scalar(value))
		elseif name == "Transition" then
			add(result, name, transitionNode(value))
		else
			-- One insert can sit on one line; a chain of several reads better one per line
			local inserts = node(#value > 1)
			for _, entry in value do
				add(inserts, nil, entryNode(entry, used))
			end
			add(result, name, inserts)
		end
	end

	return result
end

local function requirePath(path: OrchestraPath): string
	local text = path.Service
	for _, part in path.Path do
		text ..= if isIdentifier(part) then "." .. part else "[" .. quote(part) .. "]"
	end
	return text
end

--[[
	Writes the module source for `definition`.
]]
local function definition(preset: { [string]: any }, options: Options?): string
	local opts: Options = options or {}
	local used: { [string]: boolean } = {}

	local root = node(true)
	for _, name in DEFINITION_KEYS do
		local value = preset[name]
		if value == nil then
			continue
		end

		if name == "Name" then
			if value ~= opts.ModuleName then
				add(root, name, scalar(value))
			end
		elseif name == "Transition" then
			add(root, name, transitionNode(value))
		elseif name == "Buses" then
			local buses = node(true)
			for _, bus in sortedKeys(value) do
				add(buses, bus, gainNode(value[bus], used))
			end
			add(root, name, buses)
		elseif name == "Main" then
			add(root, name, gainNode(value, used, true))
		elseif name == "Sources" then
			local sources = node(true)
			for _, id in sortedKeys(value) do
				add(sources, id, gainNode(value[id], used))
			end
			add(root, name, sources)
		else
			add(root, name, scalar(value))
		end
	end

	local directives: { string } = opts.Directives or { "--!nonstrict" }
	local header: { string } = opts.Header or {}
	local description: { string } = opts.Description or {}

	local lines: { string } = {}
	for _, line in directives do
		table.insert(lines, line)
	end
	for _, line in header do
		table.insert(lines, line)
	end

	if used.Effect or used.Transform then
		local path = opts.Orchestra or { Service = "ReplicatedStorage", Path = { "Packages", "Orchestra" } }
		local service = path.Service

		table.insert(lines, string.format("local %s = game:GetService(%s)", service, quote(service)))
		table.insert(lines, "")
		table.insert(lines, string.format("local Enums = require(%s).Enums", requirePath(path)))

		if used.Effect and used.Transform then
			table.insert(lines, "local Effect, Transform = Enums.Effect, Enums.Transform")
		elseif used.Effect then
			table.insert(lines, "local Effect = Enums.Effect")
		else
			table.insert(lines, "local Transform = Enums.Transform")
		end

		table.insert(lines, "")
	elseif #description > 0 then
		table.insert(lines, "")
	end

	for _, line in description do
		table.insert(lines, line)
	end

	table.insert(lines, write(root, 0, "return ", ""))

	return table.concat(lines, "\n") .. "\n"
end

---------------------------------------------------------------------
-- Reading existing modules

-- Lines a plain preset module may have between its header and its description
local HEADER_PATTERNS = {
	'^local [%a_][%w_]* = game:GetService%(".-"%)%s*$',
	"^local Enums = require%(.+%)%.Enums%s*$",
	"^local [%a_][%w_]*,? ?[%a_%w, ]* = Enums%.[%a_][%w_]*[%w_%., ]*$",
}

local function isComment(line: string): boolean
	return string.sub(line, 1, 2) == "--"
end

local function isBlank(line: string): boolean
	return string.match(line, "^%s*$") ~= nil
end

local function analyze(source: string): Analysis
	local lines = string.split(string.gsub(source, "\r\n", "\n"), "\n")
	local result: Analysis = { Directives = {}, Header = {}, Description = {}, Plain = false }

	local index = 1
	while lines[index] and string.sub(lines[index], 1, 3) == "--!" do
		table.insert(result.Directives, lines[index])
		index += 1
	end

	-- The header: comment lines (block comments included) up to the first line that isn't one
	local inBlock = false
	while lines[index] do
		local line = lines[index]
		if inBlock then
			table.insert(result.Header, line)
			inBlock = string.find(line, "]]", 1, true) == nil
		elseif isComment(line) then
			table.insert(result.Header, line)
			inBlock = string.match(line, "^%-%-%[=*%[") ~= nil and string.find(line, "]]", 5, true) == nil
		else
			break
		end
		index += 1
	end
	local headerEnd = index - 1

	local returnIndex = nil
	for lineIndex = #lines, headerEnd + 1, -1 do
		if string.match(lines[lineIndex], "^return%f[%W]") then
			returnIndex = lineIndex
			break
		end
	end

	if not returnIndex then
		return result
	end

	-- The description: comment lines right above `return`, unless they're the header
	local descriptionStart = returnIndex
	while descriptionStart - 1 > headerEnd and isComment(lines[descriptionStart - 1]) do
		descriptionStart -= 1
	end
	for lineIndex = descriptionStart, returnIndex - 1 do
		table.insert(result.Description, lines[lineIndex])
	end

	-- Plain: only the standard requires before it, a `return {`, and nothing at the top level after the table
	for lineIndex = headerEnd + 1, descriptionStart - 1 do
		local line = lines[lineIndex]
		if isBlank(line) or isComment(line) then
			continue
		end

		local allowed = false
		for _, pattern in HEADER_PATTERNS do
			if string.match(line, pattern) then
				allowed = true
				break
			end
		end
		if not allowed then
			return result
		end
	end

	local returnLine = lines[returnIndex]
	if string.match(returnLine, "^return {%s*}%s*$") then
		result.Plain = true
	elseif string.match(returnLine, "^return {%s*$") then
		local closed = false
		for lineIndex = returnIndex + 1, #lines do
			local line = lines[lineIndex]
			if isBlank(line) or string.match(line, "^%s") then
				continue
			end

			if not closed and string.match(line, "^}%s*$") then
				closed = true
			elseif not isComment(line) then
				return result
			end
		end
		result.Plain = closed
	end

	return result
end

return table.freeze({
	definition = definition,
	analyze = analyze,
})
