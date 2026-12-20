local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local LocalPlayer = Players.LocalPlayer
local vape = shared.vape

local sharedFolder = ReplicatedStorage:WaitForChild('Shared')
local Items = require(sharedFolder:WaitForChild('Items'))
local Frostbite = require(sharedFolder:WaitForChild('Frostbite'))
local Arrows = require(sharedFolder:WaitForChild('Arrows'))
local Config = require(sharedFolder:WaitForChild('Config'))
local Combat = require(sharedFolder:WaitForChild('Combat'))

local clientFolder = LocalPlayer.PlayerScripts:WaitForChild('Client')
local Interaction = require(clientFolder.Combat:WaitForChild('Interaction'))
local Movement = require(clientFolder.Character:WaitForChild('Movement'))
local Animator = require(clientFolder.Character:WaitForChild('CharacterAnimator'))
local DuelRounds = require(clientFolder.UI:WaitForChild('DuelRounds'))
local AimAssist = vape.Libraries.aimAssist
local targetInfo = vape.Libraries.targetinfo

local ICICLE = Frostbite.ITEM
local BOW = Items.BOW
local CROSSBOW = Items.CROSSBOW
local TRIDENT = Items.TRIDENT

local AutoShoot
local AutoIcicle
local AutoBow
local AutoCrossbow
local AutoTrident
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

local function targetIsAlive(target)
	if target.dead or target.invis then
		return false
	end

	local player = Players:GetPlayerByUserId(target.uid)
	local health
	if player then
		health = tonumber(player:GetAttribute('Health'))
	else
		local success, model = pcall(Animator.modelOf, target)
		health = success and model and tonumber(model:GetAttribute('Health'))
	end
	return health == nil or health > 0
end

local function targetAllowed(target)
	if target.isSnow then
		-- Snowman projectiles are not characters and TridentAim ignores them too.
		return false
	end

	local isReal = Players:GetPlayerByUserId(target.uid) ~= nil
	local killaura = vape.Modules.Killaura
	if not killaura then
		return true
	end

	local option = killaura.Options[isReal and 'Target real players' or 'Target bots']
	return not option or option.Enabled
end

local function targetPosition(target)
	local physics = Config.Physics
	local height = target.sneak and physics.sneakHeight or physics.height
	return Vector3.new(target.x, target.y + height * 0.5, target.z)
end

local function clearProjectileTargetInfo()
	if targetInfo and targetInfoEntity then
		targetInfo.Targets[targetInfoEntity] = nil
	end
	targetInfoEntity = nil
end

local function updateProjectileTargetInfo(target)
	if not targetInfo then
		return
	end

	local player = Players:GetPlayerByUserId(target.uid)
	local success, model = pcall(Animator.modelOf, target)
	if not success or not model then
		return
	end

	if targetInfoEntity and targetInfoEntity.Uid ~= target.uid then
		clearProjectileTargetInfo()
	end
	if not targetInfoEntity then
		targetInfoEntity = { Uid = target.uid }
	end

	local health
	if player then
		health = tonumber(player:GetAttribute('Health'))
	else
		health = tonumber(model:GetAttribute('Health'))
	end
	targetInfoEntity.Player = player
	targetInfoEntity.Character = model
	targetInfoEntity.Health = health or 0
	targetInfoEntity.MaxHealth = (Combat and Combat.MAX_HEALTH) or 20
	targetInfo.Targets[targetInfoEntity] = os.clock() + 1.5
end

local function expirePreviousTargetInfo()
	if not targetInfoEntity or not targetInfo then
		return
	end
	for _, candidate in Animator.targets() do
		if candidate.uid == targetInfoEntity.Uid and targetIsAlive(candidate) then
			return
		end
	end
	clearProjectileTargetInfo()
end

local function findTarget(maxRange)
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
			and targetIsAlive(target)
			and targetAllowed(target)
			and not inSafeZone(Config.SafeZone, target.x, target.y, target.z)
		then
			local distance = (targetPosition(target) - Vector3.new(state.x, state.y, state.z)).Magnitude
			if distance <= maxRange then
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

local function heldProjectile()
	local heldId = Interaction.heldId()
	if heldId == ICICLE and AutoIcicle.Enabled then
		return 'icicle'
	elseif heldId == BOW and AutoBow.Enabled then
		return 'bow'
	elseif heldId == CROSSBOW and AutoCrossbow.Enabled then
		return 'crossbow'
	elseif heldId == TRIDENT and AutoTrident.Enabled then
		return 'trident'
	end
	return nil
end

local function aimVector(target, speed, gravity)
	local state = Movement.state
	local physics = Config.Physics
	local eyeY = state.y + (state.crouching and physics.sneakEyeHeight or physics.eyeHeight)
	local targetPos = targetPosition(target)
	local dx = targetPos.X - state.x
	local dy = targetPos.Y - eyeY
	local dz = targetPos.Z - state.z
	local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
	local travel = distance / speed

	local targetVX = target.x - (target.xo or target.x)
	local targetVY = target.y - (target.yo or target.y)
	local targetVZ = target.z - (target.zo or target.z)
	local drop = 0.5 * gravity * travel * travel

	local aimX = targetPos.X + targetVX * travel
	local aimY = targetPos.Y + targetVY * travel + drop
	local aimZ = targetPos.Z + targetVZ * travel

	local desiredX = (aimX - state.x) / travel
	local desiredY = (aimY - eyeY) / travel
	local desiredZ = (aimZ - state.z) / travel

	local playerVX = state.x - (state.px or state.x)
	local playerVY = state.onGround and 0 or state.y - (state.py or state.y)
	local playerVZ = state.z - (state.pz or state.z)

	local direction = Vector3.new(desiredX - playerVX, desiredY - playerVY, desiredZ - playerVZ)
	if direction.Magnitude < 1e-5 then
		direction = Vector3.new(0, 0, -1)
	end

	return Vector3.new(state.x, eyeY, state.z), direction.Unit
end

-- Runs inside the wrapped Interaction.tick call. Returning a direction makes the
-- game use it instead of the real camera look vector for this frame only.
local function silentAimProvider(eyePosition, lookVector)
	expirePreviousTargetInfo()
	local kind = heldProjectile()
	local state = Movement.state
	local paused = not state
		or Movement.dead
		or Interaction.isEating()
		or (DuelRounds.held and DuelRounds.held())

	AutoShoot.Aiming = false
	AutoShoot.HeldKind = kind
	AutoShoot.TargetUid = nil

	if not kind or paused then
		AutoShoot.Status = 'waiting'
		return nil
	end

	local effectiveRange = kind == 'trident' and math.min(Range.Value, Arrows.HOMING_RANGE) or Range.Value
	local target = findTarget(effectiveRange)
	if not target then
		AutoShoot.Status = 'waiting'
		return nil
	end

	local direction
	if kind == 'trident' then
		-- TridentAim uses a tight 6° lock cone. Point straight at the target so
		-- the game's own targeting picks it, while the camera remains untouched.
		direction = (targetPosition(target) - eyePosition).Unit
	else
		local speed
		local gravity
		if kind == 'icicle' then
			speed = Frostbite.SPEED
			gravity = Frostbite.GRAVITY
		elseif kind == 'bow' then
			local chargingId, ticks = Interaction.charging()
			local power = 1
			if chargingId == BOW and ticks then
				power = Items.shotPower(ticks) or Items.BOW_MIN_POWER
			end
			speed = Arrows.SPEED * math.max(power, Items.BOW_MIN_POWER)
			gravity = Arrows.GRAVITY
		elseif kind == 'crossbow' then
			speed = Arrows.CROSSBOW_SPEED
			gravity = Arrows.BOLT_GRAVITY
		end

		if not speed then
			AutoShoot.Status = 'waiting'
			return nil
		end
		local _, aimedDirection = aimVector(target, speed, gravity)
		direction = aimedDirection
	end

	AutoShoot.Aiming = true
	AutoShoot.TargetUid = target.uid
	AutoShoot.Status = 'aiming'
	updateProjectileTargetInfo(target)
	return direction
end

AutoShoot = vape.Categories.Combat:CreateModule({
	Name = 'AutoShoot',
	Function = function(callback)
		if not callback then
			AimAssist.unregister('AutoShoot')
			clearProjectileTargetInfo()
			AutoShoot.Aiming = false
			AutoShoot.HeldKind = nil
			AutoShoot.TargetUid = nil
			AutoShoot.Status = 'disabled'
			return
		end

		AutoShoot.Aiming = false
		AutoShoot.HeldKind = nil
		AutoShoot.TargetUid = nil
		AutoShoot.Status = 'waiting'
		AimAssist.register('AutoShoot', silentAimProvider)
		print(string.format(
			'[AutoShoot] enabled — silent aim: icicle=%s, bow=%s, crossbow=%s, trident=%s, range=%.0f',
			tostring(AutoIcicle.Enabled),
			tostring(AutoBow.Enabled),
			tostring(AutoCrossbow.Enabled),
			tostring(AutoTrident.Enabled),
			Range.Value
		))
	end,
	Tooltip = 'Silently redirects your held projectile at the target while you right-click it yourself. It never moves your camera or switches slots.'
})

AutoIcicle = AutoShoot:CreateToggle({
	Name = 'Auto Icicle',
	Default = true,
	Tooltip = 'Silently aims your held Icicle when you right-click to throw it.'
})

AutoBow = AutoShoot:CreateToggle({
	Name = 'Auto Bow',
	Default = true,
	Tooltip = 'Silently aims your held Bow while you charge; release right-click yourself to shoot.'
})

AutoCrossbow = AutoShoot:CreateToggle({
	Name = 'Auto Crossbow',
	Default = true,
	Tooltip = 'Silently aims your held Crossbow while you right-click to load or fire.'
})

AutoTrident = AutoShoot:CreateToggle({
	Name = 'Auto Trident',
	Default = true,
	Tooltip = 'Silently aims your held Trident while you hold right-click; release to throw.'
})

Range = AutoShoot:CreateSlider({
	Name = 'Range',
	Min = 5,
	Max = 60,
	Default = 32,
	Decimal = 1,
	Suffix = 'studs',
	Tooltip = 'Maximum aim-assist range.'
})
