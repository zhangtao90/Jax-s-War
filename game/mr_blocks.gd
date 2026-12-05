extends RefCounted
## Baked block catalogue. Only a template ID and a quarter-turn are picked at runtime.
## All prop footprints stay in the four corner plots; the cross and ports are invariant.

const HALF := 4.0
const PORT_HALF := 1.22
const AISLE_HALF := 1.52
const PORTS := [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]

enum Kind { COVER, PARTITION, CRATE, SHELTER, LOOKOUT }

const NAMES := ["掩体院", "隔挡阵地", "岗棚", "瞭望岗", "补给站","门楼巷","双仓院","采光车间","集市角",
	"水塔坪","阶台街","高岗驿","弧棚里","双脊院","维修圃"]
# kind, local centre, complete horizontal envelope (including roof and trim)
const ITEMS := [
	[[Kind.COVER,Vector2(-2.73,-2.89),Vector2(1.91,.65)],
	 [Kind.COVER,Vector2(2.95,2.63),Vector2(.63,1.87)],
	 [Kind.CRATE,Vector2(2.86,-2.93),Vector2(1.04,1.02)],
	 [Kind.CRATE,Vector2(-2.75,2.67),Vector2(.99,.87)]],
	[[Kind.PARTITION,Vector2(-2.83,-2.50),Vector2(1.94,.53)],
	 [Kind.PARTITION,Vector2(2.45,-2.83),Vector2(.57,1.92)],
	 [Kind.PARTITION,Vector2(-2.88,2.79),Vector2(.60,1.78)],
	 [Kind.COVER,Vector2(2.90,2.88),Vector2(1.66,.56)]],
	[[Kind.SHELTER,Vector2(-2.80,-2.80),Vector2(2.06,2.03)],
	 [Kind.CRATE,Vector2(2.78,-2.75),Vector2(1.24,1.07)],
	 [Kind.COVER,Vector2(2.80,2.86),Vector2(1.81,.69)]],
	[[Kind.LOOKOUT,Vector2(2.80,-2.81),Vector2(2.02,2.02)],
	 [Kind.PARTITION,Vector2(-2.81,2.92),Vector2(1.96,.46)],
	 [Kind.CRATE,Vector2(2.73,2.64),Vector2(.93,.94)]],
	[[Kind.CRATE,Vector2(-2.93,-2.70),Vector2(1.64,1.65)],
	 [Kind.CRATE,Vector2(2.88,2.88),Vector2(1.50,1.58)],
	 [Kind.SHELTER,Vector2(-2.79,2.78),Vector2(2.05,2.08)],
	 [Kind.COVER,Vector2(2.69,-2.84),Vector2(.65,1.78)]],
	# Catalogue IDs: 10..18 cover, 20..34 furniture, 40..48 buildings.
	[[40,Vector2(-2.77,-2.80),Vector2(2.04,1.92)],[12,Vector2(2.78,-2.66),Vector2(1.92,.74)],[24,Vector2(2.60,2.81),Vector2(.92,1.24)]],
	[[41,Vector2(2.77,2.76),Vector2(1.98,2.03)],[20,Vector2(-2.69,2.71),Vector2(1.39,1.28)],[11,Vector2(-2.76,-2.72),Vector2(.74,1.85)]],
	[[42,Vector2(-2.76,2.80),Vector2(1.92,2.02)],[31,Vector2(2.69,2.66),Vector2(1.6,1.0)],[15,Vector2(2.84,-2.62),Vector2(1.75,.9)]],
	[[43,Vector2(2.73,-2.77),Vector2(2.,1.90)],[25,Vector2(-2.75,2.76),Vector2(1.14,1.47)],[26,Vector2(-2.77,-2.60),Vector2(1.5,.75)],[14,Vector2(2.65,2.78),Vector2(.69,1.78)]],
	[[44,Vector2(-2.81,-2.76),Vector2(1.88,2.01)],[32,Vector2(-2.80,2.62),Vector2(1.75,.88)],[17,Vector2(2.69,2.72),Vector2(1.87,.62)]],
	[[45,Vector2(2.73,2.77),Vector2(2.03,1.96)],[13,Vector2(-2.66,-2.79),Vector2(.72,1.74)],[27,Vector2(2.72,-2.65),Vector2(1.55,.87)]],
	[[46,Vector2(-2.75,2.78),Vector2(1.94,2.02)],[33,Vector2(-2.65,-2.66),Vector2(.91,1.06)],[10,Vector2(2.78,2.80),Vector2(1.76,.73)]],
	[[47,Vector2(2.77,-2.74),Vector2(1.97,2.01)],[28,Vector2(2.78,2.78),Vector2(1.36,1.34)],[16,Vector2(-2.72,2.80),Vector2(1.8,.70)]],
	[[48,Vector2(-2.75,-2.77),Vector2(2.02,1.96)],[34,Vector2(2.72,-2.62),Vector2(.89,.98)],[18,Vector2(-2.77,2.73),Vector2(1.91,.75)]],
	[[23,Vector2(-2.64,-2.73),Vector2(1.31,1.44)],[22,Vector2(-2.76,2.72),Vector2(.95,1.05)],[30,Vector2(2.75,-2.8),Vector2(1.56,1.03)],[29,Vector2(2.75,2.71),Vector2(1.28,1.21)]],
]

static func valid_footprint(rect: Rect2) -> bool:
	var bound := HALF-.12
	if rect.position.x < -bound or rect.position.y < -bound or rect.end.x > bound or rect.end.y > bound:
		return false
	return (rect.end.x <= -AISLE_HALF or rect.position.x >= AISLE_HALF) \
		and (rect.end.y <= -AISLE_HALF or rect.position.y >= AISLE_HALF)

static func valid_catalogue() -> bool:
	if PORT_HALF >= AISLE_HALF or ITEMS.size() != NAMES.size():
		return false
	for template: Array in ITEMS:
		for i in template.size():
			var center: Vector2 = template[i][1]
			var size: Vector2 = template[i][2]
			var footprint := Rect2(center-size*.5,size)
			if not valid_footprint(footprint):
				return false
			for j in range(i):
				var other_size: Vector2 = template[j][2]
				var other_center: Vector2 = template[j][1]
				if footprint.intersects(Rect2(other_center-other_size*.5,other_size)):
					return false
	return true
