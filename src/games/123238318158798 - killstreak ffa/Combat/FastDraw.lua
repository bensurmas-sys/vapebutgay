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
