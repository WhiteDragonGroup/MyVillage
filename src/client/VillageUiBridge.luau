-- 팀이 전달한 새 UI(ReplicatedStorage.UI.VillageUI_V1, StarterGui.VillageUI/VillageFX)를 게임에 연결한다.
-- 새 UI 코드는 고치지 않는다. 가짜 동작(api.actions)을 서버 호출로 바꾸고, 서버 스냅샷을 api.state에 넣는다.
-- 연결 방법은 ServerStorage.VillageUI_Handoff.README와 VillageUI_V1 머리말을 따른다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Buildings = require(Shared:WaitForChild("Buildings"))
local Net = require(Shared:WaitForChild("Net"))
local State = require(script.Parent.State)
local BuildMode = require(script.Parent.BuildMode)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local sellEvent = Net.event("Sell")
local travelEvent = Net.event("Travel")
local buyEvent = Net.event("Buy")
local buyRobuxEvent = Net.event("BuyRobux")
local craftEvent = Net.event("Craft")
local storeEvent = Net.event("Store")
local upgradeEvent = Net.event("Upgrade")

local WORKBENCH_NPC = "PetDealer" -- 서버 Village.luau와 같은 임시 작업대 위치
local OLD_GUIS = { "Normal", "Features", "BuildMode", "EggShopRestock" } -- 새 UI로 대체된 예전 화면
local TRAVEL_DESTINATION = { Village = "Home", Shop = "Shop", Workbench = "Workbench" } -- UI 이름 → 서버 이동 이름
local NOT_AVAILABLE = "Not available for Robux yet" -- 서버의 Robux 미등록 안내와 같은 문구
local CLICK_DISTANCE = 600
local TRAVEL_TIMEOUT = 5 -- 처음 가는 곳은 스트리밍 때문에 도착이 늦을 수 있다
local TRAVEL_MIN_TURN = 0.05
local CAMERA_BACK = 12
local CAMERA_UP = 5

local VillageUiBridge = {}

local api, Data, original
local sentPlacement -- 서버에 보낸 배치·이동 { id, move }. 결과 안내에 쓴다.
local lastTutorial = false -- 서버에서 마지막으로 받은 튜토리얼 단계(false = 아직 받지 않음)
local lastCoins
local myFolder: Instance? = nil
local boards = {} -- [모델] = 새 UI 상태판 정보

----------------------------------------------------------------
-- 내 마을
----------------------------------------------------------------
local function findMyFolder(): Instance?
	for _, plot in workspace:WaitForChild("Plots"):GetChildren() do
		if plot:GetAttribute("OwnerId") == player.UserId then
			return plot:FindFirstChild("Village")
		end
	end
	return nil
end

local function myClockTower(): Model?
	if myFolder then
		for _, model in myFolder:GetChildren() do
			if model:GetAttribute("BuildingId") == "ClockTower" then
				return model
			end
		end
	end
	return nil
end

----------------------------------------------------------------
-- 서버 스냅샷 → 새 UI 상태
----------------------------------------------------------------
local function applySnapshot()
	local data = State.data
	local state = api.state

	state.tower = data.clockTower or 1

	local bagBuildings = {}
	for _, group in data.stored or {} do
		bagBuildings[group.key] = group.count -- 서버 묶음 키("Farm:2")가 새 UI 가방 키와 같다
	end
	state.bag.buildings = bagBuildings

	local resources = {}
	for itemId, amount in data.resources or {} do
		if amount > 0 then
			resources[itemId] = amount
		end
	end
	state.bag.resources = resources
	for itemId in state.selected do
		if not resources[itemId] then
			state.selected[itemId] = nil
		end
	end

	table.clear(state.stock)
	local shop = data.shop
	if shop then
		for _, entry in shop.entries do
			state.stock[entry.id] = entry.left
		end
		state.restockAt = os.clock() + (shop.endsAt - workspace:GetServerTimeNow())
	end

	-- 들고 있던 건물이 가방에서 빠지면(다른 경로로 배치·판매 등) 배치를 끝낸다
	local build = state.build
	if build and not build.move and not bagBuildings[build.key] then
		api.exitBuild()
	end

	if data.coins ~= lastCoins then
		lastCoins = data.coins
		api.setCoins(data.coins) -- 다른 화면도 함께 새로 그린다
	else
		api.refresh()
	end

	-- 튜토리얼은 서버가 정한다. 새 UI가 먼저 넘긴 단계(주민 관찰 4초 등)는 되돌리지 않는다.
	local step = data.tutorial
	if step ~= lastTutorial then
		local before = lastTutorial
		lastTutorial = step
		if api.tutorial.step ~= step then
			api.tutorial.set(step)
		end
		if before == 6 and step == 7 then
			api.close() -- 첫 벌목장을 샀다
		end
	end
end

----------------------------------------------------------------
-- 마을 건물 상태판 (새 UI World)
----------------------------------------------------------------
local function storageOf(model: Model, def)
	local storage, nextIn = {}, {}
	for _, itemId in def.outputs do
		storage[itemId] = model:GetAttribute("Store_" .. itemId) or 0
		local seconds = model:GetAttribute("Next_" .. itemId)
		nextIn[itemId] = if seconds and seconds >= 0 then seconds else nil
	end
	return storage, nextIn
end

local function jobsOf(model: Model)
	local ok, list = pcall(function()
		return game:GetService("HttpService"):JSONDecode(model:GetAttribute("Jobs") or "[]")
	end)
	local jobs, resting = {}, 0
	for index, uid in if ok then list else {} do
		local workplace = uid and myFolder and myFolder:FindFirstChild(uid)
		jobs[index] = if workplace then workplace:GetAttribute("BuildingId") else false
		if not uid then
			resting += 1
		end
	end
	return jobs, resting
end

local function fillInfo(info, model: Model, def)
	info.id = def.id
	info.level = model:GetAttribute("Level") or 1
	if def.kind == "Work" then
		info.kind = "work"
		info.workers = model:GetAttribute("Workers") or 0
		info.storage, info.next = storageOf(model, def)
	else
		info.kind = "house"
		info.jobs, info.resting = jobsOf(model)
	end
end

local function trackBuilding(model: Model)
	local id = model:GetAttribute("BuildingId")
	if not id then
		model:GetAttributeChangedSignal("BuildingId"):Wait()
		id = model:GetAttribute("BuildingId")
	end
	local def = Buildings.ById[id]
	if not def or def.kind == "Landmark" or not Data.BuildingById[id] then
		return
	end
	-- 상태판은 모델의 기준 파츠에 붙는다
	if not model.PrimaryPart then
		model:WaitForChild("Root", 10)
	end
	if not model.Parent then
		return
	end

	local info = {}
	fillInfo(info, model, def)
	local entry = api.world.status(model, info)
	if not entry then
		return
	end
	boards[model] = entry
	if def.id == "Farm" then
		table.insert(api.farms, model) -- 튜토리얼 4단계 농장 안내 대상
	end

	model.AttributeChanged:Connect(function()
		fillInfo(info, model, def)
		api.world.update(model)
		if api.state.building == info and api.panels.current == "Building" then
			api.refresh()
		end
	end)
	model.Destroying:Connect(function()
		boards[model] = nil
		entry.gui:Destroy()
		local index = table.find(api.farms, model)
		if index then
			table.remove(api.farms, index)
		end
	end)

	-- 강화·이동하면 서버가 모델을 새로 만든다. 열려 있던 정보 창은 새 모델로 이어 준다.
	local current = api.state.building
	if current and current.model and current.model ~= model and current.model.Name == model.Name and api.panels.current == "Building" then
		api.world.select(model)
		api.openBuilding(info)
	end
end

local function watchMyVillage()
	task.spawn(function()
		local folder = findMyFolder()
		while not folder do
			task.wait(0.5)
			folder = findMyFolder()
		end
		myFolder = folder
		folder.ChildAdded:Connect(function(model)
			task.spawn(trackBuilding, model)
		end)
		for _, model in folder:GetChildren() do
			task.spawn(trackBuilding, model)
		end
	end)
end

----------------------------------------------------------------
-- 이동
----------------------------------------------------------------
-- 서버가 캐릭터를 작업대 쪽으로 돌려 세운 뒤, 카메라를 캐릭터 뒤로 옮겨 작업대를 보게 한다
local function faceWorkbenchAfterTravel()
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if not root then
		return
	end
	local before = root.CFrame
	local started = os.clock()
	local arrived = false
	repeat
		task.wait()
		local moved = (root.Position - before.Position).Magnitude > 1
		local turned = 1 - root.CFrame.LookVector:Dot(before.LookVector) > TRAVEL_MIN_TURN
		arrived = moved or turned
	until arrived or os.clock() - started > TRAVEL_TIMEOUT
	if not arrived then
		return
	end
	local look = root.CFrame.LookVector
	workspace.CurrentCamera.CFrame = CFrame.lookAt(
		root.Position - look * CAMERA_BACK + Vector3.new(0, CAMERA_UP, 0),
		root.Position + look * CAMERA_BACK
	)
end

----------------------------------------------------------------
-- 배치 (3D 미리보기는 BuildMode가 맡는다)
----------------------------------------------------------------
local function startPlacing()
	local build = api.state.build
	if not build then
		return
	end
	local move = build.move
	local model = move and move.model
	if model then
		BuildMode.begin({
			uid = model.Name,
			id = build.id,
			level = model:GetAttribute("Level"),
			rot = model:GetAttribute("Rot"),
			x = model:GetAttribute("X"),
			z = model:GetAttribute("Z"),
		})
	else
		BuildMode.begin({ id = build.id, level = build.level, rot = 0 })
	end
end

-- 새 UI의 배치 진입(튜토리얼·방문 중 확인 포함)을 거친 뒤 3D 미리보기를 연다
local function enterBuild(key: string, slot: number?, move: any?)
	api.enterBuild(key, slot, move)
	startPlacing()
end

----------------------------------------------------------------
-- 동작 연결 (가짜 동작 → 서버 호출)
----------------------------------------------------------------
local function connectActions()
	local actions = api.actions
	local state = api.state
	original = table.clone(actions)

	function actions.travel(where: string)
		if state.build then
			api.exitBuild()
		end
		api.close()
		travelEvent:FireServer(TRAVEL_DESTINATION[where] or "Home")
		state.location = where
		if where == "Workbench" then
			task.spawn(faceWorkbenchAfterTravel)
		end
		-- 튜토리얼 상점 단계는 도착한 뒤 땅 위 안내가 상점을 가리킨다
		if api.tutorial.step == 6 then
			api.tutorial.set(6)
		end
	end

	function actions.buyCoins(id: string, button: GuiObject)
		local def = Data.BuildingById[id]
		local step = api.tutorial.step
		local blocked = step ~= nil and not (step == 6 and id == "Lumberyard")
		if def.unlock > state.tower or (state.stock[id] or 0) <= 0 or blocked or state.coins < def.coins then
			-- 새 UI 원래 동작은 이 경우 흔들림·안내만 하고 상태를 바꾸기 전에 끝난다
			original.buyCoins(id, button)
			return
		end
		buyEvent:FireServer(id, State.data.shop and State.data.shop.cycle)
	end

	function actions.buyRobux(id: string)
		if api.tutorial.step then
			api.toast("Follow the guide first", "bad")
			return
		end
		buyRobuxEvent:FireServer(id, State.data.shop and State.data.shop.cycle)
	end

	function actions.craft(id: string, button: GuiObject)
		local def = Data.BuildingById[id]
		for _, need in def.recipe do
			if (state.bag.resources[need[1]] or 0) < need[2] then
				original.craft(id, button) -- 모자란 재료 안내
				return
			end
		end
		if def.unlock <= state.tower then
			craftEvent:FireServer(id)
		end
	end

	function actions.sellConfirm()
		api.close()
		local request
		if state.sellMode == "selected" then
			request = {}
			for itemId in state.selected do
				request[itemId] = state.bag.resources[itemId]
			end
		else
			request = "all"
		end
		table.clear(state.selected)
		sellEvent:FireServer(request)
	end

	function actions.upgradeTower()
		local tower = myClockTower()
		if tower then
			upgradeEvent:FireServer(tower.Name)
		end
	end

	function actions.upgradeBuilding(button: GuiObject)
		local info = state.building
		local def = info and Data.BuildingById[info.id]
		if not info or not info.model or not def or def.kind ~= "work" then
			return
		end
		if info.level >= Data.MaxLevel then
			return
		end
		if info.level >= state.tower or state.coins < def.upgrades[info.level] then
			original.upgradeBuilding(button) -- 시계탑·코인 부족 안내만 하고 끝난다
			return
		end
		upgradeEvent:FireServer(info.model.Name)
	end

	function actions.storeBuilding()
		local info = state.building
		if info and info.model then
			api.close()
			storeEvent:FireServer(info.model.Name)
		end
	end

	function actions.moveBuilding()
		local info = state.building
		if info and info.model then
			enterBuild(Data.key(info.id, info.level), nil, info)
		end
	end

	function actions.placeStored()
		local info = state.building
		if info and info.kind == "stored" and info.key then
			enterBuild(info.key)
		end
	end

	function actions.place(key: string)
		enterBuild(key)
	end

	function actions.hotbar(index: number)
		local items = Data.stacks(state.bag.buildings)
		local item = items[index]
		if not item then
			return
		end
		if state.build and state.selectedSlot == index then
			api.exitBuild()
		else
			enterBuild(item.key, index)
		end
	end

	function actions.buildRotate()
		original.buildRotate() -- 회전 아이콘 연출
		BuildMode.rotate()
	end

	function actions.buildPlace()
		if not state.build then
			return
		end
		if not state.build.ok then
			original.buildPlace() -- 놓을 수 없으면 흔들림 연출만 한다
			return
		end
		sentPlacement = { id = state.build.id, move = state.build.move ~= nil }
		BuildMode.confirm()
	end

	function actions.buildCancel()
		api.exitBuild()
	end

	-- 상품 ID가 정해지기 전이라 구매를 열지 않는다(새 UI 미리보기는 가짜로 지급한다)
	for _, name in { "buyPackage", "buyCoinPack", "buyPass" } do
		actions[name] = function()
			api.toast(NOT_AVAILABLE, "bad")
		end
	end
end

----------------------------------------------------------------
-- 서버 알림
----------------------------------------------------------------
local function connectServer()
	State.Changed:Connect(applySnapshot)

	Net.event("BuyResult").OnClientEvent:Connect(function(ok, text)
		if text then
			api.toast(text, if ok then "good" else "bad")
		end
	end)

	Net.event("Harvested").OnClientEvent:Connect(function(gained)
		local list = {}
		for itemId, amount in gained do
			table.insert(list, { itemId, amount })
		end
		table.sort(list, function(a, b)
			return Data.ResourceById[a[1]].order < Data.ResourceById[b[1]].order
		end)
		api.feed(list)
	end)

	-- 서버는 새 상태(가방)를 먼저 보내고 결과를 보낸다. 마지막 한 개를 놓으면 배치가 먼저 끝나 있을 수 있다.
	Net.event("PlaceResult").OnClientEvent:Connect(function(ok, reason)
		local sent = sentPlacement
		sentPlacement = nil
		if not ok then
			if reason then
				api.toast(reason, "bad")
			end
			return
		end
		if sent then
			local name = Data.BuildingById[sent.id].name
			api.toast(name .. (if sent.move then " moved!" else " placed!"), "good")
		end
		if api.state.build then
			api.exitBuild()
		end
	end)
end

----------------------------------------------------------------
-- 시계탑: 새 UI에 시계탑 창 버튼이 없어 시계탑 건물을 누르면 연다
----------------------------------------------------------------
local function connectClockTower()
	UserInputService.InputBegan:Connect(function(input, processed)
		local kind = input.UserInputType
		if processed or (kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch) then
			return
		end
		if api.state.build or api.panels.current ~= nil then
			return
		end
		local tower = myClockTower()
		if not tower then
			return
		end
		local camera = workspace.CurrentCamera
		local ray = if kind == Enum.UserInputType.Touch
			then camera:ScreenPointToRay(input.Position.X, input.Position.Y)
			else camera:ViewportPointToRay(UserInputService:GetMouseLocation().X, UserInputService:GetMouseLocation().Y)
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = if player.Character then { player.Character } else {}
		local hit = workspace:Raycast(ray.Origin, ray.Direction * CLICK_DISTANCE, params)
		if hit and hit.Instance:IsDescendantOf(tower) then
			api.open("Tower")
		end
	end)
end

----------------------------------------------------------------
-- 시작
----------------------------------------------------------------
local function hideOldUi()
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false) -- 툴바는 새 UI가 그린다
	end)
	local function hide(gui: Instance)
		if table.find(OLD_GUIS, gui.Name) and (gui:IsA("ScreenGui") or gui:IsA("BillboardGui")) then
			gui.Enabled = false
		end
	end
	playerGui.ChildAdded:Connect(hide)
	for _, gui in playerGui:GetChildren() do
		hide(gui)
	end
end

function VillageUiBridge.start()
	hideOldUi()

	local UI = ReplicatedStorage:WaitForChild("UI")
	local UIKit = require(UI:WaitForChild("UIKit"))
	local VillageUI = require(UI:WaitForChild("VillageUI_V1"))
	Data = VillageUI.Data

	-- README 2: 미리보기(가짜 상태·개발 패널·월드 미리보기)를 끈다. 상단 이동 대상은 이 게임의 NPC다.
	local config = VillageUI.Config
	config.Preview = false
	config.WorldPreview = false
	config.Travel = {
		Shop = { "NPC", "BuildingDealer" },
		Workbench = { "NPC", WORKBENCH_NPC },
		Village = {},
	}

	local hud = playerGui:WaitForChild("VillageUI", 10)
	local fx = playerGui:WaitForChild("VillageFX", 10)
	if hud and fx then
		UIKit.adopt({ hud, fx })
	else
		warn("[VillageUiBridge] StarterGui.VillageUI / VillageFX 없음: 실행 중에 새로 만든다")
		for _, gui in { hud, fx } do
			if gui then
				gui:Destroy()
			end
		end
		local function screen(name: string, order: number): ScreenGui
			local gui = Instance.new("ScreenGui")
			gui.Name = name
			gui.ResetOnSpawn = false
			gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
			gui.DisplayOrder = order
			gui.IgnoreGuiInset = false
			gui.Parent = playerGui
			return gui
		end
		hud, fx = screen("VillageUI", 5), screen("VillageFX", 30)
	end

	api = VillageUI.mount(hud, fx)
	table.clear(api.farms)

	BuildMode.onStatus(function(ok, reason)
		api.setPlacement(ok, reason)
	end)
	BuildMode.whileActive(function()
		return api.state.build ~= nil -- 새 UI가 배치를 끝내면(취소·이동 버튼 등) 미리보기도 닫는다
	end)

	connectActions()
	BuildMode.onClick(function()
		api.actions.buildPlace()
	end)
	connectServer()
	connectClockTower()
	watchMyVillage()
	applySnapshot()
end

function VillageUiBridge.toast(text: string, kind: string?)
	if api then
		api.toast(text, kind)
	end
end

return VillageUiBridge
