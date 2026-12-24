namespace Cohors.Presentation;

using System;
using Cohors.Core;
using Cohors.Simulation;

/// <summary>
/// Packs one committed snapshot into the raw <c>MultiMesh.buffer</c> layout (C-14 MultiMesh backend, M4-05).
/// One call writes every live entity, interpolated between the previous and current tick by the alpha
/// passed in (never frame time), compacted to the front of the buffer so instances 0..count-1 are exactly
/// the live entities in slot order (no ghosts after a despawn). Pure C#: no Godot types, no SceneTree.
///
/// Layout per instance (floats, Godot MultiMesh buffer order: transform, then color):
///   3D: 12 transform (rows: basis x/y/z + origin) + 4 color = <see cref="Stride3D"/> (16)
///   2D:  8 transform (rows: x/y basis + origin, padded)      + 4 color = <see cref="Stride2D"/> (12)
/// Mapping: simulation (x, y) and height h -> 3D (x, h, y), facing = yaw (rotation.y); 2D (x, y), facing =
/// rotation, height ignored. Height is interpolated with the same alpha as the plane position.
/// Scale is the snapshot radius, so meshes are authored with unit radius. Visual state bit 0
/// (<see cref="HiddenBit"/>) hides an instance with a zero-scale transform.
/// </summary>
public static class MultiMeshBatchWriter
{
	public const int Stride3D = 16;
	public const int Stride2D = 12;
	public const byte HiddenBit = 1;

	/// <summary>Documented ceiling on instances per MultiMesh; entities beyond it are dropped and counted.</summary>
	public const int MaxInstances = 65536;

	/// <summary>Fallback team color when the palette is empty.</summary>
	public static readonly float[] DefaultPalette = { 0f, 0.607f, 0.920f, 1f, 0.920f, 0.350f, 0.100f, 1f };

	/// <summary>Writes the 3D layout. Returns the number of instances written; <paramref name="dropped"/> counts entities that did not fit.</summary>
	public static int Write3D(in SnapshotBuffer.SnapshotView view, float alpha, float[] palette, float[] dst, out int dropped)
		=> Write(view, alpha, palette, dst, true, out dropped);

	/// <summary>Writes the 2D layout. See <see cref="Write3D"/>.</summary>
	public static int Write2D(in SnapshotBuffer.SnapshotView view, float alpha, float[] palette, float[] dst, out int dropped)
		=> Write(view, alpha, palette, dst, false, out dropped);

	private static int Write(in SnapshotBuffer.SnapshotView view, float alpha, float[] palette, float[] dst, bool threeD, out int dropped)
	{
		var stride = threeD ? Stride3D : Stride2D;
		var capacity = Math.Min(dst.Length / stride, MaxInstances);
		if (palette.Length < 4) palette = DefaultPalette;
		var teams = palette.Length / 4;
		alpha = Math.Clamp(alpha, 0f, 1f);
		var ids = view.Ids; var x = view.X; var y = view.Y; var px = view.PrevX; var py = view.PrevY;
		var h = view.Height; var ph = view.PrevHeight;
		var facing = view.Facing; var team = view.Team; var radius = view.Radius; var visual = view.VisualState;
		var n = 0;
		dropped = 0;
		for (var slot = 0; slot < ids.Length; slot++)
		{
			if (ids[slot] == 0) continue;
			if (n >= capacity) { dropped++; continue; }
			var ox = px[slot] + (x[slot] - px[slot]) * alpha;
			var oy = py[slot] + (y[slot] - py[slot]) * alpha;
			var yaw = facing[slot];
			var s = (visual[slot] & HiddenBit) != 0 ? 0f : radius[slot];
			var c = MathF.Cos(yaw) * s; var sn = MathF.Sin(yaw) * s;
			var o = n * stride;
			int colorAt;
			if (threeD)
			{
				dst[o] = c; dst[o + 1] = 0; dst[o + 2] = sn; dst[o + 3] = ox;
				var oh = ph[slot] + (h[slot] - ph[slot]) * alpha;
				dst[o + 4] = 0; dst[o + 5] = s; dst[o + 6] = 0; dst[o + 7] = oh;
				dst[o + 8] = -sn; dst[o + 9] = 0; dst[o + 10] = c; dst[o + 11] = oy;
				colorAt = o + 12;
			}
			else
			{
				dst[o] = c; dst[o + 1] = -sn; dst[o + 2] = 0; dst[o + 3] = ox;
				dst[o + 4] = sn; dst[o + 5] = c; dst[o + 6] = 0; dst[o + 7] = oy;
				colorAt = o + 8;
			}
			var p = (team[slot] % teams) * 4;
			dst[colorAt] = palette[p]; dst[colorAt + 1] = palette[p + 1];
			dst[colorAt + 2] = palette[p + 2]; dst[colorAt + 3] = palette[p + 3];
			n++;
		}
		return n;
	}

	/// <summary>Bytes one instance occupies in the MultiMesh buffer (and again in each staging copy).</summary>
	public static int BytesPerInstance(bool threeD) => (threeD ? Stride3D : Stride2D) * sizeof(float);
}
