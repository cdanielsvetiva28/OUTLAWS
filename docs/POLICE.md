# Police

| Heat | Units | What they do |
|---|---|---|
| 1-2 | cruisers | tail; from heat 2 also cut across the nose |
| 3-4 | heavy SUVs | PIT, coordinated box-in, static roadblocks with a gap; spikes in the gap from heat 4 |
| 5 | tactical interceptors | all of the above plus rolling roadblocks |

**`police_unit.gd`**: one brain per car. Ten times a second PATROL, INTERCEPT, PIT_MANEUVER, BOX_IN, ROADBLOCK and
LOST_CONTACT each get a utility score. A unit switches only if another state wins by `MARGIN` and the current one has
lasted its `DWELL`. That hysteresis prevents flicker. Two PID controllers (`pid.gd`) steer to an aim point and hold a
speed. `aggression()` combines heat, distance and the player's speed.

**`police_dispatch.gd`**: unit caps, box-in slots, roadblocks, spikes and evasion. Rays from each windscreen to the player
decide who sees you. Out of sight for `6 + 3 x heat` seconds means escaped (30% less with ghost plates).

**Finding the way**: `nav.gd` follows a circuit; `scripts/world/road_nav.gd` runs A* over the open world's streets.

## Radio
Connect to `PoliceDispatch.radio(id: StringName, text: String)`. `id` is also the file name in `assets/audio/radio/`.
Replace those files with recorded lines, or edit `tools/audio/radio.py` (needs espeak-ng) and run it.
