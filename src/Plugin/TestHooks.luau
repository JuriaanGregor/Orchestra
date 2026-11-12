--!strict
--[[
	A BindableFunction in CoreGui that runs the plugin's actions without its UI, for testing the flow from Studio's
	command bar or an automation tool. One per plugin instance: `OrchestraPluginTest_Edit`, `..._Client`.

	Invoke(command, ...) returns `{ Ok = true, Result = ... }` or `{ Ok = false, Error = message }`.
]]

local CoreGui = game:GetService("CoreGui")

local function TestHooks(context: string, commands: { [string]: (...any) -> any }): () -> ()
	local hook = Instance.new("BindableFunction")
	hook.Name = "OrchestraPluginTest_" .. context
	hook.OnInvoke = function(command: any, ...: any)
		local handler = commands[command]
		if not handler then
			return { Ok = false, Error = "Unknown command " .. tostring(command) }
		end

		local ok, result = pcall(handler, ...)
		if not ok then
			return { Ok = false, Error = tostring(result) }
		end
		return { Ok = true, Result = result }
	end

	local placed = pcall(function()
		hook.Parent = CoreGui
	end)
	if not placed then
		hook:Destroy()
		return function() end
	end

	return function()
		hook:Destroy()
	end
end

return TestHooks
