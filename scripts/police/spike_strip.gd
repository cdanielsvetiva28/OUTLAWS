class_name SpikeStrip
extends Area3D
## Lies across part of the road; the first car over it loses tyre pressure.

signal struck(car: Vehicle)


func _init(width := 6.0) -> void:
	collision_layer = 0
	collision_mask = 2
	var c := CollisionShape3D.new()
	var b := BoxShape3D.new()
	b.size = Vector3(width, 0.8, 0.7)
	c.shape = b
	c.position.y = 0.4
	add_child(c)
	var spike := CylinderMesh.new()
	spike.top_radius = 0.0
	spike.bottom_radius = 0.028
	spike.height = 0.11
	spike.radial_segments = 6
	spike.rings = 1
	var steel := StandardMaterial3D.new()
	steel.metallic = 1.0
	steel.roughness = 0.25
	steel.albedo_color = Color(0.7, 0.72, 0.75)
	spike.material = steel
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = spike
	mm.instance_count = int(width / 0.13) * 3
	for i in mm.instance_count:
		mm.set_instance_transform(i, Transform3D(Basis(), Vector3((i / 3) * 0.13 - width * 0.5, 0.075, (i % 3 - 1) * 0.12)))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	add_child(mi)
	var base := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(width, 0.03, 0.42)
	var rubber := StandardMaterial3D.new()
	rubber.albedo_color = Color(0.85, 0.55, 0.02)
	rubber.roughness = 0.8
	bm.material = rubber
	base.mesh = bm
	base.position.y = 0.02
	add_child(base)
	body_entered.connect(func(o: Node3D) -> void:
		if o is Vehicle and not (o as Vehicle).spec.get("hidden", false):
			(o as Vehicle).puncture()
			struck.emit(o))
