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
