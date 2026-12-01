ITEM.name = "Gold Ore"
ITEM.description = "A chunk of gold ore."
ITEM.model = "models/ore_tiny.mdl"
ITEM.skin = 2
-- Priced up as the valuable ore: the depot ships at ITEM.price (cityeconomy's levy and import
-- markup keep any export below its import price), so a high price is a high shipped value.
ITEM.price = 15
ITEM.width = 1
ITEM.height = 1
ITEM.iconCam = {
	pos = Vector(509.64, 427.61, 310.24),
	ang = Angle(25, 220, 0),
	fov = 0.81
}