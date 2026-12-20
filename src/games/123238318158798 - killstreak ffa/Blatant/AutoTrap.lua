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
