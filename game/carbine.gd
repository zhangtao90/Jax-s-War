class_name Carbine
extends RefCounted
## Seconds and angular feedback tuned for this game, with an endless reserve for the PC trial.

const CAPACITY := 30
const INTERVAL := .100
const RELOAD_TIME := 1.78
const EMPTY_TIME := 2.08
const RELOAD_CUES := [0.20, 0.54, 0.81]
const SWAY := [0.31, -0.12, 0.42, 0.28, -0.22, -0.34, 0.12]
const GOLDEN_ANGLE := 2.39996323

var rounds := CAPACITY
var reload_left := 0.0
var reload_length := 0.0
var reload_cue := 0
var cooldown := 0.0
var recoil := Vector2.ZERO
var bloom := 0.0
var shots := 0

func loading() -> bool:
	return reload_left > 0

func progress() -> float:
	return 1.0 - reload_left / reload_length if loading() else 0.0

func begin_reload() -> bool:
	if loading() or rounds == CAPACITY:
		return false
	reload_length = EMPTY_TIME if rounds == 0 else RELOAD_TIME
	reload_left = reload_length
	reload_cue = 0
	return true

func advance(delta: float) -> int:
	cooldown = maxf(0.0, cooldown - delta)
	recoil *= exp(-(10.0 if loading() else 6.8) * delta)
	bloom *= exp(-(7.0 if loading() else 2.8)*delta)
	if loading():
		reload_left = maxf(0, reload_left - delta)
		if not loading():
			rounds = CAPACITY
			return 4
		if reload_cue < RELOAD_CUES.size() and progress() >= RELOAD_CUES[reload_cue]:
			reload_cue += 1
			return reload_cue
	return 0

func ready_to_fire() -> bool:
	return not loading() and rounds > 0 and cooldown < .00001

func commit(aimed: bool, crouch: float, speed: float) -> Vector2:
	assert(ready_to_fire())
	# Use measured travel, so braking or pressing against a wall settles the cone.
	var moving := clampf(speed/2.35, 0.0, 1.0)
	var running := smoothstep(2.35, 4.55, speed)
	var stance := clampf(crouch, 0.0, 1.0)
	var hold := .86 if aimed else 1.13
	var climb := lerpf(1.65+moving*.45+running*2.10, .75+moving*.27, stance)*hold
	var cone := lerpf(3.6+moving*2.5+running*5.7, 1.40+moving*.75, stance)*hold
	var upper := lerpf(6.9+moving*1.1+running*5.1, 2.65, stance)
	var previous := recoil
	recoil.x = clampf(recoil.x+float(SWAY[shots % SWAY.size()])*deg_to_rad(climb*1.42), -.13, .13)
	recoil.y = minf(deg_to_rad(upper), recoil.y+deg_to_rad(climb))
	# Vary the direction and radius per round, with a widening cone during bursts.
	var angle := (shots+.32)*GOLDEN_ANGLE
	var radial := sqrt(fposmod((shots+.5)*.754877666, 1.0))
	var spread := deg_to_rad(cone*lerpf(.095+running*.22,1.0,bloom))*radial
	var sample := Vector2(cos(angle),sin(angle))*spread
	bloom = minf(1.0,bloom+.25)
	rounds -= 1
	shots += 1
	cooldown = INTERVAL
	return previous.lerp(recoil,.34)+sample
