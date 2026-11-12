--!strict
--[[
	Bypass for effect components, shared by every effect class.

	Bypass uses the effect instance's own `Bypass` property: the signal passes through untouched, while the effect keeps
	its place in the chain, its wires and its settings, so turning it back on restores exactly what was there.
]]

-- No requires, so bypass.spec can load it under Jest (which doesn't support require-by-string)

local bypass = {}

--[=[
	@within Effects
	@method SetBypass
	Bypasses the effect (`true`) or puts it back in (`false`). The effect keeps its place, wires and settings.

	@param bypassed boolean
]=]
function bypass.SetBypass(self: any, bypassed: boolean)
	assert(typeof(bypassed) == "boolean", "SetBypass expects a boolean")
	self.Instance.Bypass = bypassed
end

--[=[
	@within Effects
	@method IsBypassed
	Whether the effect is bypassed.

	@return boolean
]=]
function bypass.IsBypassed(self: any): boolean
	return self.Instance.Bypass
end

-- Adds SetBypass and IsBypassed to an effect class
function bypass.mixin(class: { [string]: any })
	class.SetBypass = bypass.SetBypass
	class.IsBypassed = bypass.IsBypassed
end

return table.freeze(bypass)
