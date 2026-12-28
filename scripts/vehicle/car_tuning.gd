class_name CarTuning
extends Resource
## Every handling number for one car class. Files live in data/tuning/*.tres: open one in the Godot inspector, change it,
## press play. (This is the Godot counterpart of an Unreal data asset with UPROPERTY fields.)

@export_group("Tyres (Magic Formula)")
## Peak friction coefficient at the static wheel load, before the car's own `grip` figure.
@export_range(0.5, 2.0, 0.01) var mu := 1.0
## Slip angle of maximum grip, degrees. B is solved from this.
@export_range(2.0, 14.0, 0.1) var peak_slip := 6.0
## C: 1.3 falls away gently past the peak, 1.7 snaps.
@export_range(1.05, 1.95, 0.01) var shape_c := 1.45
## E: curvature around the peak.
@export_range(-3.0, 0.95, 0.01) var curve_e := 0.1
## Grip coefficient lost per 100% of extra load. 0 = grip rises linearly with weight.
@export_range(0.0, 0.5, 0.01) var load_sensitivity := 0.12
## Share of peak grip left when the wheels spin or lock.
@export_range(0.4, 1.0, 0.01) var spin_grip := 0.82

@export_group("Camber")
## Negative leans the top of the wheel inwards, degrees.
@export_range(-6.0, 2.0, 0.1) var camber_front := -2.0
@export_range(-6.0, 2.0, 0.1) var camber_rear := -1.4
## Camber gained per centimetre of bump travel, degrees.
@export_range(0.0, 1.0, 0.01) var camber_gain := 0.25
## Lean into the corner that gives the most grip, degrees, and the loss per squared degree away from it.
@export_range(0.0, 6.0, 0.1) var camber_best := 2.5
@export_range(0.0, 0.02, 0.0005) var camber_loss := 0.004

@export_group("Suspension")
## Ride frequency in Hz: 1.5 soft road car, 2.5 stiff, 3.5 race.
@export_range(1.0, 5.0, 0.05) var spring_front := 1.85
@export_range(1.0, 5.0, 0.05) var spring_rear := 1.85
## Fraction of critical damping.
@export_range(0.1, 1.5, 0.01) var damping := 0.62
## Anti-roll bar stiffness as a multiple of the wheel spring. More at the front pushes, more at the rear rotates.
@export_range(0.0, 3.0, 0.05) var anti_roll_front := 0.6
@export_range(0.0, 3.0, 0.05) var anti_roll_rear := 0.45

@export_group("Aero")
## Newtons per (m/s)^2 on each axle.
@export_range(0.0, 4.0, 0.01) var downforce_front := 0.8
@export_range(0.0, 4.0, 0.01) var downforce_rear := 0.9

@export_group("Drivetrain")
## Engine torque shape: x = rpm / redline, y = share of peak torque. Peak torque follows from the car's rated power.
@export var torque_curve := PackedVector2Array([Vector2(0, 0.55), Vector2(0.3, 0.86), Vector2(0.55, 1.0), Vector2(0.8, 0.95), Vector2(1.0, 0.78)])
## Relative gear ratios, first to last, before the final drive. Missing gears are filled in from the car's top speed.
@export var ratio_spread := 4.4  ## first gear ratio divided by top gear ratio
@export_range(0.02, 0.6, 0.01) var shift_up_time := 0.13
@export_range(0.02, 0.6, 0.01) var shift_down_time := 0.09
@export_range(0.6, 1.0, 0.01) var efficiency := 0.90

@export_group("Turbo")
## Share of the torque that only exists on boost. 0 = naturally aspirated.
@export_range(0.0, 0.7, 0.01) var turbo_share := 0.0
## Seconds to spool from nothing at full load.
@export_range(0.05, 2.5, 0.01) var spool_time := 0.6
## rpm / redline where the turbo starts to work.
@export_range(0.05, 0.9, 0.01) var spool_from := 0.32
## The blow-off valve opens this long after the throttle shuts, then dumps the boost.
@export_range(0.0, 0.5, 0.01) var blow_off_delay := 0.07

@export_group("Drift")
## 0 leaves the car alone, 1 holds the chosen angle for the player.
@export_range(0.0, 1.0, 0.01) var drift_assist := 0.75
@export_range(5.0, 40.0, 1.0) var drift_angle_min := 16.0
@export_range(20.0, 65.0, 1.0) var drift_angle_max := 42.0
## Rear grip while sliding, share of normal.
@export_range(0.3, 1.0, 0.01) var drift_rear_grip := 0.80
## Seconds to blend between grip and drift handling.
@export_range(0.05, 1.5, 0.01) var drift_blend_time := 0.28
@export_range(0.0, 1.0, 0.01) var traction_control := 0.7
## Share of peak grip traction control lets the driven wheels use.
@export_range(0.5, 1.0, 0.01) var launch_grip := 0.94

@export_group("Steering")
@export_range(15.0, 45.0, 0.5) var max_lock := 35.0
@export_range(1.0, 10.0, 0.1) var steer_rate := 3.4
