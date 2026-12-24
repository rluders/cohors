namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Formation;
using static GdUnit4.Assertions;

/// <summary>M3-07: FormationAssignment, slot placement and unit-to-slot assignment (C-11).</summary>
[TestSuite]
public class FormationAssignmentTest
{
	private const float Tolerance = 1e-4f;
	private static readonly PlanePoint Up = new(0f, -1f);

	private static FormationParameters Wedge(int maxSlots = 64) =>
		new(FormationKind.Wedge, 2f, 1, 0f, FormationAnchor.Front, maxSlots, Array.Empty<SlotOffset>());

	private static PlanePoint[] Place(FormationParameters layout, int count, PlanePoint anchor, PlanePoint facing) =>
		FormationAssignment.PlaceSlots(FormationSlots.Generate(layout, count), anchor, facing);

	private static void AssertPoint(PlanePoint actual, float x, float y)
	{
		AssertThat(actual.X).IsEqualApprox(x, Tolerance);
		AssertThat(actual.Y).IsEqualApprox(y, Tolerance);
	}

	[TestCase]
	public void TheDefaultFacingKeepsTheLayoutAroundTheAnchor()
	{
		var local = FormationSlots.Generate(Wedge(), 5);
		var world = FormationAssignment.PlaceSlots(local, new PlanePoint(10f, 20f), Up);
		for (var i = 0; i < local.Length; i++)
		{
			AssertPoint(world[i], 10f + local[i].X, 20f + local[i].Y);
		}
		// A zero or non-finite facing falls back to the layout's own forward.
		var fallback = FormationAssignment.PlaceSlots(local, new PlanePoint(10f, 20f), new PlanePoint(0f, 0f));
		var nan = FormationAssignment.PlaceSlots(local, new PlanePoint(10f, 20f), new PlanePoint(float.NaN, 1f));
		AssertThat(fallback).IsEqual(world);
		AssertThat(nan).IsEqual(world);
	}

	[TestCase]
	public void TheFormationRotatesWithTheFacing()
	{
		// A wedge tip at the anchor, the first rank behind it. Facing east (+x): behind is -x and the
		// left of the formation is towards -y (up on screen, -Z in 3D).
		var east = Place(Wedge(), 3, new PlanePoint(0f, 0f), new PlanePoint(4f, 0f));
		var step = 2f * MathF.Sqrt(0.5f);
		AssertPoint(east[0], 0f, 0f);
		AssertPoint(east[1], -step, -step);
		AssertPoint(east[2], -step, step);
		// Facing south (+y) turns the layout 180°: the ranks are in front of the anchor on screen.
		var north = Place(Wedge(), 3, new PlanePoint(0f, 0f), Up);
		var south = Place(Wedge(), 3, new PlanePoint(0f, 0f), new PlanePoint(0f, 1f));
		for (var i = 0; i < 3; i++)
		{
			AssertPoint(south[i], -north[i].X, -north[i].Y);
		}
		// Distances between slots do not change with the facing.
		var diagonal = Place(Wedge(), 5, new PlanePoint(3f, -7f), new PlanePoint(1f, 1f));
		var upright = Place(Wedge(), 5, new PlanePoint(3f, -7f), Up);
		for (var i = 0; i < 5; i++)
		{
			for (var j = i + 1; j < 5; j++)
			{
				AssertThat(Distance(diagonal[i], diagonal[j])).IsEqualApprox(Distance(upright[i], upright[j]), Tolerance);
			}
		}
	}

	[TestCase]
	public void EveryUnitGetsItsOwnSlot()
	{
		var slots = Place(Wedge(), 5, new PlanePoint(0f, 0f), Up);
		var ids = new long[] { 11, 12, 13, 14, 15 };
		var positions = ids.Select(id => new PlanePoint(id - 13f, 10f)).ToArray();
		var assigned = FormationAssignment.Assign(ids, positions, slots, Up);
		AssertThat(assigned.Length).IsEqual(5);
		AssertThat(assigned.Select(a => a.EntityId).Distinct().Count()).IsEqual(5);
		AssertThat(assigned.Select(a => a.Slot).ToArray()).IsEqual(new[] { 0, 1, 2, 3, 4 });
		foreach (var a in assigned)
		{
			AssertThat(a.Position).IsEqual(slots[a.Slot]);
		}
	}

	[TestCase]
	public void UnitsAlreadyOnSlotsKeepThem()
	{
		// Occupied slots: a unit standing on a slot takes it, and nobody else is sent there.
		var slots = Place(Wedge(), 5, new PlanePoint(0f, 0f), Up);
		var ids = new long[] { 1, 2, 3, 4, 5 };
		var positions = new[] { slots[3], slots[0], slots[4], slots[1], slots[2] };
		var assigned = FormationAssignment.Assign(ids, positions, slots, Up);
		var bySlot = assigned.ToDictionary(a => a.Slot, a => a.EntityId);
		AssertThat(bySlot[0]).IsEqual(2L);
		AssertThat(bySlot[1]).IsEqual(4L);
		AssertThat(bySlot[2]).IsEqual(5L);
		AssertThat(bySlot[3]).IsEqual(1L);
		AssertThat(bySlot[4]).IsEqual(3L);
		// Two units stacked on one slot: one keeps it, the other goes to a different, free slot.
		var stacked = FormationAssignment.Assign(new long[] { 7, 8 }, new[] { slots[0], slots[0] }, slots.Take(2).ToArray(), Up);
		AssertThat(stacked.Select(a => a.Slot).ToArray()).IsEqual(new[] { 0, 1 });
		AssertThat(stacked[0].EntityId).IsEqual(7L);
	}

	[TestCase]
	public void DuplicateIdsGetOneSlot()
	{
		var slots = Place(Wedge(), 3, new PlanePoint(0f, 0f), Up);
		var ids = new long[] { 5, 6, 5, 7, 6 };
		var positions = new[] { slots[0], slots[1], slots[2], slots[2], new PlanePoint(100f, 100f) };
		var assigned = FormationAssignment.Assign(ids, positions, slots, Up);
		AssertThat(assigned.Length).IsEqual(3);
		AssertThat(assigned.Select(a => a.EntityId).OrderBy(id => id).ToArray()).IsEqual(new long[] { 5, 6, 7 });
		// The first occurrence's position counts: 5 stands on slot 0, 6 on slot 1.
		AssertThat(assigned.Single(a => a.EntityId == 5).Slot).IsEqual(0);
		AssertThat(assigned.Single(a => a.EntityId == 6).Slot).IsEqual(1);
	}

	[TestCase]
	public void ACountMismatchLeavesTheFarthestUnitsWithoutASlot()
	{
		// max_slots 3: five units, three slots. The two units far behind get nothing.
		var layout = Wedge(maxSlots: 3);
		var slots = Place(layout, 5, new PlanePoint(0f, 0f), Up);
		AssertThat(slots.Length).IsEqual(3);
		var ids = new long[] { 1, 2, 3, 4, 5 };
		var positions = new[] { new PlanePoint(0f, 1f), new PlanePoint(0f, 50f), new PlanePoint(1f, 1f), new PlanePoint(0f, 60f), new PlanePoint(-1f, 1f) };
		var assigned = FormationAssignment.Assign(ids, positions, slots, Up);
		AssertThat(assigned.Length).IsEqual(3);
		AssertThat(assigned.Select(a => a.EntityId).OrderBy(id => id).ToArray()).IsEqual(new long[] { 1, 3, 5 });
		// More slots than units: every unit gets one, the extra slots stay empty.
		var few = FormationAssignment.Assign(new long[] { 9 }, new[] { new PlanePoint(0f, 0f) }, slots, Up);
		AssertThat(few.Length).IsEqual(1);
		AssertThat(few[0].Slot).IsEqual(0);
		AssertThat(FormationAssignment.Assign(Array.Empty<long>(), Array.Empty<PlanePoint>(), slots, Up).Length).IsEqual(0);
		AssertThat(FormationAssignment.Assign(new long[] { 1 }, new[] { new PlanePoint(0f, 0f) }, Array.Empty<PlanePoint>(), Up).Length).IsEqual(0);
	}

	[TestCase]
	public void TheResultDependsOnTheSetNotTheSelectionOrder()
	{
		var slots = Place(Wedge(), 7, new PlanePoint(4f, 4f), new PlanePoint(1f, 2f));
		var random = new Random(7);
		var ids = Enumerable.Range(1, 7).Select(i => (long)i * 1000).ToArray();
		// All units on one point: every distance ties, so only the tie-break decides.
		var same = ids.Select(_ => new PlanePoint(0f, 0f)).ToArray();
		var scattered = ids.Select(_ => new PlanePoint(random.Next(-20, 20), random.Next(-20, 20))).ToArray();
		foreach (var positions in new[] { same, scattered })
		{
			var expected = FormationAssignment.Assign(ids, positions, slots, Up);
			for (var attempt = 0; attempt < 5; attempt++)
			{
				var order = Enumerable.Range(0, ids.Length).OrderBy(_ => random.Next()).ToArray();
				var shuffled = FormationAssignment.Assign(order.Select(i => ids[i]).ToArray(), order.Select(i => positions[i]).ToArray(), slots, Up);
				AssertThat(shuffled).IsEqual(expected);
			}
		}
		// Ties go to the lower slot, then the lower ID.
		var tied = FormationAssignment.Assign(ids, same, slots, Up);
		AssertThat(tied.Select(a => a.EntityId).ToArray()).IsEqual(SortedByDistanceThenId(ids, slots));
	}

	[TestCase]
	public void GreedyAssignmentTakesTheClosestPairFirst()
	{
		// Slot 0 at x=0, slot 1 at x=10. A is at 1, B is at 0.5: B is closest to slot 0 and takes it,
		// even though A would travel less overall; greedy is the documented rule.
		var slots = new[] { new PlanePoint(0f, 0f), new PlanePoint(10f, 0f) };
		var assigned = FormationAssignment.Assign(new long[] { 1, 2 }, new[] { new PlanePoint(1f, 0f), new PlanePoint(0.5f, 0f) }, slots, Up);
		AssertThat(assigned[0].EntityId).IsEqual(2L);
		AssertThat(assigned[1].EntityId).IsEqual(1L);
	}

	[TestCase]
	public void LargeGroupsUseTheSweepAndStillFillEverySlot()
	{
		var layout = new FormationParameters(FormationKind.Grid, 2f, 32, 0f, FormationAnchor.Center, 1024, Array.Empty<SlotOffset>());
		var count = 1000;
		AssertThat(count).IsGreater(FormationAssignment.GreedyLimit);
		var facing = new PlanePoint(1f, 1f);
		var slots = Place(layout, count, new PlanePoint(500f, 500f), facing);
		var random = new Random(3);
		var ids = Enumerable.Range(0, count).Select(i => (long)i + 1).ToArray();
		var positions = ids.Select(_ => new PlanePoint(random.Next(0, 200), random.Next(0, 200))).ToArray();
		var assigned = FormationAssignment.Assign(ids, positions, slots, facing);
		AssertThat(assigned.Length).IsEqual(count);
		AssertThat(assigned.Select(a => a.EntityId).Distinct().Count()).IsEqual(count);
		AssertThat(assigned.Select(a => a.Slot).ToArray()).IsEqual(Enumerable.Range(0, count).ToArray());
		// The sweep keeps order: the unit furthest ahead along the facing takes a front-band slot.
		var depth = (Func<PlanePoint, float>)(p => (p.X + p.Y) * MathF.Sqrt(0.5f));
		var leader = ids[Array.IndexOf(positions, positions.OrderByDescending(depth).First())];
		var leaderSlot = slots[assigned.Single(a => a.EntityId == leader).Slot];
		var frontDepth = slots.Max(depth);
		AssertThat(frontDepth - depth(leaderSlot)).IsLessEqual(2f * 2f);
		// Shuffled input, same result.
		var order = Enumerable.Range(0, count).OrderBy(_ => random.Next()).ToArray();
		AssertThat(FormationAssignment.Assign(order.Select(i => ids[i]).ToArray(), order.Select(i => positions[i]).ToArray(), slots, facing)).IsEqual(assigned);
		// More units than slots: the sweep fills every slot once and leaves the rest out.
		var fewer = slots.Take(600).ToArray();
		var overflow = FormationAssignment.Assign(ids, positions, fewer, facing);
		AssertThat(overflow.Length).IsEqual(600);
		AssertThat(overflow.Select(a => a.EntityId).Distinct().Count()).IsEqual(600);
		AssertThat(overflow.Select(a => a.Slot).ToArray()).IsEqual(Enumerable.Range(0, 600).ToArray());
	}

	[TestCase]
	public void AGroupAtTheGreedyLimitIsAssignedGreedily()
	{
		var count = FormationAssignment.GreedyLimit;
		var layout = new FormationParameters(FormationKind.Grid, 2f, 16, 0f, FormationAnchor.Center, 1024, Array.Empty<SlotOffset>());
		var slots = Place(layout, count, new PlanePoint(0f, 0f), Up);
		var random = new Random(5);
		var ids = Enumerable.Range(0, count).Select(i => (long)i + 1).ToArray();
		var positions = ids.Select(_ => new PlanePoint(random.Next(-100, 100), random.Next(-100, 100))).ToArray();
		var assigned = FormationAssignment.Assign(ids, positions, slots, Up);
		AssertThat(assigned.Length).IsEqual(count);
		AssertThat(assigned.Select(a => a.EntityId).Distinct().Count()).IsEqual(count);
		// Timing is a benchmark concern (docs/formation.md, "Cost and the greedy cutoff"), not asserted here.
	}

	[TestCase]
	public void TheSweepKeepsUnitsAlreadyOnSlots()
	{
		// Above the greedy cutoff, one slot at the origin. A stands on it; B is far ahead; the rest behind.
		var count = FormationAssignment.GreedyLimit + 1;
		var slot = new[] { new PlanePoint(0f, 0f) };
		var ids = Enumerable.Range(1, count).Select(i => (long)i).ToArray();
		var positions = ids.Select(id => id switch
		{
			1 => new PlanePoint(0.01f, 0f),
			2 => new PlanePoint(100f, -1f),
			_ => new PlanePoint(0f, 5f + id),
		}).ToArray();
		var assigned = FormationAssignment.Assign(ids, positions, slot, Up);
		AssertThat(assigned.Length).IsEqual(1);
		AssertThat(assigned[0].EntityId).IsEqual(1L);
		// Several occupied slots among many: each occupant keeps its own slot, the others fill the rest.
		var layout = new FormationParameters(FormationKind.Grid, 2f, 10, 0f, FormationAnchor.Center, 1024, Array.Empty<SlotOffset>());
		var grid = Place(layout, 100, new PlanePoint(0f, 0f), Up);
		var crowd = Enumerable.Range(1, 100).Select(i => (long)i).ToArray();
		var spots = crowd.Select(id => id <= 10 ? grid[(int)id * 7 % 100] : new PlanePoint(id, 80f)).ToArray();
		var placed = FormationAssignment.Assign(crowd, spots, grid, Up);
		AssertThat(placed.Length).IsEqual(100);
		AssertThat(placed.Select(a => a.Slot).ToArray()).IsEqual(Enumerable.Range(0, 100).ToArray());
		for (var id = 1; id <= 10; id++)
		{
			AssertThat(placed.Single(a => a.EntityId == id).Slot).IsEqual(id * 7 % 100);
		}
	}

	[TestCase]
	public void TheSweepLeavesOutTheFarthestUnitsNotTheRearmost()
	{
		// One slot at the origin, facing -y. ID 1 is 1 unit behind it; the rest are 100 units ahead.
		var count = FormationAssignment.GreedyLimit + 1;
		var slot = new[] { new PlanePoint(0f, 0f) };
		var ids = Enumerable.Range(1, count).Select(i => (long)i).ToArray();
		var positions = ids.Select(id => id == 1 ? new PlanePoint(0f, 1f) : new PlanePoint(0f, -100f)).ToArray();
		var assigned = FormationAssignment.Assign(ids, positions, slot, Up);
		AssertThat(assigned.Length).IsEqual(1);
		AssertThat(assigned[0].EntityId).IsEqual(1L);
	}

	[TestCase]
	public void MismatchedInputArraysAreRejected()
	{
		AssertThrown(() => FormationAssignment.Assign(new long[] { 1, 2 }, new[] { new PlanePoint(0f, 0f) }, new[] { new PlanePoint(0f, 0f) }, Up))
			.IsInstanceOf<ArgumentException>();
	}

	private static float Distance(PlanePoint a, PlanePoint b) => MathF.Sqrt((a.X - b.X) * (a.X - b.X) + (a.Y - b.Y) * (a.Y - b.Y));

	/// <summary>The expected tie-break when every unit stands on the origin: closest slot first, lowest ID first.</summary>
	private static long[] SortedByDistanceThenId(long[] ids, PlanePoint[] slots)
	{
		var origin = new PlanePoint(0f, 0f);
		var slotOrder = Enumerable.Range(0, slots.Length)
			.OrderBy(s => (slots[s].X - origin.X) * (slots[s].X - origin.X) + (slots[s].Y - origin.Y) * (slots[s].Y - origin.Y))
			.ThenBy(s => s).ToArray();
		var bySlot = new Dictionary<int, long>();
		var sortedIds = ids.OrderBy(id => id).ToArray();
		for (var i = 0; i < slotOrder.Length; i++)
		{
			bySlot[slotOrder[i]] = sortedIds[i];
		}
		return Enumerable.Range(0, slots.Length).Select(s => bySlot[s]).ToArray();
	}
}
