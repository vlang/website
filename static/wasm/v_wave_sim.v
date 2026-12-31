// Pure V freestanding WebAssembly 2D liquid-caustic wave & particle simulation.
// Compile: v -gc none -b wasm -prod -o static/wasm/v_wave_sim.wasm static/wasm/v_wave_sim.v

module main

const grid_w = 192
const grid_h = 120
const grid_len = 23040
const num_particles = 48

pub struct SimState {
pub mut:
	h0        [23040]f32
	h1        [23040]f32
	vort      [23040]f32
	trail     [23040]f32
	fb        [23040]u32
	aces_lut  [512]u32
	rsqrt_lut [256]f32
	px        [48]f32
	py        [48]f32
	pvx       [48]f32
	pvy       [48]f32
	tick      i32
	preset    i32
	viz_mode  i32
	energy    f32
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
fn build_luts(handle u32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	for i in 0 .. 512 {
		x := f32(i) * (f32(3.0) / f32(511.0))
		a := (x * (f32(2.51) * x + f32(0.03))) / (x * (f32(2.43) * x + f32(0.59)) + f32(0.14))
		s.aces_lut[i] = u32(clamp_i32(i32(clamp_f32(a, f32(0.0), f32(1.0)) * f32(255.0)), 0, 255))
	}
	for i in 0 .. 256 {
		g2 := f32(i) * (f32(16.0) / f32(255.0))
		// 3-step Newton-Raphson rsqrt(1 + g2) for zero host math imports
		mut y := f32(1.0) / (f32(1.0) + g2 * f32(0.45))
		if g2 > f32(0.0001) {
			a := f32(1.0) + g2
			y = f32(0.5) * y * (f32(3.0) - a * y * y)
			y = f32(0.5) * y * (f32(3.0) - a * y * y)
			y = f32(0.5) * y * (f32(3.0) - a * y * y)
			y = f32(0.5) * y * (f32(3.0) - a * y * y)
		}
		s.rsqrt_lut[i] = clamp_f32(y, f32(0.1), f32(1.0))
	}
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
		s.trail[i] = f32(0.0)
		s.fb[i] = u32(0xff140803)
	}
	seed_particles(handle)
	if s.preset == 0 {
		sim_ripple(handle, f32(0.32), f32(0.48), f32(2.2), f32(0.072))
		sim_ripple(handle, f32(0.68), f32(0.52), f32(-2.2), f32(0.072))
		sim_ripple(handle, f32(0.50), f32(0.28), f32(1.4), f32(0.056))
	} else if s.preset == 1 {
		for k in 0 .. 6 {
			ang := f32(k) * f32(1.04719755)
			nx := f32(0.5) + f32(0.22) * fast_cos(ang)
			ny := f32(0.5) + f32(0.22) * fast_sin(ang)
			sign := if k % 2 == 0 { f32(1.8) } else { f32(-1.8) }
			sim_ripple(handle, nx, ny, sign, f32(0.058))
		}
	} else {
		sim_ripple(handle, f32(0.26), f32(0.32), f32(2.1), f32(0.064))
		sim_ripple(handle, f32(0.74), f32(0.32), f32(2.1), f32(0.064))
		sim_ripple(handle, f32(0.50), f32(0.70), f32(-2.4), f32(0.072))
	}
	// Pre-warm 30 steps so Frame 0 showcases shimmering concentric caustic interference
	for _ in 0 .. 30 {
		s.tick++
		drive_emitters(handle)
		wave_substep(handle, f32(0.990))
		step_particles(handle)
	}
	s.tick = 0
	render_frame(handle)
}

@[export: 'sim_init']
pub fn sim_init(preset i32) u32 {
	mut s := &SimState{}
	s.viz_mode = 0
	handle := u32(voidptr(s))
	build_luts(handle)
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
	s.viz_mode = clamp_i32(mode, 0, 2)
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
				s.vort[idx] = clamp_f32(s.vort[idx] + (dx - dy) * f32(0.045) * strength * w,
					f32(-2.2), f32(2.2))
			}
		}
	}
}

@[direct_array_access]
fn wave_substep(handle u32, damping f32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	c2 := f32(0.22)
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
			s.vort[idx] = s.vort[idx] * f32(0.986) + (axial * f32(0.25) - center) * f32(0.20)
			s.trail[idx] *= f32(0.84)
			energy_acc += clamped * clamped
		}
	}
	for i in 0 .. grid_len {
		tmp := s.h0[i]
		s.h0[i] = s.h1[i]
		s.h1[i] = tmp
	}
	for x in 0 .. grid_w {
		s.h0[x] = s.h0[grid_w + x] * f32(0.86)
		s.h0[(grid_h - 1) * grid_w + x] = s.h0[(grid_h - 2) * grid_w + x] * f32(0.86)
	}
	for y in 0 .. grid_h {
		s.h0[y * grid_w] = s.h0[y * grid_w + 1] * f32(0.86)
		s.h0[y * grid_w + grid_w - 1] = s.h0[y * grid_w + grid_w - 2] * f32(0.86)
	}
	s.energy = energy_acc / f32(grid_len)
}

@[direct_array_access]
fn drive_emitters(handle u32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	t := f32(s.tick) * f32(0.105)
	if s.preset == 0 {
		amp := fast_sin(t) * f32(0.14)
		x1 := i32(f32(grid_w) * f32(0.32))
		x2 := i32(f32(grid_w) * f32(0.68))
		cy := grid_h / 2
		s.h0[cy * grid_w + x1] = clamp_f32(s.h0[cy * grid_w + x1] + amp, f32(-3.2), f32(3.2))
		s.h0[cy * grid_w + x2] = clamp_f32(s.h0[cy * grid_w + x2] - amp, f32(-3.2), f32(3.2))
	} else if s.preset == 1 {
		ang := f32(s.tick) * f32(0.048)
		ex := clamp_i32(i32(f32(grid_w) * (f32(0.5) + f32(0.24) * fast_cos(ang))), 2, grid_w - 3)
		ey := clamp_i32(i32(f32(grid_h) * (f32(0.5) + f32(0.24) * fast_sin(ang))), 2, grid_h - 3)
		s.h0[ey * grid_w + ex] = clamp_f32(s.h0[ey * grid_w + ex] + f32(0.26), f32(-3.2), f32(3.2))
	} else {
		amp := fast_sin(t * f32(1.25)) * f32(0.13)
		y1 := grid_h / 3
		y2 := (grid_h * 2) / 3
		x_mid := grid_w / 4
		s.h0[y1 * grid_w + x_mid] = clamp_f32(s.h0[y1 * grid_w + x_mid] + amp, f32(-3.2), f32(3.2))
		s.h0[y2 * grid_w + x_mid] = clamp_f32(s.h0[y2 * grid_w + x_mid] + amp, f32(-3.2), f32(3.2))
	}
}

@[direct_array_access]
fn step_particles(handle u32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	for i in 0 .. num_particles {
		px := s.px[i]
		py := s.py[i]
		ix := clamp_i32(i32(px), 2, grid_w - 3)
		iy := clamp_i32(i32(py), 2, grid_h - 3)
		idx := iy * grid_w + ix
		gx := (s.h0[idx + 1] - s.h0[idx - 1]) * f32(0.5)
		gy := (s.h0[idx + grid_w] - s.h0[idx - grid_w]) * f32(0.5)
		s.pvx[i] = clamp_f32(s.pvx[i] * f32(0.92) + (-gx * f32(0.62) - gy * f32(0.26)), f32(-1.8),
			f32(1.8))
		s.pvy[i] = clamp_f32(s.pvy[i] * f32(0.92) + (-gy * f32(0.62) + gx * f32(0.26)), f32(-1.8),
			f32(1.8))
		mut nx := px + s.pvx[i]
		mut ny := py + s.pvy[i]
		if nx < f32(4.0) {
			nx = f32(4.0)
			s.pvx[i] = -s.pvx[i] * f32(0.6)
		} else if nx > f32(grid_w - 5) {
			nx = f32(grid_w - 5)
			s.pvx[i] = -s.pvx[i] * f32(0.6)
		}
		if ny < f32(4.0) {
			ny = f32(4.0)
			s.pvy[i] = -s.pvy[i] * f32(0.6)
		} else if ny > f32(grid_h - 5) {
			ny = f32(grid_h - 5)
			s.pvy[i] = -s.pvy[i] * f32(0.6)
		}
		s.px[i] = nx
		s.py[i] = ny

		// Delicate bioluminescent sub-pixel particle speck (bilinear center + faint cardinal)
		cx := clamp_i32(i32(nx), 2, grid_w - 3)
		cy := clamp_i32(i32(ny), 2, grid_h - 3)
		ci := cy * grid_w + cx
		s.trail[ci] = clamp_f32(s.trail[ci] + f32(0.45), f32(0.0), f32(0.75))
		s.trail[ci - 1] = clamp_f32(s.trail[ci - 1] + f32(0.08), f32(0.0), f32(0.45))
		s.trail[ci + 1] = clamp_f32(s.trail[ci + 1] + f32(0.08), f32(0.0), f32(0.45))
		s.trail[ci - grid_w] = clamp_f32(s.trail[ci - grid_w] + f32(0.08), f32(0.0), f32(0.45))
		s.trail[ci + grid_w] = clamp_f32(s.trail[ci + grid_w] + f32(0.08), f32(0.0), f32(0.45))
	}
}

@[direct_array_access]
fn render_frame(handle u32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	mode := s.viz_mode
	for y in 0 .. grid_h {
		row := y * grid_w
		y_dn := if y < grid_h - 1 { (y + 1) * grid_w } else { row }
		for x in 0 .. grid_w {
			idx := row + x
			h := s.h0[idx]
			x_r := if x < grid_w - 1 { x + 1 } else { x }
			dx := (s.h0[row + x_r] - h) * f32(2.6)
			dy := (s.h0[y_dn + x] - h) * f32(2.6)
			g2 := dx * dx + dy * dy
			mut gi := i32(g2 * f32(15.9375))
			if gi > 255 {
				gi = 255
			}
			inv_n := s.rsqrt_lut[gi]
			nnx := -dx * inv_n
			nny := -dy * inv_n
			nnz := inv_n

			// Key Fresnel specular L1 = normalize(-0.52, -0.68, 0.52)
			d1 := nnx * f32(-0.521) + nny * f32(-0.681) + nnz * f32(0.521)
			mut spec := f32(0.0)
			if d1 > f32(0.0) {
				s2 := d1 * d1
				s4 := s2 * s2
				s8 := s4 * s4
				spec = s8 * s8
			}
			// Secondary cool rim light
			d2 := nnx * f32(0.62) + nny * f32(0.48) + nnz * f32(0.62)
			mut rim := f32(0.0)
			if d2 > f32(0.0) {
				r2 := d2 * d2
				r4 := r2 * r2
				r8 := r4 * r4
				rim = r8 * r8
			}

			caustic := clamp_f32(g2 * f32(0.52), f32(0.0), f32(1.3))
			abs_h := if h < f32(0.0) { -h } else { h }
			crest := if h > f32(0.0) { h } else { f32(0.0) }
			trough := if h < f32(0.0) { -h } else { f32(0.0) }
			tr := s.trail[idx] * f32(0.45)

			mut lr := f32(0.0)
			mut lg := f32(0.0)
			mut lb := f32(0.0)

			if mode == 1 {
				// Aurora Plasma: midnight indigo -> emerald-cyan & violet-magenta arcs -> golden peaks
				lr = f32(0.018) + trough * f32(0.92) + caustic * f32(0.36) + spec * f32(1.42) + tr * f32(0.52)
				lg = f32(0.026) + crest * f32(0.84) + caustic * f32(0.72) + rim * f32(0.62) + spec * f32(1.18) + tr * f32(0.88)
				lb = f32(0.064) + abs_h * f32(0.66) + trough * f32(0.78) + caustic * f32(0.98) + rim * f32(0.95) + spec * f32(1.12) + tr * f32(1.05)
			} else if mode == 2 {
				// Electric Mercury: liquid-chrome waves over obsidian with ice-blue caustics
				metal := caustic * f32(0.68) + abs_h * f32(0.32)
				lr = f32(0.018) + metal * f32(0.84) + spec * f32(1.55) + rim * f32(0.52) + tr * f32(0.72)
				lg = f32(0.024) + metal * f32(0.98) + spec * f32(1.62) + rim * f32(0.70) + tr * f32(0.88)
				lb = f32(0.048) + metal * f32(1.24) + spec * f32(1.72) + rim * f32(0.98) + tr * f32(1.02)
			} else {
				// Abyssal Caustics: deep sapphire-obsidian water -> glowing aqua ridges -> bright Fresnel crests
				lr = f32(0.012) + caustic * f32(0.18) + crest * f32(0.24) + spec * f32(1.38) + rim * f32(0.24) + tr * f32(0.40)
				lg = f32(0.032) + caustic * f32(0.74) + crest * f32(0.66) + spec * f32(1.52) + rim * f32(0.64) + tr * f32(0.86)
				lb = f32(0.082) + caustic * f32(1.24) + crest * f32(1.02) + trough * f32(0.34) + spec * f32(1.68) + rim * f32(0.94) + tr * f32(1.14)
			}

			mut ri := i32(lr * f32(170.33))
			mut gi_c := i32(lg * f32(170.33))
			mut bi := i32(lb * f32(170.33))
			if ri < 0 { ri = 0 } else if ri > 511 { ri = 511 }
			if gi_c < 0 { gi_c = 0 } else if gi_c > 511 { gi_c = 511 }
			if bi < 0 { bi = 0 } else if bi > 511 { bi = 511 }
			s.fb[idx] = u32(0xff000000) | (s.aces_lut[bi] << 16) | (s.aces_lut[gi_c] << 8) | s.aces_lut[ri]
		}
	}
}

@[export: 'sim_step']
pub fn sim_step(handle u32, substeps i32) {
	mut s := unsafe { &SimState(voidptr(handle)) }
	steps := clamp_i32(substeps, 1, 4)
	for _ in 0 .. steps {
		s.tick++
		drive_emitters(handle)
		wave_substep(handle, f32(0.990))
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
