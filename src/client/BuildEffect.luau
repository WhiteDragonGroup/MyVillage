-- 건물이 지어지는 연출. 장난감 블록처럼 파츠가 높은 곳에서 한꺼번에 쏟아져 내려
-- 왼쪽에서 오른쪽으로, 아래에서 위로 딸깍딸깍 맞물린다(참고: Lego Skyline 건설 연출).
-- 실제 건물은 제자리에 두고 이 클라이언트에서만 숨긴 뒤, 충돌 없는 복제본을 떨어뜨린다.
-- 복제본은 출발할 때 하나씩 만들어 첫 프레임 부하를 나눈다.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local BuildingModels = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("BuildingModels"))

local IS_MOBILE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local BUILD_SPREAD = 1.3 -- 첫 파츠부터 마지막 파츠가 출발할 때까지(초)
local PART_FLIGHT = 0.75 -- 파츠 하나가 내려와 자리 잡는 시간(초). 길수록 공중에 겹쳐 떠 있는 파츠가 많다
local RANDOM_DELAY = 0.1
local DROP_HEIGHT = Vector2.new(10, 18) -- 건물보다 높은 곳에서 출발한다
local SCATTER_RADIUS = 0.4 -- 거의 바로 위에서 수직으로 내려온다
local MAX_TILT = math.rad(6) -- 블록이 거의 수평을 유지한다
local LAND_AT = 0.85 -- 이 지점에 자리에 닿고, 남은 시간 동안 살짝 튀었다 앉는다
local HOP_HEIGHT = 0.12
local FADE_IN_END = 0.1
-- 쌓는 순서: 카메라 기준 왼쪽에서 오른쪽으로 훑으면서, 같은 자리에서는 아래에서 위로 쌓는다.
-- 비중이 클수록 왼쪽 구역이 지붕까지 먼저 완성된 뒤 오른쪽으로 넘어간다.
local SWEEP_WEIGHT = 0.65
local ORDER_JITTER = 0.06
local BASE_ZONE = 1.2 -- 가장 낮은 파츠에서 이 높이 안에 바닥이 있는 파츠만 바닥 후보로 본다(스터드). 지붕이 바닥으로 잡히지 않게 한다
local BASE_HEIGHT = 0.5 -- 바닥 후보 중 가장 넓은 파츠와 바닥 높이 차이가 이 안이면 바닥 파츠로 본다(스터드)
local BASE_FOOTPRINT = 0.3 -- 가장 넓은 파츠 대비 이 비율 이상 넓어야 바닥 파츠로 본다
local BASE_LEAD = 0.3 -- 바닥이 먼저 깔리는 게 보이도록 나머지 파츠를 이만큼 늦게 출발시킨다(초)
local RECENT_SECONDS = 2 -- 이보다 오래된 건물은 입장 시 복원으로 보고 재생하지 않는다
local ARRIVAL_TIMEOUT = 1 -- 파츠가 다 오지 않아도 이 시간이 지나면 시작한다

-- 모바일 값은 시작값이다. 실제 기기에서 측정해 조정한다.
local MAX_FLYING_PARTS = if IS_MOBILE then 100 else 250 -- 초과분은 떨어지지 않고 차례가 되면 나타난다
local UPDATE_INTERVAL = if IS_MOBILE then 1 / 30 else 0

-- 블록이 맞물리는 소리. 임시 효과음(Roblox 공식 플라스틱 버튼음)이며 팀 사운드가 오면 교체한다.
local CLICK_SOUND = "rbxassetid://16480556621"
local CLICK_VOLUME = 0.45
local CLICK_PITCH = Vector2.new(1.05, 1.45)
local CLICK_GAP = 0.04 -- 너무 촘촘하면 소리가 뭉개져 이 간격으로 솎는다
local CLICK_VOICES = 6
local FINAL_PITCH = 0.85 -- 마지막 파츠는 조금 낮고 크게 울려 완성을 알린다
local FINAL_VOLUME = 0.7
local SOUND_ROLLOFF = Vector2.new(10, 120)

local BuildEffect = {}

local effectFolder
local active = {} -- [Model] = true

local function randomBetween(low: number, high: number): number
	return low + math.random() * (high - low)
end

-- 파츠가 방향 axis로 차지하는 범위의 절반(회전을 반영한 경계 상자 기준)
local function halfExtent(cframe: CFrame, size: Vector3, axis: Vector3): number
	return (math.abs(cframe.RightVector:Dot(axis)) * size.X
		+ math.abs(cframe.UpVector:Dot(axis)) * size.Y
		+ math.abs(cframe.LookVector:Dot(axis)) * size.Z) / 2
end

-- 0~1로 맞춘 가로 위치와 높이(파츠 중심 기준)를 섞어 순서를 정한다. 같은 값끼리는 조금 섞는다.
-- 넓은 지붕판도 중심 기준이라 위층 순서를 지킨다. 맨 아래 넓은 바닥은 따로 골라 가장 먼저 깐다.
local function assignOrder(entries)
	local right = workspace.CurrentCamera.CFrame.RightVector
	right = Vector3.new(right.X, 0, right.Z)
	right = if right.Magnitude > 1e-3 then right.Unit else Vector3.xAxis

	local minSide, maxSide, minHeight, maxHeight = math.huge, -math.huge, math.huge, -math.huge
	for _, entry in entries do
		local cframe, size = entry.target, entry.part.Size
		entry.side = cframe.Position:Dot(right)
		entry.bottom = cframe.Position.Y - halfExtent(cframe, size, Vector3.yAxis)
		entry.footprint = halfExtent(cframe, size, Vector3.xAxis) * halfExtent(cframe, size, Vector3.zAxis)
		minSide, maxSide = math.min(minSide, entry.side), math.max(maxSide, entry.side)
		minHeight, maxHeight = math.min(minHeight, cframe.Position.Y), math.max(maxHeight, cframe.Position.Y)
	end

	-- 작물 밑동처럼 바닥 아래로 살짝 묻힌 파츠가 있어, 아래쪽 파츠 중 가장 넓은 파츠를 바닥으로 본다
	local lowest = math.huge
	for _, entry in entries do
		lowest = math.min(lowest, entry.bottom)
	end
	local widest, baseBottom = 0, lowest
	for _, entry in entries do
		if entry.bottom - lowest <= BASE_ZONE and entry.footprint > widest then
			widest, baseBottom = entry.footprint, entry.bottom
		end
	end

	local sideRange = math.max(maxSide - minSide, 1e-3)
	local heightRange = math.max(maxHeight - minHeight, 1e-3)
	for _, entry in entries do
		local side = (entry.side - minSide) / sideRange
		local height = (entry.target.Position.Y - minHeight) / heightRange
		local isBase = math.abs(entry.bottom - baseBottom) <= BASE_HEIGHT and entry.footprint >= widest * BASE_FOOTPRINT
		entry.sortKey = SWEEP_WEIGHT * side + (1 - SWEEP_WEIGHT) * height + math.random() * ORDER_JITTER
		entry.isBase = isBase
		if isBase then
			entry.sortKey -= 1 -- 맨 아래 넓은 바닥(밭, 기단 등)은 가장 먼저 깐다
		end
	end
end

local function collectParts(visual: Instance)
	local entries = {}

	for _, part in visual:GetDescendants() do
		if BuildingModels.isVisiblePart(part) then
			local angle = math.random() * math.pi * 2
			local radius = math.sqrt(math.random()) * SCATTER_RADIUS
			table.insert(entries, {
				part = part,
				target = part.CFrame,
				offset = Vector3.new(
					math.cos(angle) * radius,
					randomBetween(DROP_HEIGHT.X, DROP_HEIGHT.Y),
					math.sin(angle) * radius
				),
				tiltX = randomBetween(-MAX_TILT, MAX_TILT),
				tiltY = randomBetween(-MAX_TILT, MAX_TILT),
				tiltZ = randomBetween(-MAX_TILT, MAX_TILT),
			})
		end
	end

	assignOrder(entries)
	table.sort(entries, function(a, b)
		return a.sortKey < b.sortKey
	end)

	local count = #entries
	local flyingCount = math.min(count, MAX_FLYING_PARTS)

	for index, entry in entries do
		entry.delay = (index - 1) / math.max(count - 1, 1) * BUILD_SPREAD + math.random() * RANDOM_DELAY
		if not entry.isBase then
			entry.delay += BASE_LEAD
		end
		-- 떨어지는 파츠를 건물 전체에 고르게 나눈다
		entry.flies = math.floor(index * flyingCount / count) > math.floor((index - 1) * flyingCount / count)
	end

	table.sort(entries, function(a, b)
		return a.delay < b.delay
	end)

	return entries
end

-- 빠르게 내려오다 자리 근처에서 감속해 맞물리고, 닿은 뒤 살짝 튀었다 앉는다
local function flightCFrame(entry, t: number): CFrame
	local target = entry.target
	if t < LAND_AT then
		local u = t / LAND_AT
		local left = (1 - u) * (1 - u) * (1 - u)
		return CFrame.new(target.Position + entry.offset * left)
			* target.Rotation
			* CFrame.Angles(entry.tiltX * left, entry.tiltY * left, entry.tiltZ * left)
	end

	local u = (t - LAND_AT) / (1 - LAND_AT)
	return target + Vector3.new(0, math.sin(u * math.pi) * HOP_HEIGHT * (1 - u), 0)
end

-- 모양과 표면만 남긴 충돌 없는 복제본. 복제할 수 없는 파츠는 nil을 돌려 그대로 나타나게 한다.
local function launchClone(entry): BasePart?
	local part = entry.part
	if not part.Parent or not part.Archivable then
		return nil
	end

	local clone = part:Clone()
	for _, child in clone:GetChildren() do
		local keep = child:IsA("DataModelMesh")
			or child:IsA("FaceInstance")
			or child:IsA("SurfaceAppearance")
		if not keep then
			child:Destroy()
		end
	end

	entry.transparency = part.Transparency

	clone.Anchored = true
	clone.CanCollide = false
	clone.CanTouch = false
	clone.CanQuery = false
	clone.CastShadow = false
	clone.Transparency = 1
	clone.CFrame = flightCFrame(entry, 0)
	clone.Parent = effectFolder

	return clone
end

local function reveal(entry)
	entry.part.LocalTransparencyModifier = 0
	if entry.clone then
		entry.clone:Destroy()
		entry.clone = nil
	end
end

local function makeSpeaker(ground: CFrame)
	local anchor = Instance.new("Part")
	anchor.Name = "BuildSound"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanTouch = false
	anchor.CanQuery = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.1, 0.1, 0.1)
	anchor.CFrame = ground + Vector3.new(0, 2, 0)
	anchor.Parent = effectFolder

	local voices = {}
	for index = 1, CLICK_VOICES do
		local sound = Instance.new("Sound")
		sound.SoundId = CLICK_SOUND
		sound.RollOffMinDistance = SOUND_ROLLOFF.X
		sound.RollOffMaxDistance = SOUND_ROLLOFF.Y
		sound.Parent = anchor
		voices[index] = sound
	end

	local nextVoice = 1
	local lastClick = -math.huge

	local function click(final: boolean?)
		local now = os.clock()
		if not final and now - lastClick < CLICK_GAP then
			return
		end
		lastClick = now

		local sound = voices[nextVoice]
		nextVoice = nextVoice % CLICK_VOICES + 1
		sound.PlaybackSpeed = if final then FINAL_PITCH else randomBetween(CLICK_PITCH.X, CLICK_PITCH.Y)
		sound.Volume = if final then FINAL_VOLUME else CLICK_VOLUME
		sound.TimePosition = 0
		sound:Play()
	end

	return anchor, click
end

-- 큰 건물은 파츠가 여러 프레임에 나눠 도착한다. 먼저 온 파츠가 보이지 않게 숨기면서 기다린다.
local function hideUntilArrived(model: Model, visual: Instance)
	local expected = model:GetAttribute("PartCount") or 0
	local arrived = 0

	local function hide(instance: Instance)
		if BuildingModels.isVisiblePart(instance) then
			instance.LocalTransparencyModifier = 1
			arrived += 1
		end
	end

	local connection = visual.DescendantAdded:Connect(hide)
	for _, descendant in visual:GetDescendants() do
		hide(descendant)
	end

	local deadline = os.clock() + ARRIVAL_TIMEOUT
	while arrived < expected and os.clock() < deadline and model.Parent do
		task.wait()
	end
	connection:Disconnect()
end

-- builtAt: 서버가 건물을 만든 시각. 입장 시 복원되는 건물에는 없다.
function BuildEffect.shouldPlay(builtAt: number?): boolean
	return builtAt ~= nil and workspace:GetServerTimeNow() - builtAt < RECENT_SECONDS
end

function BuildEffect.play(model: Model)
	local visual = model:FindFirstChild("Visual")
	local root = model.PrimaryPart
	if active[model] or not visual or not root then
		return
	end

	active[model] = true
	hideUntilArrived(model, visual)

	local entries = collectParts(visual)
	if #entries == 0 or not model.Parent then
		active[model] = nil
		return
	end

	local speaker, click = makeSpeaker(root.CFrame)
	local flying = {}
	local nextIndex = 1
	local elapsed = 0
	local sinceUpdate = 0
	local connection

	local function finish(interrupted: boolean)
		connection:Disconnect()
		active[model] = nil

		for _, entry in entries do
			reveal(entry)
		end

		if interrupted then
			speaker:Destroy()
		else
			click(true)
			-- 마지막 소리가 끝날 때까지 둔다
			task.delay(1, function()
				speaker:Destroy()
			end)
		end
	end

	connection = RunService.Heartbeat:Connect(function(deltaTime)
		elapsed += deltaTime
		sinceUpdate += deltaTime

		if not model.Parent then
			finish(true)
			return
		end
		if sinceUpdate < UPDATE_INTERVAL then
			return
		end
		sinceUpdate = 0

		while nextIndex <= #entries and elapsed >= entries[nextIndex].delay do
			local entry = entries[nextIndex]
			nextIndex += 1

			entry.clone = if entry.flies then launchClone(entry) else nil
			if entry.clone then
				table.insert(flying, entry)
			else
				reveal(entry)
			end
		end

		local parts, cframes = {}, {}

		for index = #flying, 1, -1 do
			local entry = flying[index]
			local t = (elapsed - entry.delay) / PART_FLIGHT

			if not entry.landed and t >= LAND_AT then
				entry.landed = true
				click()
			end

			if t >= 1 then
				reveal(entry)
				flying[index] = flying[#flying]
				flying[#flying] = nil
			else
				local clone = entry.clone
				clone.Transparency = entry.transparency
					+ (1 - entry.transparency) * math.max(0, 1 - t / FADE_IN_END)
				table.insert(parts, clone)
				table.insert(cframes, flightCFrame(entry, t))
			end
		end

		if #parts > 0 then
			workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
		end

		if nextIndex > #entries and #flying == 0 then
			finish(false)
		end
	end)
end

function BuildEffect.start()
	effectFolder = Instance.new("Folder")
	effectFolder.Name = "ClientBuildEffects"
	effectFolder.Parent = workspace
end

return BuildEffect
