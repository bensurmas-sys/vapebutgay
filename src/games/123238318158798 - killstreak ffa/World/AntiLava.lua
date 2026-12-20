local ReplicatedStorage = game:GetService('ReplicatedStorage')
local LocalPlayer = game:GetService('Players').LocalPlayer
local vape = shared.vape

local sharedFolder = ReplicatedStorage:WaitForChild('Shared')
local Physics = require(sharedFolder:WaitForChild('Physics'))
local clientFolder = LocalPlayer.PlayerScripts:WaitForChild('Client')
local Movement = require(clientFolder.Character:WaitForChild('Movement'))

local originalLavaDrag = Physics.LAVA_DRAG
local originalFluidSpeed = Physics.FLUID_SPEED
local originalMoltenSlow = Physics.MOLTEN_SLOW

local AntiLava
local AutoFloat
local runId = 0

AntiLava = vape.Categories.World:CreateModule({
	Name = 'AntiLava',
	Function = function(callback)
		runId += 1
		local currentRun = runId

		if callback then
			Physics.LAVA_DRAG = Physics.WATER_DRAG
			Physics.FLUID_SPEED = Physics.WATER_SPEED
			Physics.MOLTEN_SLOW = 1
			AntiLava.Active = true
			print('[AntiLava] active — lava movement matches water')

			task.spawn(function()
				while AntiLava.Enabled and runId == currentRun do
					local state = Movement.state
					if AutoFloat.Enabled and state and state.inLava and not state.flying and not Movement.dead then
						state.vy = math.max(state.vy, 0.22)
					end
					task.wait()
				end
			end)
		else
			Physics.LAVA_DRAG = originalLavaDrag
			Physics.FLUID_SPEED = originalFluidSpeed
			Physics.MOLTEN_SLOW = originalMoltenSlow
			AntiLava.Active = false
			print('[AntiLava] disabled — lava physics restored')
		end
	end,
	Tooltip = 'Removes heavy lava drag and floats you upward so you can escape. Server burn damage can still apply in lava.'
})

AutoFloat = AntiLava:CreateToggle({
	Name = 'Auto float out',
	Default = true,
	Tooltip = 'Applies upward velocity while you are submerged in lava.'
})
