local LocalPlayer = game:GetService('Players').LocalPlayer
local vape = shared.vape

local clientFolder = LocalPlayer.PlayerScripts:WaitForChild('Client')
local Movement = require(clientFolder.Character:WaitForChild('Movement'))
local originalSpeedMult = Movement.speedMult

local Speed
local Multiplier
local speedOverride

Speed = vape.Categories.Blatant:CreateModule({
	Name = 'Speed',
	Function = function(callback)
		if callback then
			speedOverride = function()
				return originalSpeedMult() * Multiplier.Value
			end
			Movement.speedMult = speedOverride
			Speed.Active = true
			print(string.format('[Speed] active — movement multiplier %.2fx', Multiplier.Value))
		else
			if Movement.speedMult == speedOverride then
				Movement.speedMult = originalSpeedMult
			end
			speedOverride = nil
			Speed.Active = false
			print('[Speed] disabled — movement multiplier restored')
		end
	end,
	Tooltip = 'Increases ground movement acceleration using this game\'s movement speed multiplier.'
})

Multiplier = Speed:CreateSlider({
	Name = 'Multiplier',
	Min = 1.1,
	Max = 3,
	Default = 1.5,
	Decimal = 100,
	Suffix = 'x',
	Tooltip = 'Higher values are faster but more likely to be noticed by movement validation.'
})
