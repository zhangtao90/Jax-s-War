extends RefCounted
## Real metres per game unit. XR and measured terrain use the reciprocal.

const DEFAULT := .05
const MIN := .01
const MAX := 1.0

static func units_per_metre(metres_per_unit: float) -> float:
	return 1.0/metres_per_unit

static func valid(value: float) -> bool:
	return is_finite(value) and value >= MIN and value <= MAX

static func parse(text: String) -> float:
	if not text.is_valid_float():
		return -1.
	var value := text.to_float()
	return value if valid(value) else -1.
