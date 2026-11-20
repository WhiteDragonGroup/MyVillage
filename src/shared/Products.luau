-- Robux 개발자 상품. Creator Dashboard(또는 Studio 게임 설정 > 수익 창출)에서 만든 상품 ID를 넣는다.
-- 0인 건물은 상점에 Robux 버튼을 보이지 않고 구매도 막는다.
-- 가격은 상품 설정에서 정한다(기획 미정, 우선 전부 5 Robux).

local Products = {}

Products.Buildings = {
	Cottage2 = 0,
	Cottage3 = 0,
	House4 = 0,
	House5 = 0,
	House6 = 0,
	Farm = 0,
	Lumberyard = 0,
	MushroomFarm = 0,
	Campfire = 0,
	HerbGarden = 0,
	Mine = 0,
	HotSpring = 0,
	Apiary = 0,
	TreeOfGrowth = 0,
	CrystalMine = 0,
	GrandSmelter = 0,
	BlessingAltar = 0,
	LargeWarehouse = 0,
}

-- [상품 ID] = 건물 ID
Products.BuildingByProduct = {}
for buildingId, productId in Products.Buildings do
	if productId ~= 0 then
		Products.BuildingByProduct[productId] = buildingId
	end
end

function Products.forBuilding(buildingId: string): number?
	local productId = Products.Buildings[buildingId]
	if productId and productId ~= 0 then
		return productId
	end
	return nil
end

return Products
