local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local LocalPlayer = Players.LocalPlayer
local vape = shared.vape

local Killaura
local Range
local AttackDelay
local TargetRealPlayers
local TargetBots
local TargetSnowmen
local FakeCrit
local gameApi
local runId = 0
local targetInfo = vape.Libraries.targetinfo
local targetInfoEntity
local clearTargetInfo
local movementTickOriginal
local movementTickHook
local movementTable

local function getGameApi()
	if gameApi then
		return gameApi
	end

	local playerScripts = LocalPlayer:FindFirstChild('PlayerScripts')
	local client = playerScripts and playerScripts:FindFirstChild('Client')
	local combatFolder = client and client:FindFirstChild('Combat')
	local characterFolder = client and client:FindFirstChild('Character')
	local sharedFolder = ReplicatedStorage:FindFirstChild('Shared')
	local remotesFolder = ReplicatedStorage:FindFirstChild('Remotes')

	if not (combatFolder and characterFolder and sharedFolder and remotesFolder) then
		return nil
	end

	local modules = {
		Interaction = combatFolder:FindFirstChild('Interaction'),
		Movement = characterFolder:FindFirstChild('Movement'),
		Animator = characterFolder:FindFirstChild('CharacterAnimator'),
		Config = sharedFolder:FindFirstChild('Config'),
		Combat = sharedFolder:FindFirstChild('Combat'),
		Items = sharedFolder:FindFirstChild('Items')
	}

	for _, module in modules do
		if not module then
			return nil
		end
	end

	local results = {}
	for name, module in modules do
		local success, value = pcall(require, module)
		if not success then
			return nil
		end
		results[name] = value
	end

	local combatRemote = remotesFolder:FindFirstChild('Combat')
	if not combatRemote then
		return nil
	end

	gameApi = {
		Interaction = results.Interaction,
		Movement = results.Movement,
		Animator = results.Animator,
		Config = results.Config,
		Combat = results.Combat,
		Items = results.Items,
		CombatRemote = combatRemote
	}
	return gameApi
end

local function inSafeZone(safeZone, x, y, z)
	if not safeZone or y <= safeZone.minY then
		return false
	end

	local dx = x - safeZone.x
	local dz = z - safeZone.z
	return dx * dx + dz * dz <= safeZone.radius * safeZone.radius
end

local function targetDistance(api, state, target)
	local physics = api.Config.Physics
	local eyeY = state.y + (state.crouching and physics.sneakHeight or physics.height)
	local halfWidth = physics.width / 2
	local height = target.sneak and physics.sneakHeight or physics.height
	local nearestX = math.clamp(state.x, target.x - halfWidth, target.x + halfWidth)
	local nearestY = math.clamp(eyeY, target.y, target.y + height)
	local nearestZ = math.clamp(state.z, target.z - halfWidth, target.z + halfWidth)
	local dx = state.x - nearestX
	local dy = eyeY - nearestY
	local dz = state.z - nearestZ
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function targetIsValid(api, target)
	if target.dead or target.invis then
		return false
	end

	local player = Players:GetPlayerByUserId(target.uid)
	local health
	if player then
		health = tonumber(player:GetAttribute('Health'))
	else
		local success, model = pcall(api.Animator.modelOf, target)
		health = success and model and tonumber(model:GetAttribute('Health'))
	end
	return health == nil or health > 0
end

local function targetTypeAllowed(target)
	if target.isSnow then
		return TargetSnowmen.Enabled
	end

	local player = Players:GetPlayerByUserId(target.uid)
	return player and TargetRealPlayers.Enabled or ((not player) and TargetBots.Enabled)
end

local function findTarget(api, state)
	local safeZone = api.Config.SafeZone
	if inSafeZone(safeZone, state.x, state.y, state.z) then
		return nil
	end

	local maxRange = Range.Value
	local focusUid = targetInfoEntity and targetInfoEntity.Uid
	local focusTarget
	local focusDistance
	local focusYaw
	local bestTarget
	local bestDistance
	local bestYaw

	for _, target in api.Animator.targets() do
		if target.uid ~= LocalPlayer.UserId and targetIsValid(api, target) then
			local allowed = targetTypeAllowed(target)

			if allowed and not inSafeZone(safeZone, target.x, target.y, target.z) then
				local distance = targetDistance(api, state, target)
				if distance <= maxRange then
					local yaw = math.atan2(-(target.x - state.x), -(target.z - state.z))

					if target.uid == focusUid then
						focusTarget = target
						focusDistance = distance
						focusYaw = yaw
					elseif (target.hurtTime or 0) <= 0 and (not bestDistance or distance < bestDistance) then
						bestTarget = target
						bestDistance = distance
						bestYaw = yaw
					end
				end
			end
		end
	end

	if focusTarget then
		return focusTarget, focusDistance, focusYaw
	end

	return bestTarget, bestDistance, bestYaw
end

local function targetName(api, target, player)
	if player then
		return player.Name
	end

	local success, model = pcall(api.Animator.modelOf, target)
	return success and model and (model:GetAttribute('DisplayName') or model.Name) or tostring(target.uid)
end

local function updateTargetInfo(api, target, player, model, now)
	Killaura.CurrentTargetUid = target.uid
	if not targetInfo or not model then
		return
	end

	if targetInfoEntity and targetInfoEntity.Uid ~= target.uid then
		targetInfo.Targets[targetInfoEntity] = nil
		targetInfoEntity = nil
	end

	if not targetInfoEntity then
		targetInfoEntity = { Uid = target.uid }
	end

	local entity = targetInfoEntity
	entity.Player = player
	entity.Character = model

	local health
	if player then
		health = tonumber(player:GetAttribute('Health'))
	else
		health = tonumber(model:GetAttribute('Health'))
	end

	entity.Health = health or 0
	entity.MaxHealth = api.Combat.MAX_HEALTH or 20
	targetInfo.Targets[entity] = now + 1.5
end

local function refreshTargetInfo(api, now)
	if not targetInfo or not targetInfoEntity then
		return
	end

	if targetInfo.Targets[targetInfoEntity] == nil then
		targetInfoEntity = nil
		Killaura.CurrentTargetUid = nil
		return
	end

	local uid = targetInfoEntity.Uid
	local target
	for _, candidate in api.Animator.targets() do
		if candidate.uid == uid then
			target = candidate
			break
		end
	end

	if not target or not targetIsValid(api, target) then
		clearTargetInfo()
		return
	end

	local player = Players:GetPlayerByUserId(uid)
	local allowed = targetTypeAllowed(target)
	local state = api.Movement.state
	if not allowed or not state or targetDistance(api, state, target) > Range.Value then
		return
	end

	local success, model = pcall(api.Animator.modelOf, target)
	if not success or not model or not model:IsDescendantOf(workspace) then
		clearTargetInfo()
		return
	end

	updateTargetInfo(api, target, player, model, now)
end

function clearTargetInfo()
	if targetInfo and targetInfoEntity then
		targetInfo.Targets[targetInfoEntity] = nil
	end
	targetInfoEntity = nil
	Killaura.CurrentTargetUid = nil
end

local function removeMovementTickHook()
	if movementTickHook and movementTable and movementTable.tick == movementTickHook then
		movementTable.tick = movementTickOriginal
	end
	movementTickOriginal = nil
	movementTickHook = nil
	movementTable = nil
end

local function installMovementTickHook(api)
	if movementTickHook then
		return
	end

	movementTable = api.Movement
	movementTickOriginal = movementTable.tick
	movementTickHook = function(...)
		local state = movementTable.state
		local results = table.pack(movementTickOriginal(...))
		if Killaura.Enabled and FakeCrit.Enabled and state and state.onGround then
			-- The server ignores the crit bit while its last state packet says
			-- we are grounded. Spoof that bit until sendState runs this frame,
			-- then restore it before the next physics tick.
			state.onGround = false
			task.defer(function()
				if state.onGround == false then
					state.onGround = true
				end
			end)
		end
		return table.unpack(results, 1, results.n)
	end
	movementTable.tick = movementTickHook
end

Killaura = vape.Categories.Blatant:CreateModule({
	Name = 'Killaura',
	Function = function(callback)
		runId += 1
		local currentRun = runId
		if not callback then
			removeMovementTickHook()
			clearTargetInfo()
			return
		end

		clearTargetInfo()

		Killaura.Attacks = 0
		Killaura.LastTarget = nil
		Killaura.LastDistance = 0
		Killaura.LastYaw = 0
		Killaura.LastStrength = 0
		Killaura.LastCritical = false
		Killaura.LastTargetKind = nil
		Killaura.CurrentTargetUid = nil
		Killaura.LastHeartbeat = 0
		Killaura.LoopAlive = true

		local api = getGameApi()
		if api then
			installMovementTickHook(api)
			print(string.format(
				'[Killaura] enabled — range %.1f, interval %.2fs, players=%s, bots=%s, forceCrit=%s',
				Range.Value,
				AttackDelay.Value,
				tostring(TargetRealPlayers.Enabled),
				tostring(TargetBots.Enabled),
				tostring(FakeCrit.Enabled)
			))
		else
			warn('[Killaura] game modules are not available yet')
		end

		task.spawn(function()
			local ok, loopError = xpcall(function()
				local nextAttack = 0
				local lastAttackAt = -math.huge
				local announced = false

				while Killaura.Enabled and runId == currentRun do
					Killaura.LastHeartbeat = os.clock()
					local now = os.clock()
					local gameApiNow = getGameApi()

					if gameApiNow then
						if not movementTickHook then
							installMovementTickHook(gameApiNow)
						end
						refreshTargetInfo(gameApiNow, now)
						local state = gameApiNow.Movement.state
						if not gameApiNow.Movement.dead and state and now >= nextAttack then
							local autoEat = vape.Modules.AutoEat
							local eatingApple = autoEat and autoEat.Enabled
								and (autoEat.Status == 'starting' or autoEat.Status == 'eating' or autoEat.Status == 'retrying')
							local autoTrap = vape.Modules.AutoTrap
							local pausingCombat = eatingApple
								or (autoTrap and autoTrap.Enabled and autoTrap.Busy)
	
							local heldId = gameApiNow.Interaction.heldId() or 0
							local heldItem = gameApiNow.Items.defs[heldId]
							local target, distance, yaw = findTarget(gameApiNow, state)
	
							if not pausingCombat and target and heldItem and heldItem.sword and (target.hurtTime or 0) <= 0 then
								local physics = gameApiNow.Config.Physics
								local tick = gameApiNow.Config.TICK or 0.05
								local naturallyCritical = state.fallDistance > 0 and not state.onGround
								local flags
								if FakeCrit.Enabled then
									-- The server prioritizes sweep/knockback/strong flags over crit,
									-- so send the clean critical-only flag for reliable forced crits.
									flags = 1
								else
									flags = (naturallyCritical and 1 or 0)
										+ (state.sprinting and 2 or 0)
										+ (state.onGround and state.walkDist - state.walkDistO < physics.walkSpeed and 4 or 0)
								end
	
								local strength = 1
								if lastAttackAt > -1e100 then
									local elapsedTicks = math.floor((now - lastAttackAt) / tick)
									strength = gameApiNow.Combat.strength(elapsedTicks, heldId)
								end
	
								-- Also respect a manual swing that happened after our previous attack.
								strength = math.min(strength, gameApiNow.Interaction.attackStrength())
	
								local clock = gameApiNow.Interaction.clock
								local player = Players:GetPlayerByUserId(target.uid)
	
								local success, err = pcall(function()
									gameApiNow.CombatRemote:FireServer(
										'attack',
										target.uid,
										strength,
										flags,
										yaw,
										heldId,
										clock,
										0,
										state.x,
										state.y,
										state.z
									)
									gameApiNow.Interaction.doSwing()
								end)
	
								if success then
									nextAttack = now + AttackDelay.Value
									lastAttackAt = now
									Killaura.Attacks += 1
									Killaura.LastTarget = targetName(gameApiNow, target, player)
									Killaura.LastDistance = distance
									Killaura.LastYaw = yaw
								Killaura.LastStrength = strength
								Killaura.LastCritical = bit32.btest(flags, 1)
								Killaura.LastTargetKind = player and 'player' or 'bot'
								local modelOk, model = pcall(gameApiNow.Animator.modelOf, target)
								if modelOk and model then
									updateTargetInfo(gameApiNow, target, player, model, now)
								end
	
									if not announced then
										announced = true
										print(string.format(
											'[Killaura] attacking %s at %.2f studs (strength %.2f, crit=%s)',
											Killaura.LastTarget,
											distance,
											strength,
											tostring(Killaura.LastCritical)
										))
									end
								else
									warn('[Killaura] attack failed: ' .. tostring(err))
									nextAttack = now + 0.1
								end
							end
						end
					end
	
					task.wait()
				end
			end, debug.traceback)

			Killaura.LoopAlive = false
			if not ok then
				warn('[Killaura] loop error: ' .. tostring(loopError))
			end
		end)
	end,
	Tooltip = 'Attacks nearby players and bots automatically while you move and fight.'
})

TargetRealPlayers = Killaura:CreateToggle({
	Name = 'Target real players',
	Default = true
})

TargetBots = Killaura:CreateToggle({
	Name = 'Target bots',
	Default = true
})

TargetSnowmen = Killaura:CreateToggle({
	Name = 'Target snowmen',
	Default = true,
	Tooltip = 'Lets Killaura attack enemy snowmen/snowman projectiles.'
})

FakeCrit = Killaura:CreateToggle({
	Name = 'Force crit packets',
	Tooltip = 'Sets the critical-hit flag on attacks, even while on the ground.'
})

Range = Killaura:CreateSlider({
	Name = 'Range',
	Min = 1,
	Max = 6,
	Default = 4.5,
	Decimal = 10,
	Suffix = 'studs',
	Tooltip = 'Maximum distance from your eye to a target hitbox.'
})

AttackDelay = Killaura:CreateSlider({
	Name = 'Attack interval',
	Min = 0.2,
	Max = 2,
	Default = 0.6,
	Decimal = 100,
	Suffix = 's',
	Tooltip = 'Time between automatic attacks. Standard swords need 0.6s for a full-strength hit; shorter intervals send weaker hits.'
})
