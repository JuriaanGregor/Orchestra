--!strict
--[[
	Where an emitter or a listener is in the world, for Locate and the Streams list.

	GetWorldCFrame needs a capability plugins don't have, so this follows the same rule the instance does: with
	PositionType Parent it's where its parent is, with Instance it's where its PositionInstance is. An Attachment is at
	its WorldPosition, a part at its Position, a model at its pivot, and a camera where it looks from.
]]

local function placeOf(instance: Instance?): Vector3?
	if not instance then
		return nil
	elseif instance:IsA("Attachment") then
		return instance.WorldPosition
	elseif instance:IsA("BasePart") then
		return instance.Position
	elseif instance:IsA("Model") then
		return instance:GetPivot().Position
	elseif instance:IsA("Camera") then
		return instance.CFrame.Position
	end
	return nil
end

-- The instance whose place an emitter or listener takes
local function holderOf(instance: Instance): Instance?
	local ok, positionType = pcall(function()
		return (instance :: any).PositionType
	end)
	if ok and positionType and positionType.Name == "Instance" then
		local positionInstance = (instance :: any).PositionInstance
		if positionInstance then
			return positionInstance
		end
	end
	return instance.Parent
end

local positions = {}

-- Where `instance` (an AudioEmitter or AudioListener) is, or nil when it isn't anywhere in the world
function positions.of(instance: Instance?): Vector3?
	if not instance then
		return nil
	end
	return placeOf(holderOf(instance))
end

-- The part or model holding an emitter, for a Highlight; nil when it isn't held by one
function positions.holder(instance: Instance): Instance?
	local holder = holderOf(instance)
	if holder and holder:IsA("Attachment") then
		holder = holder.Parent
	end
	if holder and (holder:IsA("BasePart") or holder:IsA("Model")) then
		return holder
	end
	return nil
end

-- What a label goes on: the attachment or part holding an emitter
function positions.anchor(instance: Instance): Instance?
	local holder = holderOf(instance)
	if holder and (holder:IsA("Attachment") or holder:IsA("BasePart") or holder:IsA("Model")) then
		return holder
	end
	return nil
end

return table.freeze(positions)
