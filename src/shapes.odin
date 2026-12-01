package main

import clay "../vendor/clay"
import "core:math"
import sdl "vendor:sdl3"

// Round clip bounds outward so fractional edges do not leave a one-pixel gap.
pixel_bounds :: proc(rect: sdl.FRect) -> sdl.Rect {
	x, y := i32(math.floor(rect.x)), i32(math.floor(rect.y))
	return {x, y, i32(math.ceil(rect.x + rect.w)) - x, i32(math.ceil(rect.y + rect.h)) - y}
}

// Draw only the bottom strip of the same rounded shape used for the cover.
rounded_progress :: proc(
	renderer: ^sdl.Renderer,
	rect: sdl.FRect,
	corners: clay.CornerRadius,
	percent: f32,
	clip: sdl.Rect,
) -> bool {
	saved_clip := clip
	defer _ = sdl.SetRenderClipRect(renderer, &saved_clip)
	strip := pixel_bounds({rect.x, rect.y + rect.h - scaled(4), rect.w, scaled(4)})
	completed := i32(f32(strip.w) * percent / 100)
	for color, i in ([2]clay.Color{COLOR_TRACK, COLOR_ACCENT}) {
		part := strip
		if i == 0 {
			part.x += completed
			part.w -= completed
		} else {part.w = completed}
		visible: sdl.Rect
		if !sdl.GetRectIntersection(clip, part, &visible) {continue}
		if !sdl.SetRenderClipRect(renderer, &visible) ||
		   !rounded_shape(renderer, rect, corners, color) {return false}
	}
	return true
}

// SDL geometry has no edge antialiasing. A one-pixel alpha fringe smooths
// rounded fills and images without masks, render targets, or another renderer.
// A wider fringe gives popup shadows the same fade without a blur texture.
overlay_surface: ^sdl.Surface

// Exact sub-pixel SDF rounded-rect/circle rasterizer for SDL's software renderer.
// SDL's SW_QueueGeometry truncates float vertices to integers and allocates a temp
// surface per blended triangle, making small circles jagged and slow on CPU.
@(private = "file")
rounded_shape_sw :: proc(
	renderer: ^sdl.Renderer,
	surface: ^sdl.Surface,
	rect: sdl.FRect,
	corners: clay.CornerRadius,
	color: clay.Color,
	edge_width: f32,
) -> bool {
	if !sdl.FlushRenderer(renderer) {return false}
	pad := i32(math.ceil(max(edge_width, 1) * 0.5)) + 1
	x0 := max(i32(0), i32(math.floor(rect.x)) - pad)
	y0 := max(i32(0), i32(math.floor(rect.y)) - pad)
	x1 := min(surface.w, i32(math.ceil(rect.x + rect.w)) + pad)
	y1 := min(surface.h, i32(math.ceil(rect.y + rect.h)) + pad)
	if sdl.RenderClipEnabled(renderer) {
		clip: sdl.Rect
		if sdl.GetRenderClipRect(renderer, &clip) {
			x0 = max(x0, clip.x)
			y0 = max(y0, clip.y)
			x1 = min(x1, clip.x + clip.w)
			y1 = min(y1, clip.y + clip.h)
		}
	}
	if x0 >= x1 || y0 >= y1 {return true}

	cx := rect.x + rect.w * 0.5
	cy := rect.y + rect.h * 0.5
	hx := rect.w * 0.5
	hy := rect.h * 0.5
	max_r := min(hx, hy)
	inv_edge := 1.0 / max(edge_width, 1.0)
	sr, sg, sb := color[0], color[1], color[2]
	base_a := color[3] / 255.0
	sr_u8, sg_u8, sb_u8 := u8(clamp(sr, 0, 255)), u8(clamp(sg, 0, 255)), u8(clamp(sb, 0, 255))
	pixels := ([^]u8)(surface.pixels)
	pitch := int(surface.pitch)

	for py in y0 ..< y1 {
		dy := (f32(py) + 0.5) - cy
		row := pixels[int(py) * pitch:]
		for px in x0 ..< x1 {
			dx := (f32(px) + 0.5) - cx
			raw_r: f32
			if dy < 0 {
				raw_r = dx < 0 ? corners.topLeft : corners.topRight
			} else {
				raw_r = dx < 0 ? corners.bottomLeft : corners.bottomRight
			}
			r := clamp(raw_r, 0, max_r)
			qx := abs(dx) - (hx - r)
			qy := abs(dy) - (hy - r)
			d: f32
			if qx > 0 && qy > 0 {
				d = math.sqrt(qx * qx + qy * qy) - r
			} else {
				d = max(qx, qy) - r
			}
			cov := clamp(0.5 - d * inv_edge, 0, 1)
			if cov <= 0 {continue}
			sa := base_a * cov
			off := int(px) * 4
			if sa >= 0.998 {
				row[off + 0] = sb_u8
				row[off + 1] = sg_u8
				row[off + 2] = sr_u8
				row[off + 3] = 255
			} else {
				da := f32(row[off + 3]) / 255.0
				if da <= 0 {
					row[off + 0] = sb_u8
					row[off + 1] = sg_u8
					row[off + 2] = sr_u8
					row[off + 3] = u8(clamp(math.round(sa * 255.0), 0, 255))
				} else {
					inv_sa := 1.0 - sa
					out_a := sa + da * inv_sa
					if out_a > 0 {
						inv_oa := 1.0 / out_a
						w_dst := da * inv_sa
						row[off + 0] = u8(
							clamp(
								math.round((sb * sa + f32(row[off + 0]) * w_dst) * inv_oa),
								0,
								255,
							),
						)
						row[off + 1] = u8(
							clamp(
								math.round((sg * sa + f32(row[off + 1]) * w_dst) * inv_oa),
								0,
								255,
							),
						)
						row[off + 2] = u8(
							clamp(
								math.round((sr * sa + f32(row[off + 2]) * w_dst) * inv_oa),
								0,
								255,
							),
						)
						row[off + 3] = u8(clamp(math.round(out_a * 255.0), 0, 255))
					}
				}
			}
		}
	}
	return true
}

@(private = "file")
ROUNDED_SEGMENTS :: 12
@(private = "file")
ROUNDED_POINTS :: 4 * (ROUNDED_SEGMENTS + 1)
@(private = "file")
rounded_normals: [ROUNDED_POINTS][2]f32
@(private = "file")
rounded_indices: [ROUNDED_POINTS * 9]i32

@(init, private = "file")
init_rounded_tables :: proc "contextless" () {
	for corner in 0 ..< 4 {
		for step in 0 ..= ROUNDED_SEGMENTS {
			angle := (f32(corner + 2) + f32(step) / ROUNDED_SEGMENTS) * math.PI / 2
			index := corner * (ROUNDED_SEGMENTS + 1) + step
			rounded_normals[index] = {math.cos(angle), math.sin(angle)}
			a, b := i32(index + 1), i32((index + 1) % ROUNDED_POINTS + 1)
			oa, ob := a + ROUNDED_POINTS, b + ROUNDED_POINTS
			triangles := [9]i32{0, a, b, a, oa, ob, a, ob, b}
			copy(rounded_indices[index * 9:][:9], triangles[:])
		}
	}
}

rounded_shape :: proc(
	renderer: ^sdl.Renderer,
	rect: sdl.FRect,
	corners: clay.CornerRadius,
	color: clay.Color,
	texture: ^sdl.Texture = nil,
	uv: sdl.FRect = {0, 0, 1, 1},
	edge_width: f32 = 1,
) -> bool {
	if rect.w <= 0 || rect.h <= 0 {return true}
	if overlay_surface != nil && texture == nil {
		return rounded_shape_sw(renderer, overlay_surface, rect, corners, color, edge_width)
	}
	vertices: [ROUNDED_POINTS * 2 + 1]sdl.Vertex
	tint := sdl.FColor{color[0] / 255, color[1] / 255, color[2] / 255, color[3] / 255}
	clear := tint
	clear.a = 0
	vertices[0] = {
		{rect.x + rect.w / 2, rect.y + rect.h / 2},
		tint,
		{uv.x + uv.w / 2, uv.y + uv.h / 2},
	}
	radii := [4]f32{corners.topLeft, corners.topRight, corners.bottomRight, corners.bottomLeft}
	for raw_radius, corner in radii {
		radius := clamp(raw_radius, 0, min(rect.w, rect.h) / 2)
		cx := corner == 0 || corner == 3 ? rect.x + radius : rect.x + rect.w - radius
		cy := corner < 2 ? rect.y + radius : rect.y + rect.h - radius
		for step in 0 ..= ROUNDED_SEGMENTS {
			index := corner * (ROUNDED_SEGMENTS + 1) + step
			normal := rounded_normals[index]
			for edge in 0 ..< 2 {
				r := max(0, radius + (edge == 0 ? -0.5 : 0.5) * edge_width)
				x, y := cx + normal[0] * r, cy + normal[1] * r
				vertices[1 + index + edge * ROUNDED_POINTS] = {
					{x, y},
					edge == 0 ? tint : clear,
					{
						uv.x + clamp((x - rect.x) / rect.w, 0, 1) * uv.w,
						uv.y + clamp((y - rect.y) / rect.h, 0, 1) * uv.h,
					},
				}
			}
		}
	}
	return sdl.RenderGeometry(
		renderer,
		texture,
		raw_data(vertices[:]),
		len(vertices),
		raw_data(rounded_indices[:]),
		len(rounded_indices),
	)
}
