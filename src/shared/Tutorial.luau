-- 튜토리얼 단계별로 누를 수 있는 것. 기획: 현재 필요한 버튼이나 카드 하나만 쓰게 한다.
-- 단계 순서는 Guide.luau의 STEPS, Village.luau의 tutorialStepDone과 같다.
-- buttons: Normal 화면 버튼 이름, buildings: 놓을 수 있는 건물 ID

local Tutorial = {}

local STEPS = {
	{ buttons = { BulildMode = true }, buildings = { Cottage2 = true } },
	{ buttons = { BulildMode = true }, buildings = { Farm = true } },
	{ buttons = {}, buildings = {} }, -- 주민 출근 관찰
	{ buttons = {}, buildings = {} }, -- 농장에 닿기
	{ buttons = { Pets = true }, buildings = {} }, -- 밀 판매
	{ buttons = { Shop = true, Buildings = true }, buildings = {} }, -- 상점에서 벌목장 구매
	{ buttons = { BulildMode = true }, buildings = { Lumberyard = true, Cottage2 = true } },
}

-- 마을로 돌아가는 버튼은 길을 잃지 않게 항상 열어 둔다
local ALWAYS = { MyVillage = true }

Tutorial.BLOCKED_TEXT = "Follow the guide first"

-- 이 단계에서 놓을 수 있는 건물 ID 목록(없으면 빈 표)
function Tutorial.buildingsOf(step: number?)
	local rule = step and STEPS[step]
	return if rule then rule.buildings else {}
end

function Tutorial.canPress(step: number?, button: string): boolean
	local rule = step and STEPS[step]
	return rule == nil or ALWAYS[button] == true or rule.buttons[button] == true
end

function Tutorial.canPlace(step: number?, buildingId: string): boolean
	local rule = step and STEPS[step]
	return rule == nil or rule.buildings[buildingId] == true
end

return Tutorial
