using System;
using System.Collections.Generic;

namespace Cohors.Formation;

/// <summary>A world point on the movement plane: (x, y) in 2D, (x, z) in 3D.</summary>
public readonly record struct PlanePoint(float X, float Y);

/// <summary>One unit placed in one slot: its ID, the slot index in layout order, and the world target.</summary>
public readonly record struct SlotAssignment(long EntityId, int Slot, PlanePoint Position);

/// <summary>
/// Formation slot assignment (C-11, M3-07): a pure planning step from unit IDs and positions, local
/// slots, an anchor, and a facing to one world target per unit. No engine types, no movement: the
/// caller turns each assignment into one move order for one recipient.
///
/// Determinism: units are ordered by ID (unsigned) after duplicates are dropped, so the result
/// depends on the set of units and their positions, never on the order they were selected in. Ties
/// in distance go to the lower slot index, then to the lower ID.
///
/// Cost: up to <see cref="GreedyLimit"/> units the assignment is greedy by distance over every
/// unit/slot pair, O(n² log n). Above it a sweep keeps the formation's front-to-back and
/// left-to-right order in O(n log n); see <see cref="Assign"/>.
/// </summary>
public static class FormationAssignment
{
	/// <summary>
	/// The largest group assigned greedily by distance. Measured on the 6-vCPU build VM (Debug, M3-07):
	/// 64 units take about 0.3 ms, inside the 5 % "commands, selection, and queues" share of a 60 Hz
	/// tick; 256 take about 6 ms and 1,024 (the hard slot limit) about 110 ms. The sweep takes under
	/// 1 ms for 1,024. See docs/formation.md.
	/// </summary>
	public const int GreedyLimit = 64;

	/// <summary>
	/// On the sweep path, a unit within this distance of a slot counts as standing on it and keeps it
	/// (the greedy path keeps such a unit anyway, because its pair is the closest).
	/// </summary>
	public const float OccupiedTolerance = 0.05f;

	/// <summary>The facing used when the requested one is zero or not finite: local forward, -y.</summary>
	public static readonly PlanePoint DefaultFacing = new(0f, -1f);

	/// <summary>
	/// The world positions of local <paramref name="slots"/> around <paramref name="anchor"/>, turned so
	/// local forward (-y) points along <paramref name="facing"/>. Right is the facing turned 90°
	/// clockwise seen from above: facing (0, -1) keeps the layout as authored.
	/// </summary>
	public static PlanePoint[] PlaceSlots(IReadOnlyList<SlotOffset> slots, PlanePoint anchor, PlanePoint facing)
	{
		var forward = Normalized(facing);
		var right = new PlanePoint(-forward.Y, forward.X);
		var world = new PlanePoint[slots.Count];
		for (var i = 0; i < slots.Count; i++)
		{
			var (x, back) = (slots[i].X, slots[i].Y);
			world[i] = new PlanePoint(
				anchor.X + x * right.X - back * forward.X,
				anchor.Y + x * right.Y - back * forward.Y);
		}
		return world;
	}

	/// <summary>
	/// Assigns units to <paramref name="slots"/> (world positions, in layout order), one unit per slot.
	/// <paramref name="ids"/> and <paramref name="positions"/> are parallel; a repeated ID keeps its first
	/// position. When there are more units than slots, the units left over get no slot. The result is
	/// in slot order.
	///
	/// Up to <see cref="GreedyLimit"/> units: repeatedly take the closest free unit/slot pair. Above it:
	/// units standing on a slot (within <see cref="OccupiedTolerance"/>) keep it; when units outnumber the
	/// remaining slots, the ones nearest to those slots' centre are kept; then units and slots are sorted
	/// front to back along <paramref name="facing"/>, cut into bands of about √n, each band sorted left
	/// to right, and paired in that order.
	/// </summary>
	public static SlotAssignment[] Assign(IReadOnlyList<long> ids, IReadOnlyList<PlanePoint> positions,
		IReadOnlyList<PlanePoint> slots, PlanePoint facing)
	{
		if (ids.Count != positions.Count)
		{
			throw new ArgumentException($"{ids.Count} ids but {positions.Count} positions");
		}
		var units = UniqueById(ids, positions);
		if (units.Count == 0 || slots.Count == 0)
		{
			return Array.Empty<SlotAssignment>();
		}
		var result = units.Count <= GreedyLimit && slots.Count <= (int)SlotMask
			? Greedy(units, slots)
			: Sweep(units, slots, Normalized(facing));
		Array.Sort(result, (a, b) => a.Slot.CompareTo(b.Slot));
		return result;
	}

	// Greedy pair keys: 32 bits of distance, SlotBits of slot, UnitBits of unit.
	private const int UnitBits = 12;
	private const int SlotBits = 20;
	private const ulong UnitMask = (1UL << UnitBits) - 1;
	private const ulong SlotMask = (1UL << SlotBits) - 1;

	private readonly record struct Unit(long Id, PlanePoint Position);

	private static List<Unit> UniqueById(IReadOnlyList<long> ids, IReadOnlyList<PlanePoint> positions)
	{
		var seen = new HashSet<long>();
		var units = new List<Unit>(ids.Count);
		for (var i = 0; i < ids.Count; i++)
		{
			if (seen.Add(ids[i]))
			{
				units.Add(new Unit(ids[i], positions[i]));
			}
		}
		units.Sort((a, b) => ((ulong)a.Id).CompareTo((ulong)b.Id));
		return units;
	}

	private static SlotAssignment[] Greedy(List<Unit> units, IReadOnlyList<PlanePoint> slots)
	{
		// One sortable key per pair: the squared distance's bits (monotonic for non-negative floats),
		// then the slot, then the unit. Units are already in ID order, so the last tie goes to the lower
		// ID. A plain ulong sort is several times faster than sorting tuples with a comparer.
		var pairs = new ulong[units.Count * slots.Count];
		var p = 0;
		for (var u = 0; u < units.Count; u++)
		{
			for (var s = 0; s < slots.Count; s++)
			{
				var distance = (ulong)BitConverter.SingleToUInt32Bits(DistanceSquared(units[u].Position, slots[s]));
				pairs[p++] = distance << 32 | (ulong)s << UnitBits | (ulong)u;
			}
		}
		Array.Sort(pairs);
		var count = Math.Min(units.Count, slots.Count);
		var result = new SlotAssignment[count];
		var unitTaken = new bool[units.Count];
		var slotTaken = new bool[slots.Count];
		var assigned = 0;
		foreach (var key in pairs)
		{
			var slot = (int)((key >> UnitBits) & SlotMask);
			var unit = (int)(key & UnitMask);
			if (unitTaken[unit] || slotTaken[slot])
			{
				continue;
			}
			unitTaken[unit] = slotTaken[slot] = true;
			result[assigned++] = new SlotAssignment(units[unit].Id, slot, slots[slot]);
			if (assigned == count)
			{
				break;
			}
		}
		return result;
	}

	private static SlotAssignment[] Sweep(List<Unit> allUnits, IReadOnlyList<PlanePoint> allSlots, PlanePoint forward)
	{
		var result = new List<SlotAssignment>(Math.Min(allUnits.Count, allSlots.Count));
		// 1. A unit already standing on a slot keeps it, as on the greedy path.
		var (freeUnits, freeSlots) = ReserveOccupied(allUnits, allSlots, result);
		var count = Math.Min(freeUnits.Count, freeSlots.Count);
		if (count == 0)
		{
			return result.ToArray();
		}
		// 2. More units than free slots: keep the units nearest to the free slots' centre, so the
		// farthest units are the ones left out (not the rearmost ones).
		if (freeUnits.Count > count)
		{
			freeUnits = NearestTo(Centroid(freeSlots, allSlots), freeUnits, count, allUnits);
		}
		// 3. Pair the rest front to back, band by band; extra slots stay empty at the back.
		var right = new PlanePoint(-forward.Y, forward.X);
		var unitOrder = BandOrder(freeUnits, allUnits.Count, i => allUnits[i].Position, forward, right);
		var slotOrder = BandOrder(freeSlots, allSlots.Count, i => allSlots[i], forward, right);
		var bandUnits = Banded(unitOrder, count, i => allUnits[i].Position, right);
		var bandSlots = Banded(slotOrder, count, i => allSlots[i], right);
		for (var i = 0; i < count; i++)
		{
			var slot = bandSlots[i];
			result.Add(new SlotAssignment(allUnits[bandUnits[i]].Id, slot, allSlots[slot]));
		}
		return result.ToArray();
	}

	/// <summary>
	/// Assigns every unit within <see cref="OccupiedTolerance"/> of a slot to the nearest such free slot
	/// (units in ID order) and returns the unit and slot indices left free. O(n) with a hash of slot cells.
	/// </summary>
	private static (List<int> Units, List<int> Slots) ReserveOccupied(List<Unit> units, IReadOnlyList<PlanePoint> slots,
		List<SlotAssignment> result)
	{
		// Slots chained per cell: head[cell] is the first slot, next[slot] the following one, -1 ends.
		var head = new Dictionary<long, int>(slots.Count);
		var next = new int[slots.Count];
		for (var s = slots.Count - 1; s >= 0; s--)
		{
			var key = CellKey(Cell(slots[s]));
			next[s] = head.TryGetValue(key, out var first) ? first : -1;
			head[key] = s;
		}
		var slotTaken = new bool[slots.Count];
		var freeUnits = new List<int>(units.Count);
		for (var u = 0; u < units.Count; u++)
		{
			var position = units[u].Position;
			var (cx, cy) = Cell(position);
			// A neighbour cell can only hold a slot within the tolerance when the unit is that close to
			// its edge; most units look up one cell.
			var (fx, fy) = (position.X / CellSize - cx, position.Y / CellSize - cy);
			const float Edge = OccupiedTolerance / CellSize;
			var best = -1;
			var bestDistance = OccupiedTolerance * OccupiedTolerance;
			for (var dx = fx < Edge ? -1L : 0L; dx <= (fx > 1f - Edge ? 1L : 0L); dx++)
			{
				for (var dy = fy < Edge ? -1L : 0L; dy <= (fy > 1f - Edge ? 1L : 0L); dy++)
				{
					if (!head.TryGetValue(CellKey((cx + dx, cy + dy)), out var s))
					{
						continue;
					}
					for (; s >= 0; s = next[s])
					{
						var distance = DistanceSquared(position, slots[s]);
						if (!slotTaken[s] && (distance < bestDistance || (distance == bestDistance && (best < 0 || s < best))))
						{
							best = s;
							bestDistance = distance;
						}
					}
				}
			}
			if (best < 0)
			{
				freeUnits.Add(u);
				continue;
			}
			slotTaken[best] = true;
			result.Add(new SlotAssignment(units[u].Id, best, slots[best]));
		}
		var freeSlots = new List<int>(slots.Count);
		for (var s = 0; s < slots.Count; s++)
		{
			if (!slotTaken[s])
			{
				freeSlots.Add(s);
			}
		}
		return (freeUnits, freeSlots);
	}

	// Distinct cells may share a key; candidates are checked by distance, so that only costs a comparison.
	private static long CellKey((long X, long Y) cell) => cell.X * 73856093L ^ cell.Y * 19349663L;

	// Cells for the occupied-slot lookup; larger than the tolerance so a unit rarely needs a neighbour.
	private const float CellSize = 1f;

	private static (long, long) Cell(PlanePoint p) =>
		((long)MathF.Floor(p.X / CellSize), (long)MathF.Floor(p.Y / CellSize));

	private static PlanePoint Centroid(List<int> indices, IReadOnlyList<PlanePoint> points)
	{
		double x = 0, y = 0;
		foreach (var i in indices)
		{
			x += points[i].X;
			y += points[i].Y;
		}
		return new PlanePoint((float)(x / indices.Count), (float)(y / indices.Count));
	}

	/// <summary>The <paramref name="take"/> units nearest to <paramref name="centre"/>; ties go to the lower index (ID order).</summary>
	private static List<int> NearestTo(PlanePoint centre, List<int> candidates, int take, List<Unit> units)
	{
		var distance = new float[units.Count];
		foreach (var u in candidates)
		{
			distance[u] = DistanceSquared(units[u].Position, centre);
		}
		var sorted = candidates.ToArray();
		Array.Sort(sorted, (a, b) => distance[a] != distance[b] ? distance[a].CompareTo(distance[b]) : a.CompareTo(b));
		return new List<int>(new ArraySegment<int>(sorted, 0, take));
	}

	/// <summary><paramref name="indices"/> ordered front to back (most forward first), then left to right, then index.</summary>
	private static int[] BandOrder(List<int> indices, int total, Func<int, PlanePoint> at, PlanePoint forward, PlanePoint right)
	{
		var order = indices.ToArray();
		var depth = new float[total];
		var side = new float[total];
		foreach (var i in order)
		{
			depth[i] = Dot(at(i), forward);
			side[i] = Dot(at(i), right);
		}
		Array.Sort(order, (a, b) => depth[a] != depth[b] ? depth[b].CompareTo(depth[a])
			: side[a] != side[b] ? side[a].CompareTo(side[b]) : a.CompareTo(b));
		return order;
	}

	/// <summary>The first <paramref name="take"/> indices, in bands of about √take, each band left to right.</summary>
	private static int[] Banded(int[] frontToBack, int take, Func<int, PlanePoint> at, PlanePoint right)
	{
		var band = Math.Max(1, (int)MathF.Ceiling(MathF.Sqrt(take)));
		var result = new int[take];
		Array.Copy(frontToBack, result, take);
		for (var start = 0; start < take; start += band)
		{
			var length = Math.Min(band, take - start);
			Array.Sort(result, start, length, Comparer<int>.Create((a, b) =>
			{
				var sa = Dot(at(a), right);
				var sb = Dot(at(b), right);
				return sa != sb ? sa.CompareTo(sb) : a.CompareTo(b);
			}));
		}
		return result;
	}

	private static PlanePoint Normalized(PlanePoint v)
	{
		var length = MathF.Sqrt(v.X * v.X + v.Y * v.Y);
		return float.IsFinite(length) && length > 1e-6f ? new PlanePoint(v.X / length, v.Y / length) : DefaultFacing;
	}

	private static float Dot(PlanePoint a, PlanePoint b) => a.X * b.X + a.Y * b.Y;

	private static float DistanceSquared(PlanePoint a, PlanePoint b)
	{
		var dx = a.X - b.X;
		var dy = a.Y - b.Y;
		return dx * dx + dy * dy;
	}
}
