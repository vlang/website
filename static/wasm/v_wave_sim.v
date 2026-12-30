// Pure V freestanding WebAssembly 2D isotropic wave & particle simulation.
// Compile: v -gc none -b wasm -prod -o static/wasm/v_wave_sim.wasm static/wasm/v_wave_sim.v

module main

const grid_w = 192
const grid_h = 120
const grid_len = 23040
const num_particles = 96

pub struct SimState {
pub mut:
	h0       [23040]f32
	h1       [23040]f32
	vort     [23040]f32
	fb       [23040]u32
	px       [96]f32
	py       [96]f32
	pvx      [96]f32
	pvy      [96]f32
	tick     i32
	preset   i32
	viz_mode i32
	energy   f32
}

@[inline]
fn clamp_f32(x f32, lo f32, hi f32) f32 {
	if x < lo {
		return lo
	}
	if x > hi {
		return hi
	}
	return x
}

@[inline]
fn clamp_i32(x i32, lo i32, hi i32) i32 {
	if x < lo {
		return lo
	}
	if x > hi {
		return hi
	}
	return x
}

@[inline]
fn fast_sin(x_in f32) f32 {
	mut x := x_in
	two_pi := f32(6.283185307)
	pi := f32(3.141592654)
	for x > pi {
		x -= two_pi
	}
	for x < -pi {
		x += two_pi
	}
	x2 := x * x
	return x * (f32(1.0) - x2 * (f32(0.16666667) - x2 * f32(0.00833333)))
}

@[inline]
fn fast_cos(x f32) f32 {
	return fast_sin(x + f32(1.570796327))
}

@[direct_array_access]
fn seed_particles(handle u32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	mut seed := u32(0x13579bdf)
	for i in 0 .. num_particles {
		seed = seed * u32(1664525) + u32(1013904223)
		rx := f32(seed & u32(0xffff)) / f32(65535.0)
		seed = seed * u32(1664525) + u32(1013904223)
		ry := f32(seed & u32(0xffff)) / f32(65535.0)
		s.px[i] = f32(12.0) + rx * f32(grid_w - 24)
		s.py[i] = f32(12.0) + ry * f32(grid_h - 24)
		s.pvx[i] = f32(0.0)
		s.pvy[i] = f32(0.0)
	}
}

@[export: 'sim_reset']
@[direct_array_access]
pub fn sim_reset(handle u32, preset i32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	s.preset = clamp_i32(preset, 0, 2)
	s.tick = 0
	s.energy = f32(0.0)
	for i in 0 .. grid_len {
		s.h0[i] = f32(0.0)
		s.h1[i] = f32(0.0)
		s.vort[i] = f32(0.0)
		s.fb[i] = u32(0xff120c09)
	}
	seed_particles(handle)
	if s.preset == 0 {
		sim_ripple(handle, f32(0.35), f32(0.50), f32(2.4), f32(0.065))
		sim_ripple(handle, f32(0.65), f32(0.50), f32(-2.4), f32(0.065))
	} else if s.preset == 1 {
		for k in 0 .. 6 {
			ang := f32(k) * f32(1.04719755)
			nx := f32(0.5) + f32(0.22) * fast_cos(ang)
			ny := f32(0.5) + f32(0.22) * fast_sin(ang)
			sign := if k % 2 == 0 { f32(1.8) } else { f32(-1.8) }
			sim_ripple(handle, nx, ny, sign, f32(0.05))
		}
	} else {
		sim_ripple(handle, f32(0.28), f32(0.34), f32(2.2), f32(0.055))
		sim_ripple(handle, f32(0.72), f32(0.34), f32(2.2), f32(0.055))
		sim_ripple(handle, f32(0.50), f32(0.70), f32(-2.6), f32(0.065))
	}
	render_frame(handle)
}

@[export: 'sim_init']
pub fn sim_init(preset i32) u32 {
	mut s := &SimState{}
	s.viz_mode = 0
	handle := u32(voidptr(s))
	sim_reset(handle, preset)
	return handle
}

@[export: 'sim_width']
pub fn sim_width() i32 {
	return grid_w
}

@[export: 'sim_height']
pub fn sim_height() i32 {
	return grid_h
}

@[export: 'sim_fb_ptr']
pub fn sim_fb_ptr(handle u32) &u32 {
	s := unsafe { &SimState(voidptr(handle)) }
	return &s.fb[0]
}

@[export: 'sim_step_count']
pub fn sim_step_count(handle u32) i32 {
	s := unsafe { &SimState(voidptr(handle)) }
	return s.tick
}

@[export: 'sim_energy']
pub fn sim_energy(handle u32) f32 {
	s := unsafe { &SimState(voidptr(handle)) }
	return s.energy
}

@[export: 'sim_set_viz_mode']
pub fn sim_set_viz_mode(handle u32, mode i32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	s.viz_mode = clamp_i32(mode, 0, 1)
	render_frame(handle)
}

@[export: 'sim_ripple']
@[direct_array_access]
pub fn sim_ripple(handle u32, nx f32, ny f32, strength f32, radius f32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	cx := clamp_f32(nx, f32(0.03), f32(0.97)) * f32(grid_w - 1)
	cy := clamp_f32(ny, f32(0.03), f32(0.97)) * f32(grid_h - 1)
	rad := clamp_f32(radius, f32(0.015), f32(0.25)) * f32(grid_h)
	rad2 := rad * rad
	x0 := clamp_i32(i32(cx - rad - 1), 1, grid_w - 2)
	x1 := clamp_i32(i32(cx + rad + 1), 1, grid_w - 2)
	y0 := clamp_i32(i32(cy - rad - 1), 1, grid_h - 2)
	y1 := clamp_i32(i32(cy + rad + 1), 1, grid_h - 2)
	for y in y0 .. y1 + 1 {
		dy := f32(y) - cy
		row := y * grid_w
		for x in x0 .. x1 + 1 {
			dx := f32(x) - cx
			d2 := dx * dx + dy * dy
			if d2 < rad2 {
				falloff := f32(1.0) - d2 / rad2
				w := falloff * falloff
				idx := row + x
				s.h0[idx] = clamp_f32(s.h0[idx] + strength * w, f32(-3.5), f32(3.5))
				s.vort[idx] = clamp_f32(s.vort[idx] + (dx - dy) * f32(0.04) * strength * w,
					f32(-2.0), f32(2.0))
			}
		}
	}
}

@[direct_array_access]
fn wave_substep(handle u32, damping f32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	c2 := f32(0.21)
	mut energy_acc := f32(0.0)
	for y in 1 .. grid_h - 1 {
		row := y * grid_w
		up := row - grid_w
		dn := row + grid_w
		for x in 1 .. grid_w - 1 {
			idx := row + x
			center := s.h0[idx]
			axial := s.h0[idx - 1] + s.h0[idx + 1] + s.h0[up + x] + s.h0[dn + x]
			diag := s.h0[up + x - 1] + s.h0[up + x + 1] + s.h0[dn + x - 1] + s.h0[dn + x + 1]
			lap := axial * f32(0.8) + diag * f32(0.2) - center * f32(4.0)
			next := (f32(2.0) * center - s.h1[idx] + c2 * lap) * damping
			clamped := clamp_f32(next, f32(-3.5), f32(3.5))
			s.h1[idx] = clamped
			s.vort[idx] = s.vort[idx] * f32(0.988) + (axial * f32(0.25) - center) * f32(0.18)
			energy_acc += clamped * clamped
		}
	}
	for i in 0 .. grid_len {
		tmp := s.h0[i]
		s.h0[i] = s.h1[i]
		s.h1[i] = tmp
	}
	for x in 0 .. grid_w {
		s.h0[x] = s.h0[grid_w + x] * f32(0.85)
		s.h0[(grid_h - 1) * grid_w + x] = s.h0[(grid_h - 2) * grid_w + x] * f32(0.85)
	}
	for y in 0 .. grid_h {
		s.h0[y * grid_w] = s.h0[y * grid_w + 1] * f32(0.85)
		s.h0[y * grid_w + grid_w - 1] = s.h0[y * grid_w + grid_w - 2] * f32(0.85)
	}
	s.energy = energy_acc / f32(grid_len)
}

@[direct_array_access]
fn drive_emitters(handle u32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	t := f32(s.tick) * f32(0.11)
	if s.preset == 0 {
		amp := fast_sin(t) * f32(0.14)
		x1 := i32(f32(grid_w) * f32(0.32))
		x2 := i32(f32(grid_w) * f32(0.68))
		cy := grid_h / 2
		s.h0[cy * grid_w + x1] = clamp_f32(s.h0[cy * grid_w + x1] + amp, f32(-3.0), f32(3.0))
		s.h0[cy * grid_w + x2] = clamp_f32(s.h0[cy * grid_w + x2] - amp, f32(-3.0), f32(3.0))
	} else if s.preset == 1 {
		ang := f32(s.tick) * f32(0.045)
		ex := clamp_i32(i32(f32(grid_w) * (f32(0.5) + f32(0.24) * fast_cos(ang))), 2, grid_w - 3)
		ey := clamp_i32(i32(f32(grid_h) * (f32(0.5) + f32(0.24) * fast_sin(ang))), 2, grid_h - 3)
		s.h0[ey * grid_w + ex] = clamp_f32(s.h0[ey * grid_w + ex] + f32(0.32), f32(-3.0), f32(3.0))
	} else {
		amp := fast_sin(t * f32(1.3)) * f32(0.13)
		y1 := grid_h / 3
		y2 := (grid_h * 2) / 3
		x_mid := grid_w / 4
		s.h0[y1 * grid_w + x_mid] = clamp_f32(s.h0[y1 * grid_w + x_mid] + amp, f32(-3.0), f32(3.0))
		s.h0[y2 * grid_w + x_mid] = clamp_f32(s.h0[y2 * grid_w + x_mid] + amp, f32(-3.0), f32(3.0))
	}
}

@[direct_array_access]
fn step_particles(handle u32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	for i in 0 .. num_particles {
		px := s.px[i]
		py := s.py[i]
		ix := clamp_i32(i32(px), 1, grid_w - 2)
		iy := clamp_i32(i32(py), 1, grid_h - 2)
		idx := iy * grid_w + ix
		gx := (s.h0[idx + 1] - s.h0[idx - 1]) * f32(0.5)
		gy := (s.h0[idx + grid_w] - s.h0[idx - grid_w]) * f32(0.5)
		s.pvx[i] = clamp_f32(s.pvx[i] * f32(0.92) + (-gx * f32(0.55) - gy * f32(0.22)), f32(-1.8),
			f32(1.8))
		s.pvy[i] = clamp_f32(s.pvy[i] * f32(0.92) + (-gy * f32(0.55) + gx * f32(0.22)), f32(-1.8),
			f32(1.8))
		mut nx := px + s.pvx[i]
		mut ny := py + s.pvy[i]
		if nx < f32(3.0) {
			nx = f32(3.0)
			s.pvx[i] = -s.pvx[i] * f32(0.6)
		} else if nx > f32(grid_w - 4) {
			nx = f32(grid_w - 4)
			s.pvx[i] = -s.pvx[i] * f32(0.6)
		}
		if ny < f32(3.0) {
			ny = f32(3.0)
			s.pvy[i] = -s.pvy[i] * f32(0.6)
		} else if ny > f32(grid_h - 4) {
			ny = f32(grid_h - 4)
			s.pvy[i] = -s.pvy[i] * f32(0.6)
		}
		s.px[i] = nx
		s.py[i] = ny
	}
}

@[inline]
fn pack_rgba(r i32, g i32, b i32) u32 {
	rr := u32(clamp_i32(r, 0, 255))
	gg := u32(clamp_i32(g, 0, 255))
	bb := u32(clamp_i32(b, 0, 255))
	return u32(0xff000000) | (bb << 16) | (gg << 8) | rr
}

@[direct_array_access]
fn render_frame(handle u32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	for y in 0 .. grid_h {
		row := y * grid_w
		y_up := if y > 0 { (y - 1) * grid_w } else { row }
		y_dn := if y < grid_h - 1 { (y + 1) * grid_w } else { row }
		for x in 0 .. grid_w {
			idx := row + x
			h := s.h0[idx]
			x_l := if x > 0 { x - 1 } else { x }
			x_r := if x < grid_w - 1 { x + 1 } else { x }
			dx := s.h0[row + x_r] - s.h0[row + x_l]
			dy := s.h0[y_dn + x] - s.h0[y_up + x]
			slope := dx * dx + dy * dy
			spec := clamp_f32((dx * f32(-0.6) + dy * f32(-0.8)) * f32(1.4), f32(0.0), f32(1.2))
			if s.viz_mode == 1 {
				abs_h := if h < 0 { -h } else { h }
				pos := if h > 0 { h } else { f32(0.0) }
				neg := if h < 0 { -h } else { f32(0.0) }
				r := i32(f32(11.0) + pos * f32(125.0) + spec * f32(80.0))
				g := i32(f32(16.0) + abs_h * f32(95.0) + slope * f32(45.0) + spec * f32(90.0))
				b := i32(f32(28.0) + neg * f32(145.0) + abs_h * f32(60.0) + spec * f32(110.0))
				s.fb[idx] = pack_rgba(r, g, b)
			} else {
				abs_h := if h < 0 { -h } else { h }
				caustic := clamp_f32(slope * f32(2.6) + spec * f32(0.85), f32(0.0), f32(1.5))
				crest := if h > 0 { h } else { f32(0.0) }
				trough := if h < 0 { -h } else { f32(0.0) }
				r := i32(f32(10.0) + caustic * f32(82.0) + crest * f32(96.0))
				g := i32(f32(16.0) + caustic * f32(128.0) + crest * f32(118.0) + abs_h * f32(28.0))
				b := i32(f32(28.0) + caustic * f32(150.0) + crest * f32(145.0) + trough * f32(72.0))
				s.fb[idx] = pack_rgba(r, g, b)
			}
		}
	}
	for i in 0 .. num_particles {
		cx := clamp_i32(i32(s.px[i]), 1, grid_w - 2)
		cy := clamp_i32(i32(s.py[i]), 1, grid_h - 2)
		cidx := cy * grid_w + cx
		s.fb[cidx] = pack_rgba(224, 244, 255)
		s.fb[cidx - 1] = pack_rgba(140, 198, 250)
		s.fb[cidx + 1] = pack_rgba(140, 198, 250)
		s.fb[cidx - grid_w] = pack_rgba(140, 198, 250)
		s.fb[cidx + grid_w] = pack_rgba(140, 198, 250)
	}
}

@[export: 'sim_step']
pub fn sim_step(handle u32, substeps i32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	steps := clamp_i32(substeps, 1, 4)
	for _ in 0 .. steps {
		s.tick++
		drive_emitters(handle)
		wave_substep(handle, f32(0.992))
		step_particles(handle)
	}
	render_frame(handle)
}

@[export: 'sim_checksum']
@[direct_array_access]
pub fn sim_checksum(handle u32) u32 {
	s := unsafe { &SimState(voidptr(handle)) }
	mut acc := u32(0x811c9dc5)
	mut i := 0
	for i < grid_len {
		acc = (acc ^ s.fb[i]) * u32(16777619)
		i += 17
	}
	return acc
}

fn main() {}
