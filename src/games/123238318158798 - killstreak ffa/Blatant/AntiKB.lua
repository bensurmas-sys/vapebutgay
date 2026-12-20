local LocalPlayer = game:GetService('Players').LocalPlayer
local vape = shared.vape

local clientFolder = LocalPlayer.PlayerScripts:WaitForChild('Client')
local Movement = require(clientFolder.Character:WaitForChild('Movement'))
local originalKnockback = Movement.knockback

local AntiKB
local knockbackOverride

knockbackOverride = function()
	AntiKB.Blocked += 1
	AntiKB.LastBlocked = os.clock()
end

AntiKB = vape.Categories.Blatant:CreateModule({
	Name = 'AntiKB',
	Function = function(callback)
		if callback then
			AntiKB.Blocked = 0
			AntiKB.LastBlocked = 0
			Movement.knockback = knockbackOverride
			AntiKB.Active = true
			print('[AntiKB] active — incoming knockback is ignored')
		else
			if Movement.knockback == knockbackOverride then
				Movement.knockback = originalKnockback
			end
			AntiKB.Active = false
			print('[AntiKB] disabled — knockback restored')
		end
	end,
	Tooltip = 'Ignores incoming knockback from hits and explosions.'
})
