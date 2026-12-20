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
