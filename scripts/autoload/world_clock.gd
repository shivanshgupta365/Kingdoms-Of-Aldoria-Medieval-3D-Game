extends Node

signal time_changed(hour: float)
signal weather_changed(weather: String)

var hour := 8.0
var day := 1
var weather := "clear"
var speed := 0.012
var _weather_timer := 180.0
var _time_signal_accumulator := 0.0

const TIME_SIGNAL_INTERVAL := 0.25
const WEATHER_INTERVAL_SECONDS := 180.0
const WEATHER_STATES: Array[String] = ["clear", "overcast", "rain"]

func _process(delta: float) -> void:
	hour += delta * speed
	var crossed_midnight := false
	if hour >= 24.0:
		hour -= 24.0
		day += 1
		crossed_midnight = true
	_weather_timer -= delta
	if _weather_timer <= 0.0:
		_weather_timer = WEATHER_INTERVAL_SECONDS
		_set_weather(WEATHER_STATES.pick_random())
	# The HUD does not need a 60/120 Hz clock signal, and broadcasting every
	# rendered frame made all twelve NPCs reset their NavigationAgent targets at
	# the same rate. Four updates per second keeps the display responsive while
	# leaving the schedule simulation and path server quiet between real changes.
	_time_signal_accumulator += delta
	if crossed_midnight or _time_signal_accumulator >= TIME_SIGNAL_INTERVAL:
		_time_signal_accumulator = fmod(_time_signal_accumulator, TIME_SIGNAL_INTERVAL)
		time_changed.emit(hour)

func set_time(value: float) -> void:
	hour = fposmod(value, 24.0)
	_time_signal_accumulator = 0.0
	time_changed.emit(hour)

func _set_weather(value: String) -> void:
	var resolved := value if value in WEATHER_STATES else "clear"
	if resolved == weather:
		return
	weather = resolved
	weather_changed.emit(weather)

func serialize() -> Dictionary:
	return {"hour": hour, "day": day, "weather": weather, "weather_timer": _weather_timer}

func restore(data: Dictionary) -> void:
	hour = fposmod(float(data.get("hour", 8.0)), 24.0)
	day = maxi(1, int(data.get("day", 1)))
	_set_weather(str(data.get("weather", "clear")))
	# Old saves and explicit new-session payloads have no timer and restart the
	# cycle. Current saves resume the partially elapsed weather interval.
	_weather_timer = clampf(float(data.get("weather_timer", WEATHER_INTERVAL_SECONDS)), 0.001, WEATHER_INTERVAL_SECONDS)
	_time_signal_accumulator = 0.0
	time_changed.emit(hour)
