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

local LocalPlayer = game:GetService('Players').LocalPlayer
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local vape = shared.vape

local Shared = ReplicatedStorage:WaitForChild('Shared')
local Combat = require(Shared:WaitForChild('Combat'))
local CombatRemote = ReplicatedStorage:WaitForChild('Remotes'):WaitForChild('Combat')
local clientFolder = LocalPlayer.PlayerScripts:WaitForChild('Client')
local Movement = require(clientFolder.Character:WaitForChild('Movement'))

local SAFE_FALL = Combat.FALL_SAFE or 3

local AntiFall
local originalOnLand
local wrapper
local originalRocket
local rocketWrapper
local BlockFireworkLaunch
local diagnosticConnection
local healthConnection
local observedHealth = tonumber(LocalPlayer:GetAttribute('Health'))

local function writeDiagnostic(file, line)
	pcall(function()
		local path = 'newvape/' .. file
		if appendfile then
			appendfile(path, line)
		else
			writefile(path, line)
		end
	end)
end

local function installDiagnostics()
	if diagnosticConnection then
		return
	end

	observedHealth = tonumber(LocalPlayer:GetAttribute('Health'))
	diagnosticConnection = CombatRemote.OnClientEvent:Connect(function(...)
		local args = table.pack(...)
		if tostring(args[1]) == 'hurt' and args[2] == LocalPlayer.UserId then
			local source = tostring(args[7])
			local state = Movement.state
			AntiFall.LastHurtSource = source
			AntiFall.LastHurtAt = os.clock()
			writeDiagnostic(
				'antifall_hurt.txt',
				string.format(
					'source=%s args=[%s,%s,%s,%s] onGround=%s fallDistance=%.3f vy=%.3f health=%s kit=%s\n',
					source,
					tostring(args[3]),
					tostring(args[4]),
					tostring(args[5]),
					tostring(args[6]),
					tostring(state and state.onGround),
					state and state.fallDistance or -1,
					state and state.vy or 0,
					tostring(LocalPlayer:GetAttribute('Health')),
					tostring(LocalPlayer:GetAttribute('Kit'))
				)
			)
		end
	end)

	healthConnection = LocalPlayer:GetAttributeChangedSignal('Health'):Connect(function()
		local health = tonumber(LocalPlayer:GetAttribute('Health')) or 0
		if observedHealth and health < observedHealth then
			local state = Movement.state
			writeDiagnostic(
				'antifall_health.txt',
				string.format(
					'health %.3f -> %.3f onGround=%s fallDistance=%.3f vy=%.3f lastHurtSource=%s kit=%s\n',
					observedHealth,
					health,
					tostring(state and state.onGround),
					state and state.fallDistance or -1,
					state and state.vy or 0,
					tostring(AntiFall.LastHurtSource),
					tostring(LocalPlayer:GetAttribute('Kit'))
				)
			)
		end
		observedHealth = health
	end)
end

local function removeDiagnostics()
	if diagnosticConnection then
		diagnosticConnection:Disconnect()
		diagnosticConnection = nil
	end
	if healthConnection then
		healthConnection:Disconnect()
		healthConnection = nil
	end
end

local function installHook()
	if wrapper then
		return
	end

	originalOnLand = Movement.onLand
	if type(originalOnLand) ~= 'function' then
		warn('[AntiFall] landing handler is not available')
		return
	end

	wrapper = function(fallDistance)
		if AntiFall.Enabled and type(fallDistance) == 'number' and fallDistance > SAFE_FALL then
			AntiFall.Blocked += 1
			AntiFall.LastBlockedDistance = fallDistance
			-- CombatClient only sends the server-side fall-damage remote when
			-- the landed distance is greater than FALL_SAFE. Clamp to the safe
			-- value so the rest of the landing handler can still run.
			return originalOnLand(SAFE_FALL)
		end
		return originalOnLand(fallDistance)
	end
	Movement.onLand = wrapper

	originalRocket = Movement.rocket
	if type(originalRocket) == 'function' then
		rocketWrapper = function(...)
			if AntiFall.Enabled and (not BlockFireworkLaunch or BlockFireworkLaunch.Enabled) then
				AntiFall.BlockedLaunches += 1
				AntiFall.LastBlockedLaunchAt = os.clock()
				return
			end
			return originalRocket(...)
		end
		Movement.rocket = rocketWrapper
	end
end

local function removeHook()
	if wrapper and Movement.onLand == wrapper then
		Movement.onLand = originalOnLand
	end
	if rocketWrapper and Movement.rocket == rocketWrapper then
		Movement.rocket = originalRocket
	end
	wrapper = nil
	originalOnLand = nil
	rocketWrapper = nil
	originalRocket = nil
end

AntiFall = vape.Categories.Blatant:CreateModule({
	Name = 'AntiFall',
	Function = function(callback)
		if callback then
			AntiFall.Blocked = 0
			AntiFall.BlockedLaunches = 0
			AntiFall.LastBlockedDistance = 0
			AntiFall.LastBlockedLaunchAt = 0
			installHook()
			installDiagnostics()
			print('[AntiFall] enabled — landing damage suppressed, Firework launches blocked')
		else
			removeHook()
			removeDiagnostics()
			print('[AntiFall] disabled — landing handler restored')
		end
	end,
	Tooltip = 'Prevents fall damage and cancels incoming Firework launches before they can trigger fall damage.'
})

BlockFireworkLaunch = AntiFall:CreateToggle({
	Name = 'Block Firework launch',
	Default = true,
	Tooltip = 'Cancels the launch applied to you by a Firework Rocket; this is what prevents its delayed fall damage.'
})

local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local LocalPlayer = Players.LocalPlayer
local vape = shared.vape

local sharedFolder = ReplicatedStorage:WaitForChild('Shared')
local Blocks = require(sharedFolder:WaitForChild('Blocks'))
local Items = require(sharedFolder:WaitForChild('Items'))
local Config = require(sharedFolder:WaitForChild('Config'))
local Combat = require(sharedFolder:WaitForChild('Combat'))
local Kits = require(sharedFolder:WaitForChild('Kits'))
local Firework = require(sharedFolder:WaitForChild('Firework'))

local clientFolder = LocalPlayer.PlayerScripts:WaitForChild('Client')
local Interaction = require(clientFolder.Combat:WaitForChild('Interaction'))
local Movement = require(clientFolder.Character:WaitForChild('Movement'))
local Animator = require(clientFolder.Character:WaitForChild('CharacterAnimator'))
local WorldClient = require(clientFolder.World:WaitForChild('WorldClient'))
local DuelRounds = require(clientFolder.UI:WaitForChild('DuelRounds'))
local Sounds = require(clientFolder.Core:WaitForChild('Sounds'))

local CombatRemote = ReplicatedStorage:WaitForChild('Remotes'):WaitForChild('Combat')

local FLINT = Items.FLINT
local LAVA_BUCKET = Items.LAVA_BUCKET
local WEB = Blocks.WEB
local LAVA = Blocks.LAVA
local FIRE = Blocks.FIRE
local TNT = Blocks.TNT
local FIREWORK = Firework.ITEM
local BOMB_COOLDOWN = 1.25

local AutoTrap
local AutoWeb
local AutoFire
local AutoLava
local AutoBomb
local AutoFirework
local Range
local ActionDelay
local runId = 0
local fireworkReadyAt = {}
local bombReadyAt = {}

local function inSafeZone(safeZone, x, y, z)
	if not safeZone or y <= safeZone.minY then
		return false
	end

	local dx = x - safeZone.x
	local dz = z - safeZone.z
	return dx * dx + dz * dz <= safeZone.radius * safeZone.radius
end

local function targetDistance(state, target)
	local physics = Config.Physics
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

local function currentUseReach()
	local kitName = LocalPlayer:GetAttribute('Kit')
	local kit = kitName and Kits.byId[kitName]
	return kit and kit.reach or Combat.REACH
end

local function placeBlockSafely(x, y, z, blockId)
	local originalBlockSound = Sounds.block
	if type(originalBlockSound) == 'function' then
		-- WorldClient.setLocal calls Sounds.block for solid blocks. That function
		-- does a runtime require that fails from an executor-loaded script, which
		-- aborts the prediction before its FireServer packet is sent. Run the
		-- sound handler guarded so the placement itself can still finish.
		Sounds.block = function(...)
			pcall(originalBlockSound, ...)
		end
	end
	local success, err = pcall(WorldClient.placeBlock, x, y, z, blockId)
	if type(originalBlockSound) == 'function' then
		Sounds.block = originalBlockSound
	end
	if not success then
		error(err, 0)
	end
end

local function targetAllowed(target)
	if target.dead or target.isSnow or target.invis then
		return false
	end

	local player = Players:GetPlayerByUserId(target.uid)
	local health = player and tonumber(player:GetAttribute('Health'))
	if health ~= nil and health <= 0 then
		return false
	end
	local isReal = player ~= nil
	local killaura = vape.Modules.Killaura
	if not killaura then
		return true
	end

	local option = killaura.Options[isReal and 'Target real players' or 'Target bots']
	return not option or option.Enabled
end

local function findTarget(state)
	local killaura = vape.Modules.Killaura
	local preferredUid = killaura and killaura.CurrentTargetUid
	local bestTarget
	local bestDistance
	local preferredTarget

	for _, target in Animator.targets() do
		if
			target.uid ~= LocalPlayer.UserId
			and targetAllowed(target)
			and not inSafeZone(Config.SafeZone, target.x, target.y, target.z)
		then
			local distance = targetDistance(state, target)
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

local function bodyCells(target)
	local physics = Config.Physics
	local halfWidth = physics.width / 2 - 0.01
	local height = target.sneak and physics.sneakHeight or physics.height - 0.01
	local cells = {}
	local seen = {}

	for cy = math.floor(target.y), math.floor(target.y + height) do
		for cx = math.floor(target.x - halfWidth), math.floor(target.x + halfWidth) do
			for cz = math.floor(target.z - halfWidth), math.floor(target.z + halfWidth) do
				local key = cx .. ',' .. cy .. ',' .. cz
				if not seen[key] then
					seen[key] = true
					cells[#cells + 1] = { x = cx, y = cy, z = cz }
				end
			end
		end
	end

	table.sort(cells, function(a, b)
		if a.y ~= b.y then
			return a.y < b.y
		end
		local ax, az = a.x + 0.5 - target.x, a.z + 0.5 - target.z
		local bx, bz = b.x + 0.5 - target.x, b.z + 0.5 - target.z
		return ax * ax + az * az < bx * bx + bz * bz
	end)
	return cells
end

local function overlapsLocal(state, cell)
	local physics = Config.Physics
	local halfWidth = physics.width / 2
	local height = state.crouching and physics.sneakHeight or physics.height
	return cell.x + 1 > state.x - halfWidth
		and cell.x < state.x + halfWidth
		and cell.y + 1 > state.y
		and cell.y < state.y + height
		and cell.z + 1 > state.z - halfWidth
		and cell.z < state.z + halfWidth
end

local function overlapsEntity(cell, entityX, entityY, entityZ, halfWidth, height)
	return cell.x + 1 > entityX - halfWidth
		and cell.x < entityX + halfWidth
		and cell.y + 1 > entityY
		and cell.y < entityY + height
		and cell.z + 1 > entityZ - halfWidth
		and cell.z < entityZ + halfWidth
end

local function inWorld(cell)
	local world = Config.World
	return cell.y >= world.minY
		and cell.y <= world.maxY
		and math.abs(cell.x) <= world.maxXZ
		and math.abs(cell.z) <= world.maxXZ
end

local function bodyHas(cells, predicate)
	for _, cell in ipairs(cells) do
		if predicate(WorldClient.get(cell.x, cell.y, cell.z)) then
			return true
		end
	end
	return false
end

local function findItemSlot(itemId)
	for slot = 1, 9 do
		if Interaction.hotbar[slot] == itemId and (Interaction.counts[slot] or 0) > 0 then
			return slot
		end
	end
	return nil
end

local function findPlacementCell(state, cells)
	for _, cell in ipairs(cells) do
		if inWorld(cell) and not overlapsLocal(state, cell) and WorldClient.get(cell.x, cell.y, cell.z) == 0 then
			return cell
		end
	end
end

local function findIgniteCell(state, cells)
	for _, cell in ipairs(cells) do
		if inWorld(cell) and not overlapsLocal(state, cell) and WorldClient.get(cell.x, cell.y, cell.z) == 0 then
			local baseValue = WorldClient.get(cell.x, cell.y - 1, cell.z)
			if baseValue ~= 0 and Blocks.PASSABLE[baseValue] == nil and baseValue ~= FIRE then
				return cell
			end
		end
	end
end

local function findBombCell(state, target)
	local physics = Config.Physics
	local halfWidth = physics.width / 2
	local height = target.sneak and physics.sneakHeight or physics.height
	local centerX = math.floor(target.x)
	local centerZ = math.floor(target.z)
	local baseY = math.floor(target.y)
	local offsets = {
		{ 1, 0 },
		{ -1, 0 },
		{ 0, 1 },
		{ 0, -1 },
		{ 1, 1 },
		{ 1, -1 },
		{ -1, 1 },
		{ -1, -1 }
	}

	-- Bomber TNT is solid and the server rejects placements inside the target's
	-- own cell, so put it on the ground immediately beside them instead.
	for dy = 0, 1 do
		local cellY = baseY + dy
		for _, offset in ipairs(offsets) do
			local cell = { x = centerX + offset[1], y = cellY, z = centerZ + offset[2] }
			if
				inWorld(cell)
				and WorldClient.get(cell.x, cell.y, cell.z) == 0
				and not overlapsLocal(state, cell)
				and not overlapsEntity(cell, target.x, target.y, target.z, halfWidth, height)
			then
				local below = WorldClient.get(cell.x, cell.y - 1, cell.z)
				if below ~= 0 and Blocks.PASSABLE[below] == nil and not Blocks.FLUID[below] then
					return cell
				end
			end
		end
	end
end

local function waitForEating()
	local autoEat = vape.Modules.AutoEat
	return autoEat and autoEat.Enabled
		and (autoEat.Status == 'starting' or autoEat.Status == 'eating' or autoEat.Status == 'retrying')
end

local function performAction(kind, slot, cell, target)
	AutoTrap.Busy = true
	AutoTrap.Status = 'placing'

	if kind == 'firework' then
		local state = Movement.state
		local countBefore = Interaction.counts[slot] or 0
		local success, err = pcall(function()
			if not state then
				error('no movement state')
			end
			CombatRemote:FireServer('firework', target.uid, state.x, state.y, state.z)
			Interaction.doSwing()
		end)
		if success then
			task.wait(0.05)
			local deadline = os.clock() + 0.55
			local confirmed = false
			while os.clock() < deadline do
				if (Interaction.counts[slot] or 0) < countBefore then
					confirmed = true
					break
				end
				task.wait(0.025)
			end
			if confirmed then
				AutoTrap.Fireworks += 1
				AutoTrap.LastAction = 'firework'
				AutoTrap.LastTarget = target.uid
				AutoTrap.LastFireworkTarget = target.uid
				AutoTrap.LastFireworkAt = os.clock()
			else
				AutoTrap.Rejected += 1
				warn('[AutoTrap] firework was not confirmed by the server')
			end
			AutoTrap.Busy = false
			AutoTrap.Status = 'cooldown'
			return confirmed
		else
			warn('[AutoTrap] firework failed: ' .. tostring(err))
		end
		AutoTrap.Busy = false
		AutoTrap.Status = 'cooldown'
		return false
	end

	local previousSlot = Interaction.selected

	Interaction.select(slot)
	task.wait(0.06)
	if Interaction.selected ~= slot then
		AutoTrap.Busy = false
		AutoTrap.Status = 'cooldown'
		return false
	end

	local countBefore = Interaction.counts[slot] or 0
	local success, err = pcall(function()
		if kind == 'web' then
			placeBlockSafely(cell.x, cell.y, cell.z, WEB)
		elseif kind == 'lava' then
			placeBlockSafely(cell.x, cell.y, cell.z, LAVA)
		elseif kind == 'bomb' then
			placeBlockSafely(cell.x, cell.y, cell.z, TNT)
		elseif kind == 'fire' then
			CombatRemote:FireServer('ignite', cell.x, cell.y - 1, cell.z, 0, 1, 0)
		end
		Interaction.doSwing()
	end)

	task.wait(0.05)
	if Interaction.selected == slot then
		Interaction.select(previousSlot)
	end
	AutoTrap.Busy = false
	if not success then
		warn('[AutoTrap] action failed: ' .. tostring(err))
		AutoTrap.Status = 'cooldown'
		return false
	end

	-- WorldClient.placeBlock makes a local prediction first. Wait for the server
	-- to confirm it by consuming the item before treating the trap as placed.
	AutoTrap.Status = 'confirming'
	local expectedBlock = kind == 'web' and WEB or kind == 'lava' and LAVA or FIRE
	local deadline = os.clock() + 0.65
	local confirmed = false
	while os.clock() < deadline do
		task.wait(0.025)
		local blockNow = WorldClient.get(cell.x, cell.y, cell.z)
		if kind == 'fire' then
			if blockNow == FIRE then
				confirmed = true
				break
			end
		elseif
			(kind == 'bomb' or blockNow == expectedBlock)
			and (Interaction.counts[slot] or 0) < countBefore
		then
			confirmed = true
			break
		end
	end

	if confirmed then
		AutoTrap.Placed += 1
		AutoTrap.LastAction = kind
		AutoTrap.LastCell = cell
		AutoTrap.LastTarget = target.uid
	else
		AutoTrap.Rejected += 1
		warn(string.format('[AutoTrap] server did not confirm %s at %d,%d,%d', kind, cell.x, cell.y, cell.z))
	end
	AutoTrap.Status = 'cooldown'
	return confirmed
end

AutoTrap = vape.Categories.Blatant:CreateModule({
	Name = 'AutoTrap',
	Function = function(callback)
		runId += 1
		local currentRun = runId
		if not callback then
			AutoTrap.Busy = false
			AutoTrap.Status = 'disabled'
			return
		end

		AutoTrap.Placed = 0
		AutoTrap.LastAction = nil
		AutoTrap.LastCell = nil
		AutoTrap.LastTarget = nil
		AutoTrap.Fireworks = 0
		AutoTrap.Rejected = 0
		AutoTrap.LastFireworkTarget = nil
		AutoTrap.LastFireworkAt = 0
		table.clear(fireworkReadyAt)
		table.clear(bombReadyAt)
		AutoTrap.Busy = false
		AutoTrap.Status = 'waiting'
		print(string.format(
			'[AutoTrap] enabled — web=%s, fire=%s, lava=%s, bomb=%s, firework=%s, range=%.1f',
			tostring(AutoWeb.Enabled),
			tostring(AutoFire.Enabled),
			tostring(AutoLava.Enabled),
			tostring(AutoBomb.Enabled),
			tostring(AutoFirework.Enabled),
			Range.Value
		))

		task.spawn(function()
			local nextAction = 0
			local lastAnnounced

			while AutoTrap.Enabled and runId == currentRun do
				local now = os.clock()
				local autoShoot = vape.Modules.AutoShoot
				local shooting = autoShoot and autoShoot.Enabled and autoShoot.Busy
				local autoGrapple = vape.Modules.AutoGrapple
				local grappling = autoGrapple and autoGrapple.Enabled and autoGrapple.Busy
				local autoEat = vape.Modules.AutoEat
				local health = tonumber(LocalPlayer:GetAttribute('Health')) or 0
				local needsToEat = autoEat and autoEat.Enabled
					and health > 0
					and health <= autoEat.Options['Health threshold'].Value
				if
					now >= nextAction
					and not AutoTrap.Busy
					and not shooting
					and not grappling
					and not needsToEat
					and not (DuelRounds.held and DuelRounds.held())
					and not Interaction.isEating()
					and not waitForEating()
				then
					local state = Movement.state
					if state and not Movement.dead and not inSafeZone(Config.SafeZone, state.x, state.y, state.z) then
						local target = findTarget(state)
						if target then
							local cells = bodyCells(target)
							local action

							if AutoWeb.Enabled and not bodyHas(cells, function(value)
								return value == WEB
							end) then
								local slot = findItemSlot(WEB)
								local cell = slot and findPlacementCell(state, cells)
								if cell then
									action = { kind = 'web', slot = slot, cell = cell }
								end
							end

							if not action and AutoFire.Enabled and not bodyHas(cells, function(value)
								return value == FIRE
							end) then
								local slot = findItemSlot(FLINT)
								local cell = slot and findIgniteCell(state, cells)
								if cell then
									action = { kind = 'fire', slot = slot, cell = cell }
								end
							end

							if not action and AutoLava.Enabled and not bodyHas(cells, function(value)
								return Blocks.FLUID[value] == 'lava'
							end) then
								local slot = findItemSlot(LAVA_BUCKET)
								local cell = slot and findPlacementCell(state, cells)
								if cell then
									action = { kind = 'lava', slot = slot, cell = cell }
								end
							end

							if
								not action
								and AutoBomb.Enabled
								and now >= (bombReadyAt[target.uid] or 0)
							then
								local slot = findItemSlot(TNT)
								local cell = slot and findBombCell(state, target)
								if cell then
									action = { kind = 'bomb', slot = slot, cell = cell }
								end
							end

							if not action and AutoFirework.Enabled and now >= (fireworkReadyAt[target.uid] or 0) then
								local slot = findItemSlot(FIREWORK)
								local reach = math.min(Range.Value, currentUseReach() + 0.05)
								if slot and targetDistance(state, target) <= reach then
									action = { kind = 'firework', slot = slot, target = target }
								end
							end

							if action then
								local applied = performAction(action.kind, action.slot, action.cell, target)
								if action.kind == 'firework' then
									fireworkReadyAt[target.uid] = os.clock() + Firework.SAME_TARGET
								end
								if action.kind == 'bomb' then
									bombReadyAt[target.uid] = os.clock() + BOMB_COOLDOWN
								end
								if applied then
									nextAction = os.clock() + ActionDelay.Value
									if lastAnnounced ~= action.kind then
										lastAnnounced = action.kind
										if action.kind == 'firework' then
											print('[AutoTrap] fired firework at ' .. tostring(target.uid))
										else
											print(string.format('[AutoTrap] placed %s at %d,%d,%d', action.kind, action.cell.x, action.cell.y, action.cell.z))
										end
									end
								else
									nextAction = os.clock() + math.max(ActionDelay.Value, 0.45)
									if action.kind == 'firework' then
										print('[AutoTrap] firework attempt failed at ' .. tostring(target.uid))
									else
										print(string.format('[AutoTrap] %s placement was not confirmed', action.kind))
									end
								end
							end
						end
					end
				end

				task.wait(0.08)
			end

			AutoTrap.Busy = false
			AutoTrap.Status = 'disabled'
		end)
	end,
	Tooltip = 'Automatically uses cobwebs, flint and steel, a lava bucket, Firework Rockets, or Bomber TNT on nearby targets.'
})

AutoWeb = AutoTrap:CreateToggle({
	Name = 'AutoWeb',
	Default = true,
	Tooltip = 'Places cobwebs inside the target when you have Cobweb in your hotbar.'
})

AutoFire = AutoTrap:CreateToggle({
	Name = 'AutoFire',
	Default = true,
	Tooltip = 'Uses Flint and Steel to ignite the block beneath the target.'
})

AutoLava = AutoTrap:CreateToggle({
	Name = 'AutoLava',
	Default = true,
	Tooltip = 'Places a Lava Bucket inside the target when available.'
})

AutoBomb = AutoTrap:CreateToggle({
	Name = 'AutoBomb',
	Default = true,
	Tooltip = 'Places Bomber-kit TNT inside the target when available.'
})

AutoFirework = AutoTrap:CreateToggle({
	Name = 'AutoFirework',
	Default = true,
	Tooltip = 'Fires a Firework Rocket from your inventory at a target inside Firework reach, without switching slots.'
})

Range = AutoTrap:CreateSlider({
	Name = 'Range',
	Min = 1,
	Max = 6,
	Default = 4.5,
	Decimal = 10,
	Suffix = 'studs',
	Tooltip = 'Maximum trap placement range.'
})

ActionDelay = AutoTrap:CreateSlider({
	Name = 'Action delay',
	Min = 0.1,
	Max = 1,
	Default = 0.25,
	Decimal = 100,
	Suffix = 's',
	Tooltip = 'Delay between trap placements.'
})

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

local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local LocalPlayer = Players.LocalPlayer
local vape = shared.vape

local sharedFolder = ReplicatedStorage:WaitForChild('Shared')
local Items = require(sharedFolder:WaitForChild('Items'))

local clientFolder = LocalPlayer.PlayerScripts:WaitForChild('Client')
local Interaction = require(clientFolder.Combat:WaitForChild('Interaction'))

local BOW_FULL_TICKS = 20
local RunService = game:GetService('RunService')

local FastDraw
local FastBow
local FastCrossbow
local heartbeatConnection

local function currentDrawState()
	-- Interaction.drawTicks closes over the current draw table. Its value is
	-- the second upvalue; fall back to scanning if the module layout shifts.
	local ok, value = pcall(debug.getupvalue, Interaction.drawTicks, 2)
	if ok and type(value) == 'table' and type(value.ticks) == 'number' and value.id ~= nil then
		return value
	end
	for index = 1, 12 do
		local found, candidate = pcall(debug.getupvalue, Interaction.drawTicks, index)
		if found and type(candidate) == 'table' and type(candidate.ticks) == 'number' and candidate.id ~= nil then
			return candidate
		end
	end
end

local function onHeartbeat()
	if not FastDraw.Enabled then
		return
	end

	local drawId = Interaction.charging()
	if not drawId then
		return
	end
	if drawId == Items.CROSSBOW and FastCrossbow.Enabled then
		local draw = currentDrawState()
		if draw and draw.ticks < Items.CROSSBOW_LOAD then
			draw.ticks = Items.CROSSBOW_LOAD
			FastDraw.BoostedCrossbow += 1
		end
	elseif Items.isBow(drawId) and FastBow.Enabled then
		local draw = currentDrawState()
		if draw and draw.ticks < BOW_FULL_TICKS then
			draw.ticks = BOW_FULL_TICKS
			FastDraw.BoostedBow += 1
		end
	end
end

FastDraw = vape.Categories.Combat:CreateModule({
	Name = 'FastDraw',
	Function = function(callback)
		if callback then
			FastDraw.BoostedBow = 0
			FastDraw.BoostedCrossbow = 0
			if not heartbeatConnection then
				heartbeatConnection = RunService.Heartbeat:Connect(onHeartbeat)
			end
			print('[FastDraw] enabled — fast bow and crossbow charging active')
		else
			if heartbeatConnection then
				heartbeatConnection:Disconnect()
				heartbeatConnection = nil
			end
			print('[FastDraw] disabled')
		end
	end,
	Tooltip = 'Removes most local bow charge and crossbow loading time. The crossbow reload after loading is still server-controlled.'
})

FastBow = FastDraw:CreateToggle({
	Name = 'Fast bow',
	Default = true,
	Tooltip = 'Advances a drawn bow to full power after its first charging frame.'
})

FastCrossbow = FastDraw:CreateToggle({
	Name = 'Fast crossbow',
	Default = true,
	Tooltip = 'Advances the local crossbow load to completion immediately after starting to hold it.'
})

local ReplicatedStorage = game:GetService('ReplicatedStorage')
local vape = shared.vape

local sharedFolder = ReplicatedStorage:WaitForChild('Shared')
local Physics = require(sharedFolder:WaitForChild('Physics'))

local NoWeb
local originalInWeb = Physics.inWeb

local function isNoWebActive()
	return Physics.inWeb ~= originalInWeb
end

local function ignoreWeb()
	return false
end

NoWeb = vape.Categories.World:CreateModule({
	Name = 'NoWeb',
	Function = function(callback)
		if callback then
			if not isNoWebActive() then
				originalInWeb = Physics.inWeb
			end

			Physics.inWeb = ignoreWeb
			print('[NoWeb] active — cobweb slowdown bypassed')
		else
			if isNoWebActive() then
				Physics.inWeb = originalInWeb
			end

			print('[NoWeb] disabled — cobweb slowdown restored')
		end
	end,
	Tooltip = 'Prevents cobwebs from trapping and slowing you.'
})

NoWeb.IsActive = isNoWebActive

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