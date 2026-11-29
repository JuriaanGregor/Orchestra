--!strict
--[[
	The before/after rows the Review view shows for a stored preset: what Publish would change in its module.

	Both definitions are plain (effects by name). Each is flattened to rows such as `Music › Volume`,
	`Main › Glue › Ratio` or `Footsteps-KAFMR › Volume` (a source, by its source ID), in definition order, and the rows
	that differ are returned. Volumes also show their level in dB.
]]

export type Row = {
	Path: { string },
	Before: string?,
	After: string?,
}

local TRANSITION_KEYS = { "Time", "EasingStyle", "EasingDirection" }
local ENTRY_KEYS = { "Effect", "After", "Bypass" }

local function sortedKeys(map: { [string]: any }): { string }
	local keys = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

local function number(value: number): string
	local text = string.format("%.3f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return if text == "-0" then "0" else text
end

local function value(raw: any): string
	local kind = typeof(raw)
	if kind == "number" then
		return number(raw)
	elseif kind == "EnumItem" then
		return raw.Name
	elseif kind == "NumberRange" then
		return number(raw.Min) .. " – " .. number(raw.Max)
	end
	return tostring(raw)
end

local function volume(raw: number): string
	if raw <= 0 then
		return number(raw) .. " (−∞ dB)"
	end

	local db = 20 * math.log10(raw)
	local sign = if db > 0.05 then "+" elseif db < -0.05 then "−" else ""
	return string.format("%s (%s%.1f dB)", number(raw), sign, math.abs(db))
end

local function flatten(definition: { [string]: any }?): { { Path: { string }, Value: string } }
	local rows = {}
	if not definition then
		return rows
	end

	local function add(path: { string }, text: string)
		table.insert(rows, { Path = path, Value = text })
	end

	local function transition(prefix: { string }, raw: { [string]: any }?)
		if not raw then
			return
		end
		for _, key in TRANSITION_KEYS do
			if raw[key] ~= nil then
				local path = table.clone(prefix)
				table.insert(path, "Transition")
				table.insert(path, key)
				add(path, value(raw[key]))
			end
		end
	end

	local function gain(chain: string, raw: { [string]: any })
		if raw.Volume ~= nil then
			add({ chain, "Volume" }, volume(raw.Volume))
		end

		transition({ chain }, raw.Transition)

		-- An Id can appear twice in one list (removed, then added back); the second gets a number
		local seen: { [string]: number } = {}
		for _, entry in raw.Inserts or {} do
			local count = (seen[entry.Id] or 0) + 1
			seen[entry.Id] = count
			local label = if count > 1 then string.format("%s #%d", entry.Id, count) else entry.Id

			if entry.Remove then
				add({ chain, label }, "removed")
				continue
			end

			for _, key in ENTRY_KEYS do
				if entry[key] ~= nil then
					add({ chain, label, key }, value(entry[key]))
				end
			end

			for _, prop in sortedKeys(entry.Props or {}) do
				add({ chain, label, prop }, value(entry.Props[prop]))
			end
		end
	end

	if definition.Device ~= nil then
		add({ "Device" }, value(definition.Device))
	end
	if definition.Extends ~= nil then
		add({ "Extends" }, value(definition.Extends))
	end
	transition({}, definition.Transition)

	for _, bus in sortedKeys(definition.Buses or {}) do
		gain(bus, definition.Buses[bus])
	end
	if definition.Main then
		gain("Main", definition.Main)
	end
	for _, id in sortedKeys(definition.Sources or {}) do
		local source = definition.Sources[id]
		if source.Name ~= nil then
			add({ id, "Name" }, value(source.Name))
		end
		gain(id, source)
	end

	return rows
end

local function key(path: { string }): string
	return table.concat(path, "\0")
end

-- The rows that differ between `before` (nil for a new module) and `after`, in `after`'s order, then rows only
-- `before` had
local function compare(before: { [string]: any }?, after: { [string]: any }): { Row }
	local beforeRows = flatten(before)
	local afterRows = flatten(after)

	local beforeByKey: { [string]: string } = {}
	for _, row in beforeRows do
		beforeByKey[key(row.Path)] = row.Value
	end

	local result: { Row } = {}
	local inAfter: { [string]: boolean } = {}
	for _, row in afterRows do
		local rowKey = key(row.Path)
		inAfter[rowKey] = true
		local old = beforeByKey[rowKey]
		if old ~= row.Value then
			table.insert(result, { Path = row.Path, Before = old, After = row.Value })
		end
	end

	for _, row in beforeRows do
		if not inAfter[key(row.Path)] then
			table.insert(result, { Path = row.Path, Before = row.Value, After = nil })
		end
	end

	return result
end

return table.freeze({
	compare = compare,
	volume = volume,
})
