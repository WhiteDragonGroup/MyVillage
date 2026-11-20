-- 튜토리얼이 끝난 뒤의 안내: 우측 현재 목표 한 줄, 기능이 필요해지는 순간의 한 번짜리 안내.
-- 튜토리얼 문구·화살표·농장 안내는 새 UI(VillageUiBridge)가 맡는다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Buildings = require(Shared:WaitForChild("Buildings"))
local Net = require(Shared:WaitForChild("Net"))
local Production = require(Shared:WaitForChild("Production"))
local Ui = require(script.Parent.Ui)
local State = require(script.Parent.State)
local VillageUiBridge = require(script.Parent.VillageUiBridge)

local player = Players.LocalPlayer

local HINT_CHECK_SECONDS = 2

local HINTS = {
	edit = "Use the hammer to move, store or upgrade buildings",
	clock = "You can upgrade your Clock Tower with the hammer",
	full = "Touch a full workplace to harvest it",
}

local hintSeenEvent = Net.event("HintSeen")

local Guide = {}

local goal
local hintShown = {}

local function myVillage(): Instance?
	for _, plot in workspace:WaitForChild("Plots"):GetChildren() do
		if plot:GetAttribute("OwnerId") == player.UserId then
			return plot:FindFirstChild("Village")
		end
	end
	return nil
end

local function formatNumber(value: number): string
	local text = tostring(math.floor(value))
	local result = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (result:gsub("^,", ""))
end

local function showHint(id: string)
	if hintShown[id] or (State.data.hints and State.data.hints[id]) then
		return
	end
	hintShown[id] = true
	hintSeenEvent:FireServer(id)
	VillageUiBridge.toast(HINTS[id], "info")
end

local function anyWorkplaceFull(): boolean
	local folder = myVillage()
	if not folder then
		return false
	end

	for _, model in folder:GetChildren() do
		local def = Buildings.ById[model:GetAttribute("BuildingId")]
		if def and def.kind == "Work" then
			local level = model:GetAttribute("Level") or 1
			for _, itemId in def.outputs do
				if (model:GetAttribute("Store_" .. itemId) or 0) >= Production.capacityOf(itemId, level) then
					return true
				end
			end
		end
	end
	return false
end

-- 튜토리얼이 끝난 뒤, 기능이 필요해지는 순간에 한 번씩 알려 준다
local function checkHints()
	if State.data.tutorial then
		return
	end

	showHint("edit")

	local cost = Buildings.ClockTowerUpgrade[State.data.clockTower]
	if cost and State.data.coins >= cost then
		showHint("clock")
	end
	if anyWorkplaceFull() then
		showHint("full")
	end
end

local function refresh()
	if State.data.tutorial then
		-- 관리자 초기화로 튜토리얼이 다시 시작되면 힌트도 다시 보여 준다
		table.clear(hintShown)
		goal.Visible = false
		return
	end

	goal.Visible = true
	local cost = Buildings.ClockTowerUpgrade[State.data.clockTower]
	goal.Text = if cost
		then string.format("Next : Clock Tower Lv.%d · $%s", State.data.clockTower + 1, formatNumber(cost))
		else "Your Clock Tower is at max level"
end

function Guide.start()
	local gui = Ui.make("ScreenGui", {
		Name = "VillageGoal",
		ResetOnSpawn = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	goal = Ui.label({
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.2, 0),
		Size = UDim2.new(0.3, 0, 0, 30),
		TextColor3 = Ui.Colors.White,
		TextScaled = true,
		TextStrokeTransparency = 0.3,
		TextXAlignment = Enum.TextXAlignment.Right,
		Parent = gui,
	})

	State.Changed:Connect(refresh)
	refresh()

	task.spawn(function()
		while true do
			task.wait(HINT_CHECK_SECONDS)
			checkHints()
		end
	end)
end

return Guide
