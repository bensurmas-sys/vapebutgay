local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local LocalPlayer = Players.LocalPlayer
local vape = shared.vape

local sharedFolder = ReplicatedStorage:WaitForChild('Shared')
local Items = require(sharedFolder:WaitForChild('Items'))
local clientFolder = LocalPlayer.PlayerScripts:WaitForChild('Client')
local Interaction = require(clientFolder.Combat:WaitForChild('Interaction'))
local Movement = require(clientFolder.Character:WaitForChild('Movement'))
local Input = require(clientFolder.Core:WaitForChild('Input'))

local GOLDEN_APPLE = Items.GOLDEN_APPLE

local AutoEat
local Threshold
local runId = 0

local function findAppleSlot()
	for slot = 1, 9 do
		if Interaction.hotbar[slot] == GOLDEN_APPLE and (Interaction.counts[slot] or 0) > 0 then
			return slot
		end
	end
	return nil
end

AutoEat = vape.Categories.Inventory:CreateModule({
	Name = 'AutoEat',
	Function = function(callback)
		runId += 1
		local currentRun = runId

		if not callback then
			Input.setVirtual('use', false)
			AutoEat.Status = 'disabled'
			return
		end

		AutoEat.Eats = 0
		AutoEat.Status = 'waiting'
		print(string.format('[AutoEat] enabled — eat Golden Apple at or below %.1f HP', Threshold.Value))

		task.spawn(function()
			local function stopUseAndRestore(slot, previousSlot)
				Input.setVirtual('use', false)
				task.wait(0.05)
				if Interaction.selected == slot then
					Interaction.select(previousSlot)
				end
			end

			while AutoEat.Enabled and runId == currentRun do
				local health = tonumber(LocalPlayer:GetAttribute('Health')) or 0
				local autoTrap = vape.Modules.AutoTrap
				local autoShoot = vape.Modules.AutoShoot
				local autoGrapple = vape.Modules.AutoGrapple
				local trapBusy = autoTrap and autoTrap.Enabled and autoTrap.Busy
				local protectedBusy = trapBusy
					or (autoShoot and autoShoot.Enabled and autoShoot.Busy)
					or (autoGrapple and autoGrapple.Enabled and autoGrapple.Busy)
				local shouldEat = not Movement.dead and not protectedBusy and health > 0 and health <= Threshold.Value
				local appleSlot = shouldEat and not Interaction.isEating() and findAppleSlot()

				if appleSlot then
					local previousSlot = Interaction.selected
					AutoEat.Status = 'starting'
					Interaction.select(appleSlot)
					task.wait(0.05)
					Input.setVirtual('use', true)

					local started = false
					local attemptStarted = os.clock()
					local startDeadline = attemptStarted + 0.45
					while os.clock() < startDeadline and AutoEat.Enabled and runId == currentRun do
						task.wait()
						if Interaction.isEating() then
							started = true
							break
						end
					end

					if started then
						AutoEat.Status = 'eating'
						AutoEat.LastStartLatency = os.clock() - attemptStarted
						local eatStarted = os.clock()
						local finishDeadline = os.clock() + 3
						while Interaction.isEating() and os.clock() < finishDeadline and AutoEat.Enabled and runId == currentRun do
							task.wait()
						end

						if not Interaction.isEating() and AutoEat.Enabled and runId == currentRun then
							AutoEat.Eats += 1
							AutoEat.LastEatDuration = os.clock() - eatStarted
						end

						stopUseAndRestore(appleSlot, previousSlot)
						AutoEat.Status = 'cooldown'
						task.wait(0.15)
					else
						stopUseAndRestore(appleSlot, previousSlot)
						AutoEat.Status = 'retrying'
						task.wait(0.12)
					end
				else
					AutoEat.Status = 'waiting'
					task.wait(0.03)
				end
			end

			Input.setVirtual('use', false)
		end)
	end,
	Tooltip = 'Automatically switches to and eats a Golden Apple when your health drops to the threshold.'
})

Threshold = AutoEat:CreateSlider({
	Name = 'Health threshold',
	Min = 1,
	Max = 20,
	Default = 12,
	Decimal = 10,
	Suffix = 'HP',
	Tooltip = 'Eat a Golden Apple when your health is at or below this value.'
})
