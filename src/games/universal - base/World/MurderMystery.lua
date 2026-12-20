local MurderMystery
local murderers, sheriffs = {}, {}
local oldtargetable, oldgetcolor
local connections = {}

local function safeRemove(tab, obj)
	local index = table.find(tab, obj)
	if index then
		table.remove(tab, index)
	end
end

local function itemAdded(tool, plr)
	if tool:IsA('Tool') and not connections[tool] then
		local check = tool:FindFirstChild('IsGun') and 'sheriff' or tool:FindFirstChild('KnifeServer') and 'murderer' or nil
		check = check or tool.Name:lower():find('knife') and 'murderer' or tool.Name:lower():find('gun') and 'sheriff' or nil

		if check then
			if check == 'murderer' and not table.find(murderers, plr) then
				table.insert(murderers, plr)
				entitylib.refresh()
			elseif check == 'sheriff' and not table.find(sheriffs, plr) then
				table.insert(sheriffs, plr)
				entitylib.refresh()
			end

			connections[tool] = tool.AncestryChanged:Connect(function(_, parent)
				if parent == nil then
					safeRemove(murderers, plr)
					safeRemove(sheriffs, plr)

					entitylib.refresh()
					connections[tool] = nil
				end
			end)
		end
	end
end

local function playerAdded(plr)
	MurderMystery:Clean(plr.DescendantAdded:Connect(function(tool)
		itemAdded(tool, plr)
	end))

	local pack = plr:FindFirstChildWhichIsA('Backpack')
	if pack then
		for _, tool in pack:GetChildren() do
			itemAdded(tool, plr)
		end
	end

	if plr.Character then
		for _, tool in plr.Character:GetChildren() do
			itemAdded(tool, plr)
		end
	end
end

MurderMystery = vape.Categories.World:CreateModule({
	Name = 'MurderMystery',
	Function = function(callback)
		if callback then
			oldtargetable, oldgetcolor = entitylib.targetCheck, entitylib.getEntityColor

			entitylib.getEntityColor = function(entity)
				entity = entity.Player
				if not (entity and vape.Settings.Modules.Options['Use team color'].Enabled) then return end
				if isFriend(entity, true) then
					return Color3.fromHSV(vape.Categories.Friends.Options['Friends color'].Hue, vape.Categories.Friends.Options['Friends color'].Sat, vape.Categories.Friends.Options['Friends color'].Value)
				end

				return table.find(murderers, entity) and Color3.new(1, 0.3, 0.3) or table.find(sheriffs, entity) and Color3.new(0, 0.5, 1) or nil
			end

			entitylib.targetCheck = function(entity)
				if entity.Player and isFriend(entity.Player) then
					return false
				end

				if table.find(murderers, lplr) then
					return true
				end

				return table.find(murderers, entity.Player) or table.find(sheriffs, entity.Player)
			end

			for _, plr in playersService:GetPlayers() do
				playerAdded(plr)
			end

			MurderMystery:Clean(playersService.PlayerAdded:Connect(playerAdded))
			entitylib.refresh()
		else
			table.clear(murderers)
			table.clear(sheriffs)
			entitylib.getEntityColor = oldgetcolor
			entitylib.targetCheck = oldtargetable
			entitylib.refresh()

			for _, connection in connections do
				connection:Disconnect()
			end

			table.clear(connections)
		end
	end,
	Tooltip = 'Automatic murder mystery teaming based on equipped roblox tools.'
})