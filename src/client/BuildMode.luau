-- 건물 배치·이동의 3D 미리보기: 격자 이동, 회전, 놓을 수 있는지 판정, 확정
-- 시작·회전·확정·취소 버튼과 안내 문구는 새 UI(VillageUiBridge)가 맡는다.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BuildingModels = require(Shared:WaitForChild("BuildingModels"))
local Net = require(Shared:WaitForChild("Net"))
local Placement = require(Shared:WaitForChild("Placement"))
local Ui = require(script.Parent.Ui)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local camera = workspace.CurrentCamera
local placeEvent = Net.event("Place")
local moveEvent = Net.event("Move")
local editingEvent = Net.event("SetEditing")

local RED = Color3.fromRGB(235, 70, 60)
local GREEN = Color3.fromRGB(80, 220, 110)
local VALID_FILL = 0.6
local INVALID_FILL = 0.05

local BuildMode = {}

local session -- { uid?, id, level, rot, x, z, ok, reason, ghost, highlight, zone, others, connections }
local pointer = Vector2.new()
local statusHandler, activeCheck, clickHandler

local function myPlot(): Model?
	for _, plot in workspace:WaitForChild("Plots"):GetChildren() do
		if plot:GetAttribute("OwnerId") == player.UserId then
			return plot
		end
	end
	return nil
end

local function collectOthers(plot: Model, exceptUid: string?)
	local others = {}
	local folder = plot:FindFirstChild("Village")
	if folder then
		for _, model in folder:GetChildren() do
			if model.Name ~= exceptUid then
				table.insert(others, {
					id = model:GetAttribute("BuildingId"),
					x = model:GetAttribute("X"),
					z = model:GetAttribute("Z"),
					rot = model:GetAttribute("Rot"),
				})
			end
		end
	end
	return others
end

-- 버튼 위에 마우스가 있으면 버튼을 누르러 가는 중이라 미리보기를 멈춘다
local function pointerOnButton(): boolean
	local position = pointer - GuiService:GetGuiInset() -- GUI 좌표는 상단 바 아래부터 센다
	for _, object in playerGui:GetGuiObjectsAtPosition(position.X, position.Y) do
		if object:IsA("GuiButton") and object.Visible then
			return true
		end
	end
	return false
end

-- 카메라 광선과 부지 바닥 평면의 교차점 (BuildZone 로컬 좌표)
local function pointerOnZone(zone: BasePart): Vector3?
	local ray = camera:ViewportPointToRay(pointer.X, pointer.Y)
	local groundY = zone.Position.Y + zone.Size.Y / 2
	if math.abs(ray.Direction.Y) < 1e-4 then
		return nil
	end
	local distance = (groundY - ray.Origin.Y) / ray.Direction.Y
	if distance < 0 then
		return nil
	end
	return zone.CFrame:PointToObjectSpace(ray.Origin + ray.Direction * distance)
end

local function rebuildGhost()
	if session.ghost then
		session.ghost:Destroy()
	end

	local ghost = BuildingModels.build(session.id, session.level, CFrame.new())
	ghost.Name = "BuildPreview"
	for _, part in ghost:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanCollide = false
			part.CanTouch = false
			part.CanQuery = false
			if part.Name ~= "Root" then
				part.Transparency = math.max(part.Transparency, 0.35)
			end
		end
	end
	ghost.Parent = workspace

	session.ghost = ghost
	session.highlight = Ui.make("Highlight", {
		FillTransparency = VALID_FILL,
		OutlineTransparency = 0.2,
		Parent = ghost,
	})
end

local function update()
	if not session then
		return
	end
	if activeCheck and not activeCheck() then
		BuildMode.stop()
		return
	end

	local position = if pointerOnButton() then nil else pointerOnZone(session.zone)
	if position then
		session.x, session.z = Placement.snap(session.id, position.X, position.Z, session.rot)
	end
	if not session.x then
		return
	end

	local size = session.zone.Size
	local ok, reason = Placement.check(session.id, session.x, session.z, session.rot, size.X, size.Z, session.others)

	session.ghost:PivotTo(Placement.toWorld(session.zone, session.x, session.z, session.rot))
	session.highlight.FillColor = if ok then GREEN else RED
	session.highlight.OutlineColor = session.highlight.FillColor
	-- 불가능한 곳에서는 건물 전체를 빨갛게 덮는다
	session.highlight.FillTransparency = if ok then VALID_FILL else INVALID_FILL

	if ok ~= session.ok or reason ~= session.reason then
		session.ok, session.reason = ok, reason
		if statusHandler then
			statusHandler(ok, reason)
		end
	end
end

function BuildMode.stop()
	if not session then
		return
	end
	for _, connection in session.connections do
		connection:Disconnect()
	end
	session.ghost:Destroy()
	session = nil
	editingEvent:FireServer(false)
end

-- spec: { uid?, id, level, rot, x?, z? }  uid가 있으면 배치된 건물 이동
function BuildMode.begin(spec)
	BuildMode.stop()

	local plot = myPlot()
	if not plot then
		return
	end

	session = spec
	session.zone = plot:WaitForChild("BuildZone")
	session.others = collectOthers(plot, spec.uid)
	session.connections = {}
	rebuildGhost()

	local folder = plot:FindFirstChild("Village")
	if folder then
		table.insert(session.connections, folder.ChildAdded:Connect(function()
			task.defer(function()
				if session then
					session.others = collectOthers(plot, session.uid)
				end
			end)
		end))
	end
	-- 마우스는 땅을 누르면 바로 놓는다. 터치는 누른 곳으로 옮기고 Place 버튼으로 놓는다.
	table.insert(session.connections, UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.UserInputType == Enum.UserInputType.MouseButton1 then
			if clickHandler then
				clickHandler()
			else
				BuildMode.confirm()
			end
		end
	end))
	table.insert(session.connections, RunService.RenderStepped:Connect(update))

	editingEvent:FireServer(true) -- 배치 중에는 지나가며 수확하지 않는다
	update()
end

function BuildMode.rotate()
	if session then
		session.rot = (session.rot + 1) % 4
	end
end

function BuildMode.confirm()
	if not session or not session.ok then
		return
	end
	if session.uid then
		moveEvent:FireServer(session.uid, session.x, session.z, session.rot)
	else
		placeEvent:FireServer(session.id, session.level, session.x, session.z, session.rot)
	end
end

function BuildMode.isActive(): boolean
	return session ~= nil
end

-- 놓을 수 있는지가 바뀔 때마다 (ok, 사유)를 알린다
function BuildMode.onStatus(handler)
	statusHandler = handler
end

-- 땅을 눌렀을 때 할 일(없으면 바로 confirm). Place 버튼과 같은 길을 타게 한다.
function BuildMode.onClick(handler)
	clickHandler = handler
end

-- 매 프레임 확인해서 false면 미리보기를 닫는다
function BuildMode.whileActive(check)
	activeCheck = check
end

function BuildMode.start()
	pointer = UserInputService:GetMouseLocation()
	UserInputService.InputChanged:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseMovement then
			pointer = UserInputService:GetMouseLocation()
		end
	end)
	UserInputService.InputBegan:Connect(function(input, processed)
		if input.UserInputType == Enum.UserInputType.Touch and not processed then
			pointer = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
end

return BuildMode
