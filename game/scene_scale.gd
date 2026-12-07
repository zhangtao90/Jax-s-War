extends RefCounted
## Real metres per game unit. XR and measured terrain use the reciprocal.

const DEFAULT := .05

static func units_per_metre(metres_per_unit: float) -> float:
	return 1.0/metres_per_unit
