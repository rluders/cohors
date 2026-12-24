class_name CameraEdgeScroll
extends RefCounted
## Screen-edge scrolling shared by CameraController2D and the 3D CameraController (#381).
## Every value is in canvas units: the mouse from Viewport.get_mouse_position() and the size from
## Viewport.get_visible_rect(), so a stretch mode or content scale factor does not shift the bands.


## Direction to scroll for a mouse position near the edges of a view of `viewport_size`; zero in the
## middle. `margin` is the band width, clamped to a quarter of the smaller side so tiny windows still
## have a neutral middle. x grows to the right, y grows down.
static func direction(mouse_position: Vector2, viewport_size: Vector2, margin: float) -> Vector2:
	var band := minf(margin, minf(viewport_size.x, viewport_size.y) / 4.0)
	var result := Vector2.ZERO
	if mouse_position.x < band:
		result.x -= 1.0
	elif mouse_position.x > viewport_size.x - band:
		result.x += 1.0
	if mouse_position.y < band:
		result.y -= 1.0
	elif mouse_position.y > viewport_size.y - band:
		result.y += 1.0
	return result
