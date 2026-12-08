-- 클라이언트 진입점

local BuildMode = require(script.Parent.BuildMode)
local VillageUiBridge = require(script.Parent.VillageUiBridge)
local Guide = require(script.Parent.Guide)
local VillageView = require(script.Parent.VillageView)
local AdminUi = require(script.Parent.AdminUi)
local HarvestEffect = require(script.Parent.HarvestEffect)

BuildMode.start()
VillageUiBridge.start() -- 새 UI 연결. 다른 모듈의 안내 문구가 이 UI로 나온다.
Guide.start()
VillageView.start()
AdminUi.start()
HarvestEffect.start()
