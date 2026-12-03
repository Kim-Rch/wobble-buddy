extends RefCounted

static func mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.8
	return m

static func mesh(parent: Node, m: Mesh, c: Color, pos := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = mat(c)
	mi.position = pos
	parent.add_child(mi)
	return mi

static func sphere(r: float, h := -1.0) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0 if h < 0.0 else h
	return s

static func cyl(r: float, h: float) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = r
	c.bottom_radius = r
	c.height = h
	return c

# Damped spring for squash & stretch. Returns Vector2(value, velocity).
static func spring(x: float, v: float, target: float, dt: float, k := 180.0, damp := 9.0) -> Vector2:
	v += ((target - x) * k - v * damp) * dt
	x += v * dt
	return Vector2(x, v)

# Volume-preserving squash: tall = thin, short = fat.
static func squash_scale(s: float) -> Vector3:
	s = clamp(s, 0.5, 1.6)
	var w := 1.0 / sqrt(s)
	return Vector3(w, s, w)
