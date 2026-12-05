extends RefCounted
## Use wall-clock frame intervals, not the refresh rate requested from OpenXR.

const WINDOW := 36
var intervals: Array[float] = []
var previous := 0
var stable_below_target := false

func sample(now: int, tracking: bool, refresh: float, allow_stable_slow := false) -> bool:
	stable_below_target = false
	if not tracking:
		intervals.clear()
		previous = 0
		return false
	if previous > 0:
		var interval := (now-previous)/1000.0
		if interval > 46.0:
			intervals.clear()
		else:
			intervals.append(interval)
	previous = now
	if intervals.size() < WINDOW:
		return false
	if intervals.size() > WINDOW:
		intervals.pop_front()
	var budget := 1000.0/clampf(refresh,72.0,90.0)
	var ordered := intervals.duplicate()
	ordered.sort()
	# After resource warm-up, a consistently slower renderer must not leave
	# a fully loaded mission behind its curtain forever. This is a stability
	# check; headset FPS acceptance still uses the measured performance log.
	if allow_stable_slow and float(ordered[WINDOW/2]) > budget:
		budget = float(ordered[WINDOW/2])
		stable_below_target = true
	return float(ordered[WINDOW/2]) <= budget*1.32 and \
		float(ordered[ceili(WINDOW*.95)-1]) <= budget*1.95 and \
		float(intervals.reduce(func(total: float, ms: float): return total+ms,0.0))/WINDOW <= budget*1.25
