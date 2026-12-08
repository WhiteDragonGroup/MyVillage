-- 수확 연출(참고: Pet Simulator 99 코인 캐기).
-- 건물이 흰색으로 번쩍이며 흔들리고, 자원 아이콘(빌보드 GUI)이 주변으로 팡 터져 바닥에 떨어진 뒤
-- 플레이어가 어디에 있든 플레이어에게 빨려 들어온다.
-- 세기(번쩍임·흔들림·구슬 수·퍼지는 거리)는 수확 직전 저장량 / 저장 한도 비율을 따른다.
-- 자원 지급은 서버가 이미 끝낸 상태이며, 이 모듈은 이 클라이언트에서만 보이는 연출이다.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Items = require(Shared:WaitForChild("Items"))
local Net = require(Shared:WaitForChild("Net"))

local player = Players.LocalPlayer

-- 자원 아이콘은 팀 UI 데이터(ReplicatedStorage.UI.VillageUI_V1.Data)의 image를 쓴다. 읽기만 한다.
local function loadIcons(): { [string]: string }
	local icons = {}
	local ok, data = pcall(function()
		local ui = ReplicatedStorage:WaitForChild("UI", 10)
		local root = ui and ui:WaitForChild("VillageUI_V1", 10)
		local module = root and root:WaitForChild("Data", 10)
		return module and require(module)
	end)
	if ok and data and data.ResourceById then
		for itemId, resource in data.ResourceById do
			if type(resource.image) == "string" then
				icons[itemId] = resource.image
			end
		end
	else
		warn("HarvestEffect: 자원 아이콘을 찾지 못해 색 구슬로 표시함")
	end
	return icons
end

local icons: { [string]: string } = {}

local IS_MOBILE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- 세기 0~1. 조금만 쌓였어도 수확한 느낌이 나도록 최소 세기를 둔다.
local MIN_INTENSITY = 0.25

-- 번쩍임
local FLASH_TRANSPARENCY = Vector2.new(0.55, 0.1) -- 세기 최소·최대일 때 흰색 덮개 투명도(낮을수록 하얗다)
local FLASH_FADE = 0.35

-- 흔들림: 때리듯 떨리지 않고 말랑하게 부풀었다가 출렁이며 가라앉는다
local SHAKE_DURATION = 0.85 -- 초
local SHAKE_FREQUENCY = 2.6 -- 초당 출렁임 횟수
local SHAKE_DAMPING = 5 -- 클수록 빨리 잦아든다
local SHAKE_SCALE = Vector2.new(0.03, 0.08) -- 커지는 비율(세기 최소·최대)
local SHAKE_TILT = Vector2.new(math.rad(0.8), math.rad(2.5))
local SHAKE_SWAY = Vector2.new(0.03, 0.12) -- 좌우로 밀리는 거리(스터드)

-- 구슬
local ORB_COUNT = if IS_MOBILE then Vector2.new(3, 14) else Vector2.new(4, 24)
local ORB_SIZE = 0.9
local ICON_SIZE = 1.8 -- 빌보드 아이콘 크기(스터드)
local ICON_WOBBLE = 25 -- 터져 나올 때 아이콘이 기우는 최대 각도(도)
local ORB_SPREAD = Vector2.new(3, 8) -- 건물 가장자리에서 떨어지는 최대 거리(세기 최소·최대, 스터드)
local ORB_SPREAD_RANDOM = Vector2.new(0.2, 1.15) -- 최대 거리에 곱하는 구슬별 랜덤 배수
local ORB_LAUNCH_HEIGHT = Vector2.new(4, 9) -- 포물선 최고점 기준 높이(세기 최소·최대, 스터드)
local ORB_HEIGHT_RANDOM = Vector2.new(0.4, 1.4) -- 기준 높이에 곱하는 구슬별 랜덤 배수
local ORB_FLIGHT = 0.5 -- 기준 높이로 튀었을 때 바닥에 닿기까지(초). 높이 튄 구슬은 더 오래 난다
local ORB_BOUNCE = 0.18 -- 바닥에 닿은 뒤 통통 튀는 시간(초)
local ORB_BOUNCE_HEIGHT = Vector2.new(0.5, 1) -- 구슬별 랜덤
local ORB_REST = Vector2.new(0.15, 0.45) -- 바닥에 머무는 시간(초). 구슬마다 달라 하나씩 빨려 간다
local ORB_WINDUP_TIME = 0.2 -- 도움닫기: 플레이어 반대쪽으로 살짝 물러나는 시간(초)
local ORB_WINDUP_DISTANCE = 1.6 -- 물러나는 거리(스터드)
local ORB_WINDUP_LIFT = 0.8 -- 물러나며 떠오르는 높이(스터드)
local ORB_PULL_TIME = Vector2.new(0.35, 0.55) -- 정지 상태에서 가속해 플레이어에게 닿기까지(초). 거리와 상관없다
local ORB_PULL_TIMEOUT = 2 -- 플레이어가 순간이동하는 등으로 못 닿으면 이 시간 뒤 정리한다
local MAX_ACTIVE_ORBS = if IS_MOBILE then 40 else 90

-- 반짝이 입자
local SPARKLE_COUNT = Vector2.new(8, 30)
local SPARKLE_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"

-- 소리. 임시 효과음(BuildEffect와 같은 Roblox 공식 플라스틱 버튼음)이며 팀 사운드가 오면 교체한다.
local POP_SOUND = "rbxassetid://16480556621"
local POP_VOLUME = 0.6
local PICKUP_VOLUME = 0.35
local PICKUP_PITCH = Vector2.new(1.3, 1.9) -- 하나씩 먹을 때마다 조금씩 높아진다
local PICKUP_GAP = 0.035

local RARITY_COLOR = {
	Common = Color3.fromRGB(255, 214, 92),
	Uncommon = Color3.fromRGB(110, 230, 120),
	Rare = Color3.fromRGB(80, 170, 255),
	Epic = Color3.fromRGB(200, 110, 255),
	Legendary = Color3.fromRGB(255, 120, 70),
}

local HarvestEffect = {}

local effectFolder: Folder
local shaking = {} -- [Model] = 흔들기 전 원래 위치
local activeOrbs = 0
local lastPickupSound = 0
local pickupStreak = 0

local function lerp(range: Vector2, alpha: number): number
	return range.X + (range.Y - range.X) * alpha
end

local function randomBetween(range: Vector2): number
	return lerp(range, math.random())
end

local function findMyModel(uid: string): Model?
	for _, plot in workspace:WaitForChild("Plots"):GetChildren() do
		if plot:GetAttribute("OwnerId") == player.UserId then
			local folder = plot:FindFirstChild("Village")
			local model = folder and folder:FindFirstChild(uid)
			if model and model:IsA("Model") then
				return model
			end
		end
	end
	return nil
end

local function playSound(position: Vector3, volume: number, pitch: number)
	local holder = Instance.new("Attachment")
	holder.WorldPosition = position
	holder.Parent = workspace.Terrain

	local sound = Instance.new("Sound")
	sound.SoundId = POP_SOUND
	sound.Volume = volume
	sound.PlaybackSpeed = pitch
	sound.RollOffMinDistance = 10
	sound.RollOffMaxDistance = 150
	sound.Parent = holder
	sound:Play()
	task.delay(1.5, function()
		holder:Destroy()
	end)
end

----------------------------------------------------------------
-- 번쩍임
----------------------------------------------------------------
local function flash(model: Model, intensity: number)
	local highlight = Instance.new("Highlight")
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.FillColor = Color3.new(1, 1, 1)
	highlight.OutlineColor = Color3.new(1, 1, 1)
	highlight.FillTransparency = lerp(FLASH_TRANSPARENCY, intensity)
	highlight.OutlineTransparency = 0
	highlight.Adornee = model
	highlight.Parent = effectFolder

	local tween = TweenService:Create(
		highlight,
		TweenInfo.new(FLASH_FADE + 0.15 * intensity, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ FillTransparency = 1, OutlineTransparency = 1 }
	)
	tween.Completed:Connect(function()
		highlight:Destroy()
	end)
	tween:Play()
end

----------------------------------------------------------------
-- 흔들림. 서버 건물을 이 클라이언트에서만 잠깐 움직였다가 원래 자리로 되돌린다.
----------------------------------------------------------------
local function shake(model: Model, intensity: number)
	if shaking[model] then
		return -- 이미 흔들리는 중이면 원래 위치를 덮어쓰지 않는다
	end
	local origin = model:GetPivot()
	local originScale = model:GetScale()
	shaking[model] = origin

	-- 커질 때 바닥이 땅에 박히지 않도록, 기준점이 바닥에서 떨어진 만큼 위로 올려 준다
	local boxCFrame, boxSize = model:GetBoundingBox()
	local pivotHeight = origin.Position.Y - (boxCFrame.Position.Y - boxSize.Y / 2)

	local grow = lerp(SHAKE_SCALE, intensity)
	local tilt = lerp(SHAKE_TILT, intensity)
	local sway = lerp(SHAKE_SWAY, intensity)
	local swayAngle = math.random() * math.pi * 2
	local swayDirection = Vector3.new(math.cos(swayAngle), 0, math.sin(swayAngle))
	local elapsed = 0

	local function restore()
		model:ScaleTo(originScale)
		model:PivotTo(origin)
	end

	local connection
	connection = RunService.RenderStepped:Connect(function(dt)
		elapsed += dt
		if not model.Parent or elapsed >= SHAKE_DURATION then
			connection:Disconnect()
			shaking[model] = nil
			if model.Parent then
				restore()
			end
			return
		end

		-- 감쇠 진동: 처음 한 번 크게 부풀고, 출렁이며 잦아든다
		local envelope = math.exp(-SHAKE_DAMPING * elapsed)
		local wave = math.sin(elapsed * SHAKE_FREQUENCY * math.pi * 2)
		local swell = math.sin(math.min(elapsed / 0.12, 1) * math.pi / 2) -- 첫 부풂은 부드럽게 시작
		local scale = 1 + grow * envelope * (0.6 * swell + 0.4 * wave)
		local lean = tilt * envelope * wave
		local slide = sway * envelope * wave

		model:ScaleTo(originScale * scale)
		model:PivotTo(
			CFrame.new(swayDirection * slide + Vector3.new(0, (scale - 1) * pivotHeight, 0))
				* origin
				* CFrame.Angles(lean * swayDirection.Z, 0, -lean * swayDirection.X)
		)
	end)
end

----------------------------------------------------------------
-- 반짝이
----------------------------------------------------------------
local function sparkle(position: Vector3, color: Color3, count: number)
	local holder = Instance.new("Attachment")
	holder.WorldPosition = position
	holder.Parent = workspace.Terrain

	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = SPARKLE_TEXTURE
	emitter.Color = ColorSequence.new(Color3.new(1, 1, 1), color)
	emitter.LightEmission = 1
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.9),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = NumberSequence.new(0, 1)
	emitter.Lifetime = NumberRange.new(0.4, 0.8)
	emitter.Speed = NumberRange.new(6, 14)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Drag = 4
	emitter.Rate = 0
	emitter.Parent = holder
	emitter:Emit(count)

	task.delay(1.2, function()
		holder:Destroy()
	end)
end

----------------------------------------------------------------
-- 구슬
----------------------------------------------------------------
local function groundY(position: Vector3, fallback: number, ignore: { Instance }): number
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	local result = workspace:Raycast(position + Vector3.new(0, 20, 0), Vector3.new(0, -60, 0), params)
	return if result then result.Position.Y else fallback
end

local function makeOrb(color: Color3, image: string?): BasePart
	local orb = Instance.new("Part")
	orb.Shape = Enum.PartType.Ball
	orb.Size = Vector3.one * ORB_SIZE
	orb.Anchored = true
	orb.CanCollide = false
	orb.CanTouch = false
	orb.CanQuery = false
	orb.CastShadow = false

	if image then
		-- 자원 아이콘을 빌보드 GUI로 띄운다. 파트는 위치만 잡고 보이지 않는다.
		orb.Transparency = 1

		local billboard = Instance.new("BillboardGui")
		billboard.Name = "Icon"
		billboard.Size = UDim2.fromScale(ICON_SIZE, ICON_SIZE)
		billboard.LightInfluence = 0
		billboard.MaxDistance = 1000
		billboard.Adornee = orb
		billboard.Parent = orb

		-- 아이콘 뒤 희귀도 색 빛무리
		local glow = Instance.new("Frame")
		glow.AnchorPoint = Vector2.new(0.5, 0.5)
		glow.Position = UDim2.fromScale(0.5, 0.5)
		glow.Size = UDim2.fromScale(0.95, 0.95)
		glow.BackgroundColor3 = color
		glow.BackgroundTransparency = 0.45
		glow.BorderSizePixel = 0
		glow.Parent = billboard
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = glow

		local icon = Instance.new("ImageLabel")
		icon.Name = "Image"
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.Position = UDim2.fromScale(0.5, 0.5)
		icon.Size = UDim2.fromScale(1, 1)
		icon.BackgroundTransparency = 1
		icon.Image = image
		icon.ScaleType = Enum.ScaleType.Fit
		icon.Parent = billboard
	else
		-- 아이콘을 못 찾으면 희귀도 색 구슬로 대신한다
		orb.Material = Enum.Material.Neon
		orb.Color = color
	end

	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, ORB_SIZE * 0.3, 0)
	a0.Parent = orb
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -ORB_SIZE * 0.3, 0)
	a1.Parent = orb
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Color = ColorSequence.new(color)
	trail.LightEmission = 1
	trail.Transparency = NumberSequence.new(0.3, 1)
	trail.Lifetime = 0.2
	trail.Parent = orb

	return orb
end

-- spin: 아이콘 기울기(도). 날아가는 동안 살짝 흔들린다.
local function moveOrb(orb: BasePart, position: Vector3, scale: number, spin: number?)
	orb.CFrame = CFrame.new(position)
	local billboard = orb:FindFirstChild("Icon") :: BillboardGui?
	if billboard then
		billboard.Size = UDim2.fromScale(ICON_SIZE * scale, ICON_SIZE * scale)
		local icon = billboard:FindFirstChild("Image") :: ImageLabel?
		if icon then
			icon.Rotation = spin or 0
		end
	else
		orb.Size = Vector3.one * ORB_SIZE * scale
	end
end

local function playPickup(position: Vector3)
	local now = os.clock()
	if now - lastPickupSound < PICKUP_GAP then
		return
	end
	if now - lastPickupSound > 0.6 then
		pickupStreak = 0
	end
	lastPickupSound = now
	pickupStreak += 1
	local pitch = math.min(PICKUP_PITCH.X + pickupStreak * 0.04, PICKUP_PITCH.Y)
	playSound(position, PICKUP_VOLUME, pitch)
end

-- 구슬 하나: 터져 나옴 → 바닥에서 통통 → 잠깐 머묾 → 도움닫기(플레이어 반대쪽으로 살짝 물러남)
-- → 가속하며 플레이어에게 쇽 빨려 감
-- flight: 바닥에 닿기까지 걸리는 시간. 높이 튄 구슬일수록 길다.
local function launchOrb(start: Vector3, landing: Vector3, peak: number, flight: number, kind, delayTime: number)
	activeOrbs += 1
	local orb = makeOrb(kind.color, kind.image)
	moveOrb(orb, start, 0.3)
	orb.Parent = effectFolder

	local radius = (if kind.image then ICON_SIZE else ORB_SIZE) / 2
	local wobble = (math.random() * 2 - 1) * ICON_WOBBLE
	local bounceHeight = randomBetween(ORB_BOUNCE_HEIGHT)
	local rest = randomBetween(ORB_REST) + delayTime
	local pullTime = randomBetween(ORB_PULL_TIME)
	local bobSeed = math.random() * math.pi * 2
	local elapsed = 0
	local windupFrom: Vector3? = nil
	local windupTo: Vector3? = nil
	local windupElapsed = 0
	local pullSpeed = 0
	local pullAccel: number? = nil
	local pullStartDistance = 1
	local pullElapsed = 0
	local connection

	local function finish()
		connection:Disconnect()
		orb:Destroy()
		activeOrbs -= 1
	end

	connection = RunService.RenderStepped:Connect(function(dt)
		elapsed += dt

		-- 1. 포물선으로 터져 나온다
		if elapsed < flight then
			local t = elapsed / flight
			local flat = start:Lerp(landing, t)
			local height = (1 - t) * (start.Y - landing.Y) + 4 * peak * t * (1 - t)
			moveOrb(
				orb,
				Vector3.new(flat.X, landing.Y + height + radius * t, flat.Z),
				0.3 + 0.7 * math.min(t * 3, 1),
				wobble * (1 - t)
			)
			return
		end

		-- 2. 바닥에서 한 번 통통 튄다
		local afterLand = elapsed - flight
		local resting = landing + Vector3.new(0, radius, 0)
		if afterLand < ORB_BOUNCE then
			local t = afterLand / ORB_BOUNCE
			moveOrb(orb, resting + Vector3.new(0, 4 * bounceHeight * t * (1 - t), 0), 1)
			return
		end

		-- 3. 잠깐 바닥에 머물며 살짝 둥실거린다
		if afterLand < ORB_BOUNCE + rest then
			local bob = (math.sin(elapsed * 6 + bobSeed) + 1) * 0.08
			moveOrb(orb, resting + Vector3.new(0, bob, 0), 1)
			return
		end

		local character = player.Character
		local rootPart = character and character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not rootPart then
			finish()
			return
		end
		local target = rootPart.Position

		-- 4. 도움닫기: 플레이어 반대쪽으로 살짝 물러나며 떠오른다(감속하며 멈춤)
		if windupElapsed < ORB_WINDUP_TIME then
			if not windupFrom then
				windupFrom = orb.Position
				local away = Vector3.new(orb.Position.X - target.X, 0, orb.Position.Z - target.Z)
				away = if away.Magnitude > 1e-3 then away.Unit else Vector3.xAxis
				windupTo = orb.Position + away * ORB_WINDUP_DISTANCE + Vector3.new(0, ORB_WINDUP_LIFT, 0)
			end
			windupElapsed += dt
			local t = math.min(windupElapsed / ORB_WINDUP_TIME, 1)
			local eased = 1 - (1 - t) * (1 - t)
			moveOrb(orb, (windupFrom :: Vector3):Lerp(windupTo :: Vector3, eased), 1 + 0.15 * eased)
			return
		end

		-- 5. 멈춘 상태에서 가속이 붙으며 플레이어에게 쇽 빨려 간다. 목표는 매 프레임 다시 잡는다.
		local offset = target - orb.Position
		local distance = offset.Magnitude
		if not pullAccel then
			-- 처음 거리를 pullTime 안에 등가속도로 닿는 가속도
			pullStartDistance = math.max(distance, 1)
			pullAccel = 2 * pullStartDistance / (pullTime * pullTime)
		end
		pullElapsed += dt
		pullSpeed += (pullAccel :: number) * dt
		local step = pullSpeed * dt

		if step >= distance or pullElapsed >= ORB_PULL_TIMEOUT then
			playPickup(target)
			finish()
			return
		end
		local progress = 1 - math.clamp(distance / pullStartDistance, 0, 1)
		moveOrb(orb, orb.Position + offset.Unit * step, 1.15 - 0.6 * progress)
	end)
end

-- 수확량을 구슬 수로 나눈다. 종류마다 최소 1개, 나머지는 양에 비례.
-- 구슬 하나 = { color = 희귀도 색, image = 자원 아이콘 }
local function orbKinds(gained, count: number)
	local entries, total = {}, 0
	for itemId, amount in gained do
		local item = Items.ById[itemId]
		if item and amount > 0 then
			table.insert(entries, {
				color = RARITY_COLOR[item.rarity] or RARITY_COLOR.Common,
				image = icons[itemId],
				amount = amount,
			})
			total += amount
		end
	end
	if total == 0 then
		return {}
	end

	local colors = {}
	for _, entry in entries do
		local share = math.max(1, math.floor(count * entry.amount / total + 0.5))
		share = math.min(share, entry.amount) -- 3개 수확에 구슬 10개가 나오지 않게
		for _ = 1, share do
			table.insert(colors, entry)
		end
	end
	return colors
end

local function burst(model: Model, gained, intensity: number)
	local boxCFrame, boxSize = model:GetBoundingBox()
	local center = boxCFrame.Position
	local bottom = center.Y - boxSize.Y / 2
	local top = center.Y + boxSize.Y / 2
	local start = Vector3.new(center.X, bottom + boxSize.Y * 0.6, center.Z)
	local edge = math.max(boxSize.X, boxSize.Z) / 2

	local colors = orbKinds(gained, math.floor(lerp(ORB_COUNT, intensity) + 0.5))
	local room = math.max(0, MAX_ACTIVE_ORBS - activeOrbs)
	local ignore = { effectFolder, model, player.Character }
	local villagers = workspace:FindFirstChild("ClientVillagers")
	if villagers then
		table.insert(ignore, villagers)
	end

	local mainColor = if colors[1] then colors[1].color else RARITY_COLOR.Common
	sparkle(Vector3.new(center.X, math.min(top, start.Y + 2), center.Z), mainColor, math.floor(lerp(SPARKLE_COUNT, intensity)))
	playSound(start, POP_VOLUME, 1 - 0.15 * intensity)

	-- 모두 동시에 튀어나오되, 구슬마다 높이와 거리는 제각각이다
	local count = math.min(#colors, room)
	local maxSpread = lerp(ORB_SPREAD, intensity)
	local baseHeight = lerp(ORB_LAUNCH_HEIGHT, intensity)
	for index = 1, count do
		local angle = (index / count) * math.pi * 2 + (math.random() - 0.5) * 0.8
		local distance = edge + maxSpread * randomBetween(ORB_SPREAD_RANDOM)
		local flat = Vector3.new(center.X + math.cos(angle) * distance, bottom, center.Z + math.sin(angle) * distance)
		local landing = Vector3.new(flat.X, groundY(flat, bottom, ignore), flat.Z)
		local heightScale = randomBetween(ORB_HEIGHT_RANDOM)
		local flight = ORB_FLIGHT * math.sqrt(heightScale) -- 높이 뜬 만큼 체공 시간이 길다
		launchOrb(start, landing, baseHeight * heightScale, flight, colors[index], index * 0.03)
	end
end

----------------------------------------------------------------
local function onHarvested(gained, uid, ratio)
	if typeof(uid) ~= "string" then
		return
	end
	local model = findMyModel(uid)
	if not model then
		return -- 보관하면서 회수한 경우처럼 건물이 이미 사라졌으면 연출하지 않는다
	end

	local fill = if typeof(ratio) == "number" then math.clamp(ratio, 0, 1) else 0.5
	local intensity = MIN_INTENSITY + (1 - MIN_INTENSITY) * fill

	flash(model, intensity)
	shake(model, intensity)
	burst(model, gained, intensity)
end

function HarvestEffect.start()
	effectFolder = Instance.new("Folder")
	effectFolder.Name = "HarvestEffects"
	effectFolder.Parent = workspace

	task.spawn(function()
		icons = loadIcons()
	end)

	Net.event("Harvested").OnClientEvent:Connect(onHarvested)
end

return HarvestEffect

