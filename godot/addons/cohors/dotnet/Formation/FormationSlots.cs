using System;
using System.Collections.Generic;

namespace Cohors.Formation;

/// <summary>Formation shape; values match FormationLayout.Kind in GDScript.</summary>
public enum FormationKind
{
	Line = 0,
	Grid = 1,
	Wedge = 2,
	Circle = 3,
	Custom = 4,
}

/// <summary>
/// Where the shape sits on the forward axis relative to the local origin; values match
/// FormationLayout.Anchor. Anchoring never moves slots sideways: built-in shapes are laid out around
/// x = 0 and custom offsets keep their authored x.
/// </summary>
public enum FormationAnchor
{
	/// <summary>The slots' centroid along the forward axis (the ring centre for a circle).</summary>
	Center = 0,
	/// <summary>The front rank: the most forward slots stand on y = 0, the rest behind.</summary>
	Front = 1,
	/// <summary>The back rank: the rearmost slots stand on y = 0, the rest in front.</summary>
	Back = 2,
}

/// <summary>A local slot offset on the movement plane: x is right, y is backwards (forward is -y).</summary>
public readonly record struct SlotOffset(float X, float Y);

/// <summary>Every authored value of a formation layout, in the order FormationLayout exports them.</summary>
public readonly record struct FormationParameters(
	FormationKind Kind,
	float Spacing,
	int Ranks,
	float OrientationDegrees,
	FormationAnchor Anchor,
	int MaxSlots,
	IReadOnlyList<SlotOffset> SlotOffsets);

/// <summary>
/// Formation slot generation (C-11, M3-06): a pure, deterministic function from layout parameters and a
/// unit count to local slot offsets. No engine types, no world positions: callers (M3-07) rotate and
/// translate the offsets around their own anchor.
///
/// Local frame: x is right, forward is -y (2D up on screen; -Z in 3D, where y maps to z). Spacing is
/// the centre-to-centre distance between neighbouring slots. Pipeline: shape, anchor, per-slot offset,
/// orientation. Slot order is stable for a given input (see each shape).
/// </summary>
public static class FormationSlots
{
	/// <summary>The most slots any layout may produce.</summary>
	public const int HardSlotLimit = 1024;

	/// <summary>Two final slots closer than this are reported as coincident.</summary>
	public const float CoincidentEpsilon = 1e-3f;

	private static readonly float Diagonal = MathF.Sqrt(0.5f);

	/// <summary>
	/// Readable messages for every impossible setting; empty when the layout is usable. Never throws.
	/// </summary>
	public static List<string> Validate(in FormationParameters p)
	{
		var warnings = new List<string>();
		if (!Enum.IsDefined(p.Kind))
		{
			warnings.Add($"kind {(int)p.Kind} is not a known layout");
		}
		if (!Enum.IsDefined(p.Anchor))
		{
			warnings.Add($"anchor {(int)p.Anchor} is not a known anchor policy");
		}
		if (p.Kind != FormationKind.Custom && !(float.IsFinite(p.Spacing) && p.Spacing > 0f))
		{
			warnings.Add($"spacing must be a finite value greater than 0 (is {p.Spacing})");
		}
		if (p.Kind == FormationKind.Grid && p.Ranks < 1)
		{
			warnings.Add($"ranks must be at least 1 for a grid (is {p.Ranks})");
		}
		if (!float.IsFinite(p.OrientationDegrees))
		{
			warnings.Add("orientation_degrees must be finite");
		}
		if (p.MaxSlots < 1 || p.MaxSlots > HardSlotLimit)
		{
			warnings.Add($"max_slots must be between 1 and {HardSlotLimit} (is {p.MaxSlots})");
		}
		var offsets = p.SlotOffsets ?? Array.Empty<SlotOffset>();
		if (offsets.Count > Math.Clamp(p.MaxSlots, 1, HardSlotLimit))
		{
			warnings.Add($"slot_offsets has {offsets.Count} entries, more than max_slots ({p.MaxSlots})");
		}
		for (var i = 0; i < offsets.Count; i++)
		{
			if (!float.IsFinite(offsets[i].X) || !float.IsFinite(offsets[i].Y))
			{
				warnings.Add($"slot_offsets[{i}] is not finite");
			}
		}
		if (p.Kind == FormationKind.Custom && offsets.Count == 0)
		{
			warnings.Add("a custom layout needs at least one entry in slot_offsets");
		}
		if (warnings.Count == 0)
		{
			var slots = Generate(p, SlotCapacity(p));
			for (var i = 0; i < slots.Length; i++)
			{
				for (var j = i + 1; j < slots.Length; j++)
				{
					var dx = slots[i].X - slots[j].X;
					var dy = slots[i].Y - slots[j].Y;
					if (dx * dx + dy * dy < CoincidentEpsilon * CoincidentEpsilon)
					{
						warnings.Add($"slots {i} and {j} overlap");
					}
				}
			}
		}
		return warnings;
	}

	/// <summary>
	/// How many slots <see cref="Generate"/> returns for a requested unit count: the count clamped to
	/// max_slots (and, for a custom layout, to the number of authored offsets). 0 for invalid input.
	/// </summary>
	public static int SlotCount(in FormationParameters p, int requested)
	{
		if (requested <= 0)
		{
			return 0;
		}
		return Math.Min(requested, SlotCapacity(p));
	}

	/// <summary>The most slots this layout produces, whatever the requested count.</summary>
	public static int SlotCapacity(in FormationParameters p)
	{
		var capacity = Math.Clamp(p.MaxSlots, 0, HardSlotLimit);
		if (p.Kind == FormationKind.Custom)
		{
			capacity = Math.Min(capacity, p.SlotOffsets?.Count ?? 0);
		}
		return capacity;
	}

	/// <summary>
	/// The local slot offsets for <paramref name="requested"/> units, in stable slot order. Returns an
	/// empty array when the parameters are invalid (see <see cref="Validate"/>); never throws.
	/// </summary>
	public static SlotOffset[] Generate(in FormationParameters p, int requested)
	{
		if (!IsGeneratable(p))
		{
			return Array.Empty<SlotOffset>();
		}
		var count = SlotCount(p, requested);
		if (count == 0)
		{
			return Array.Empty<SlotOffset>();
		}
		var slots = p.Kind switch
		{
			FormationKind.Line => Line(count, p.Spacing),
			FormationKind.Grid => Grid(count, p.Spacing, p.Ranks),
			FormationKind.Wedge => Wedge(count, p.Spacing),
			FormationKind.Circle => Circle(count, p.Spacing),
			_ => Custom(count, p.SlotOffsets),
		};
		ApplyAnchor(slots, p.Anchor);
		if (p.Kind != FormationKind.Custom && p.SlotOffsets is { } extra)
		{
			for (var i = 0; i < slots.Length && i < extra.Count; i++)
			{
				slots[i] = new SlotOffset(slots[i].X + extra[i].X, slots[i].Y + extra[i].Y);
			}
		}
		Rotate(slots, p.OrientationDegrees);
		return slots;
	}

	private static bool IsGeneratable(in FormationParameters p)
	{
		if (!Enum.IsDefined(p.Kind) || !Enum.IsDefined(p.Anchor) || !float.IsFinite(p.OrientationDegrees))
		{
			return false;
		}
		if (p.Kind != FormationKind.Custom && !(float.IsFinite(p.Spacing) && p.Spacing > 0f))
		{
			return false;
		}
		if (p.Kind == FormationKind.Grid && p.Ranks < 1)
		{
			return false;
		}
		if (p.SlotOffsets is { } offsets)
		{
			for (var i = 0; i < offsets.Count; i++)
			{
				if (!float.IsFinite(offsets[i].X) || !float.IsFinite(offsets[i].Y))
				{
					return false;
				}
			}
		}
		return true;
	}

	/// <summary>One rank, left to right, centred on x = 0.</summary>
	private static SlotOffset[] Line(int count, float spacing)
	{
		var slots = new SlotOffset[count];
		for (var i = 0; i < count; i++)
		{
			slots[i] = new SlotOffset((i - (count - 1) * 0.5f) * spacing, 0f);
		}
		return slots;
	}

	/// <summary>
	/// min(<paramref name="ranks"/>, count) rows. Units spread evenly over the rows: each holds
	/// count / rows units and the front count % rows rows hold one more, so every authored rank is used
	/// once there are enough units. Filled front rank first, each rank left to right and centred.
	/// </summary>
	private static SlotOffset[] Grid(int count, float spacing, int ranks)
	{
		var rows = Math.Min(ranks, count);
		var perRow = count / rows;
		var longer = count % rows;
		var slots = new SlotOffset[count];
		var i = 0;
		for (var rank = 0; rank < rows; rank++)
		{
			var inRank = perRow + (rank < longer ? 1 : 0);
			for (var column = 0; column < inRank; column++)
			{
				slots[i++] = new SlotOffset((column - (inRank - 1) * 0.5f) * spacing, rank * spacing);
			}
		}
		return slots;
	}

	/// <summary>
	/// A chevron: slot 0 is the tip, then rank r holds a left and a right slot (left first), each one
	/// diagonal step of <paramref name="spacing"/> behind and outside the previous rank's slot. An even
	/// count leaves the last rank with only its left slot.
	/// </summary>
	private static SlotOffset[] Wedge(int count, float spacing)
	{
		var step = spacing * Diagonal;
		var slots = new SlotOffset[count];
		slots[0] = new SlotOffset(0f, 0f);
		for (var i = 1; i < count; i++)
		{
			var rank = (i + 1) / 2;
			var side = i % 2 == 1 ? -1f : 1f;
			slots[i] = new SlotOffset(side * rank * step, rank * step);
		}
		return slots;
	}

	/// <summary>
	/// A ring whose neighbouring slots are <paramref name="spacing"/> apart (chord length); slot 0 is at
	/// the front and the rest follow clockwise seen from above. One unit stands on the centre.
	/// </summary>
	private static SlotOffset[] Circle(int count, float spacing)
	{
		var slots = new SlotOffset[count];
		if (count == 1)
		{
			slots[0] = new SlotOffset(0f, 0f);
			return slots;
		}
		var radius = spacing / (2.0 * Math.Sin(Math.PI / count));
		for (var i = 0; i < count; i++)
		{
			var angle = 2.0 * Math.PI * i / count;
			slots[i] = new SlotOffset((float)(radius * Math.Sin(angle)), (float)(-radius * Math.Cos(angle)));
		}
		return slots;
	}

	private static SlotOffset[] Custom(int count, IReadOnlyList<SlotOffset> offsets)
	{
		var slots = new SlotOffset[count];
		for (var i = 0; i < count; i++)
		{
			slots[i] = offsets[i];
		}
		return slots;
	}

	/// <summary>Shifts the slots along the forward axis only; x stays as generated or authored.</summary>
	private static void ApplyAnchor(SlotOffset[] slots, FormationAnchor anchor)
	{
		double sumY = 0.0;
		float minY = float.MaxValue, maxY = float.MinValue;
		foreach (var s in slots)
		{
			sumY += s.Y;
			minY = MathF.Min(minY, s.Y);
			maxY = MathF.Max(maxY, s.Y);
		}
		var shiftY = anchor switch
		{
			FormationAnchor.Front => minY,
			FormationAnchor.Back => maxY,
			_ => (float)(sumY / slots.Length),
		};
		for (var i = 0; i < slots.Length; i++)
		{
			slots[i] = new SlotOffset(Clean(slots[i].X), Clean(slots[i].Y - shiftY));
		}
	}

	/// <summary>Rotates clockwise seen from above (Godot's Vector2.Rotated on the 2D plane).</summary>
	private static void Rotate(SlotOffset[] slots, float degrees)
	{
		if (degrees == 0f)
		{
			return;
		}
		var radians = degrees * Math.PI / 180.0;
		var cos = Math.Cos(radians);
		var sin = Math.Sin(radians);
		for (var i = 0; i < slots.Length; i++)
		{
			var (x, y) = (slots[i].X, slots[i].Y);
			slots[i] = new SlotOffset(Clean((float)(x * cos - y * sin)), Clean((float)(x * sin + y * cos)));
		}
	}

	/// <summary>Turns -0 and float noise around 0 into 0, so symmetric shapes compare exactly.</summary>
	private static float Clean(float value) => MathF.Abs(value) < 1e-6f ? 0f : value;
}
