# Tuning cars

Open `data/tuning/<class>.tres` in the Godot inspector. Each field has a range and a tooltip. Classes: street, muscle,
tuner, rally, exotic, hyper, police, suv. A car picks its class in `data/vehicles.json`, which also holds what is unique
to it: mass, power (kW), top speed (m/s), grip, rear grip share, gears and redline.

| Group | Fields | Effect |
|---|---|---|
| Tyres | `mu`, `peak_slip`, `shape_c`, `curve_e`, `load_sensitivity`, `spin_grip` | `mu * load * sin(C atan(Bx - E(Bx - atan Bx)))`; load sensitivity takes grip from the heavily loaded wheel |
| Camber | `camber_front/rear`, `camber_gain`, `camber_best`, `camber_loss` | grip falls with the square of the distance from the best camber |
| Suspension | `spring_front/rear` (Hz), `damping`, `anti_roll_front/rear` | more front anti-roll gives understeer, more rear gives oversteer |
| Aero | `downforce_front/rear` | grows with the square of speed |
| Drivetrain | `torque_curve`, `ratio_spread`, `shift_up_time`, `shift_down_time`, `efficiency` | |
| Turbo | `turbo_share`, `spool_time`, `spool_from`, `blow_off_delay` | lag below `spool_from` of the redline; the valve opens after the delay |
| Drift | `drift_assist` (0 = none, 1 = most), `drift_angle_min/max`, `drift_rear_grip`, `drift_blend_time`, `traction_control`, `launch_grip` | |

Drift states: GRIP, ENTRY (handbrake, or a quick brake tap while steering), HOLD (the assist steers the slide towards an angle set
by your steering), EXIT (grip returns over `drift_blend_time`).

`python3 tools/data/build_catalogue.py` rebuilds the catalogue and leaves tuning files alone; `--tuning` resets them.
Check a change with the `physics` and `cars` tests.
