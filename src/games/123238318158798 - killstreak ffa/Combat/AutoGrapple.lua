local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local LocalPlayer = Players.LocalPlayer
local vape = shared.vape

local sharedFolder = ReplicatedStorage:WaitForChild('Shared')
local Config = require(sharedFolder:WaitForChild('Config'))
local Grapple = require(sharedFolder:WaitForChild('Grapple'))
local Combat = require(sharedFolder:WaitForChild('Combat'))

local clientFolder = LocalPlayer.PlayerScripts:WaitForChild('Client')
local Interaction = require(clientFolder.Combat:WaitForChild('Interaction'))
local Movement = require(clientFolder.Character:WaitForChild('Movement'))
local Animator = require(clientFolder.Character:WaitForChild('CharacterAnimator'))
local DuelRounds = require(clientFolder.UI:WaitForChild('DuelRounds'))
local AimAssist = vape.Libraries.aimAssist
local targetInfo = vape.Libraries.targetinfo

local AutoGrapple
local Range
local targetInfoEntity

local function inSafeZone(safeZone, x, y, z)
	if not safeZone or y <= safeZone.minY then
		return false
	end

	local dx = x - safeZone.x
	local dz = z - safeZone.z
	return dx * dx + dz * dz <= safeZone.radius * safeZone.radius
end

local function targetAllowed(target)
	if target.isSnow or target.dead or target.invis then
		return false
	end

	-- The game's TridentAim lock only accepts player targets, so avoid aiming at bots.
	local player = Players:GetPlayerByUserId(target.uid)
	if not player then
		return false
	end
	local health = tonumber(player:GetAttribute('Health'))
	if health ~= nil and health <= 0 then
		return false
	end
	local killaura = vape.Modules.Killaura
	if not killaura then
		return true
	end

	local option = killaura.Options['Target real players']
	return not option or option.Enabled
end

local function targetCenter(target)
	local physics = Config.Physics
	return Vector3.new(target.x, target.y + (target.sneak and physics.sneakHeight or physics.height) * 0.5, target.z)
end

local function clearGrappleTargetInfo()
	if targetInfo and targetInfoEntity then
		targetInfo.Targets[targetInfoEntity] = nil
	end
	targetInfoEntity = nil
end

local function updateGrappleTargetInfo(target)
	if not targetInfo then
		return
	end

	local player = Players:GetPlayerByUserId(target.uid)
	if not player then
		return
	end

	if targetInfoEntity and targetInfoEntity.Uid ~= target.uid then
		clearGrappleTargetInfo()
	end
	if not targetInfoEntity then
		targetInfoEntity = { Uid = target.uid }
	end

	targetInfoEntity.Player = player
	targetInfoEntity.Character = player.Character
	targetInfoEntity.Health = tonumber(player:GetAttribute('Health')) or 0
	targetInfoEntity.MaxHealth = (Combat and Combat.MAX_HEALTH) or 20
	targetInfo.Targets[targetInfoEntity] = os.clock() + 1.5
end

local function findTarget(eyePosition)
	local state = Movement.state
	if not state or inSafeZone(Config.SafeZone, state.x, state.y, state.z) then
		return nil
	end

	local killaura = vape.Modules.Killaura
	local preferredUid = killaura and killaura.CurrentTargetUid
	local preferredTarget
	local bestTarget
	local bestDistance

	for _, target in Animator.targets() do
		if
			target.uid ~= LocalPlayer.UserId
			and not target.dead
			and targetAllowed(target)
			and not inSafeZone(Config.SafeZone, target.x, target.y, target.z)
		then
			local distance = (targetCenter(target) - eyePosition).Magnitude
			if distance <= Range.Value then
				if target.uid == preferredUid then
					preferredTarget = target
				elseif not bestDistance or distance < bestDistance then
					bestTarget = target
					bestDistance = distance
				end
			end
		end
	end

	return preferredTarget or bestTarget
end

-- The wrapped Interaction.tick passes this substituted look vector to its
-- grapple / TridentAim update. Player camera state is never modified.
local function silentGrappleProvider(eyePosition, lookVector)
	local state = Movement.state
	local ready = Interaction.heldId() == Grapple.ITEM
		and state ~= nil
		and not Movement.dead
		and not Interaction.isEating()
		and not (DuelRounds.held and DuelRounds.held())

	AutoGrapple.Aiming = false
	AutoGrapple.TargetUid = nil

	if not ready then
		AutoGrapple.Status = 'waiting'
		return nil
	end

	local target = findTarget(eyePosition)
	if not target then
		AutoGrapple.Status = 'waiting'
		return nil
	end

	AutoGrapple.Aiming = true
	AutoGrapple.TargetUid = target.uid
	AutoGrapple.Status = 'aiming'
	updateGrappleTargetInfo(target)
	return (targetCenter(target) - eyePosition).Unit
end

AutoGrapple = vape.Categories.Combat:CreateModule({
	Name = 'AutoGrapple',
	Function = function(callback)
		if not callback then
			AimAssist.unregister('AutoGrapple')
			clearGrappleTargetInfo()
			AutoGrapple.Aiming = false
			AutoGrapple.TargetUid = nil
			AutoGrapple.Status = 'disabled'
			return
		end

		AutoGrapple.Aiming = false
		AutoGrapple.TargetUid = nil
		AutoGrapple.Status = 'waiting'
		AimAssist.register('AutoGrapple', silentGrappleProvider)
		print(string.format('[AutoGrapple] enabled — silent aim, range=%.0f', Range.Value))
	end,
	Tooltip = 'Silently aims the Grappling Hook while you hold it and right-click to load then release. It never moves your camera or switches slots.'
})

Range = AutoGrapple:CreateSlider({
	Name = 'Range',
	Min = 5,
	Max = Grapple.RANGE,
	Default = Grapple.RANGE,
	Decimal = 1,
	Suffix = 'studs',
	Tooltip = 'Maximum grappling aim-assist range allowed by the game.'
})
