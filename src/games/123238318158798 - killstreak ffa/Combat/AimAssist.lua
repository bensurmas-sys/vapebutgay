-- Shared silent-aim hook. Providers only substitute the look vector passed to
-- the game's Interaction.tick call; the real camera yaw/pitch is never changed.
local vape = shared.vape

if not vape.Libraries.aimAssist then
	local registry = { providers = {} }
	local Interaction = require(game:GetService('Players').LocalPlayer.PlayerScripts.Client.Combat.Interaction)
	local originalTick = Interaction.tick

	local function wrapper(eyePosition, lookVector)
		local aimedVector = lookVector
		for _, provider in pairs(registry.providers) do
			local ok, result = pcall(provider, eyePosition, aimedVector)
			if ok and typeof(result) == 'Vector3' then
				aimedVector = result
			elseif not ok then
				registry.lastError = tostring(result)
			end
		end
		return originalTick(eyePosition, aimedVector)
	end
	registry.wrapper = wrapper
	registry.originalTick = originalTick

	function registry.register(name, provider)
		registry.providers[name] = provider
		Interaction.tick = wrapper
	end

	function registry.unregister(name)
		registry.providers[name] = nil
		if next(registry.providers) == nil and Interaction.tick == wrapper then
			Interaction.tick = originalTick
		end
	end

	vape.Libraries.aimAssist = registry
end
