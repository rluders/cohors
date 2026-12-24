namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Simulation;
using static GdUnit4.Assertions;

/// <summary>
/// M4-06: selection and commands over the world's spatial index and read view. A box query returns the
/// right IDs at 2,000 and 5,000 units, a selection-wide order is one command with every recipient, a stale
/// recipient is rejected without touching the rest of the batch, and the end-to-end path (select 100, order
/// a move, step) moves exactly the selected units.
/// </summary>
[TestSuite]
public class SimulationSelectionTest
{
	// Separation off: the world's neighbour search is brute force until M4-08, and these tests are about
	// selection and commands, not crowd steering.
	private static SimulationWorld NewWorld(uint firstIndex = 0) => new(new SimulationConfig
	{
		Steering = SteeringConfig.Default with { SeparationWeight = 0f },
		FirstIndex = firstIndex,
	});

	/// <summary>A deterministic scatter over a square with side proportional to sqrt(count): about 1 unit per 9 m².</summary>
	private static Vec2[] Scatter(int count)
	{
		var side = MathF.Sqrt(count) * 3f;
		var rng = new Random(1234);
		return Enumerable.Range(0, count)
			.Select(_ => new Vec2((float)rng.NextDouble() * side, (float)rng.NextDouble() * side))
			.ToArray();
	}

	private static HashSet<EntityId> Brute(Vec2[] points, EntityId[] ids, Vec2 min, Vec2 max)
	{
		var set = new HashSet<EntityId>();
		for (var i = 0; i < points.Length; i++)
		{
			if (points[i].X >= min.X && points[i].X <= max.X && points[i].Y >= min.Y && points[i].Y <= max.Y)
			{
				set.Add(ids[i]);
			}
		}
		return set;
	}

	[TestCase(2000)]
	[TestCase(5000)]
	public void BoxQueryReturnsExactlyTheUnitsInsideTheBox(int count)
	{
		var world = NewWorld();
		var points = Scatter(count);
		var ids = world.CreateUnits(points);
		var found = new List<EntityId>();
		var side = MathF.Sqrt(count) * 3f;
		foreach (var (min, max) in new[]
		{
			(new Vec2(0f, 0f), new Vec2(side * 0.2f, side * 0.2f)),
			(new Vec2(side * 0.3f, side * 0.1f), new Vec2(side * 0.6f, side * 0.5f)),
			(new Vec2(-5f, -5f), new Vec2(side + 5f, side + 5f)),
			(new Vec2(side * 2f, side * 2f), new Vec2(side * 3f, side * 3f)),
		})
		{
			var complete = world.QueryRect(min, max, found, out var total);
			var expected = Brute(points, ids, min, max);
			AssertThat(complete).IsTrue();
			AssertThat(total).IsEqual(expected.Count);
			AssertThat(found.ToHashSet().SetEquals(expected)).OverrideFailureMessage($"box {min}..{max} differs from brute force").IsTrue();
		}
	}

	[TestCase]
	public void BoxQueryTracksUnitsAsTheyMove()
	{
		var world = NewWorld();
		var ids = world.CreateUnits(new[] { new Vec2(0f, 0f), new Vec2(100f, 100f) });
		world.SubmitCommands(new[] { SimCommand.Move(ids[0], new Vec2(60f, 0f)) });
		for (var i = 0; i < 90; i++)
		{
			world.Step();
		}
		var found = new List<EntityId>();
		world.QueryRect(new Vec2(-1f, -1f), new Vec2(1f, 1f), found, out _);
		AssertThat(found.Count).IsEqual(0);
		world.TryGetPosition(ids[0], out var position);
		world.QueryRect(position - new Vec2(1f, 1f), position + new Vec2(1f, 1f), found, out _);
		AssertThat(found.Count).IsEqual(1);
		AssertThat(found[0] == ids[0]).IsTrue();
	}

	[TestCase]
	public void AQueryOverTheCapReportsItWasTruncated()
	{
		var world = new SimulationWorld(new SimulationConfig { MaxQueryResults = 10 });
		world.CreateUnits(Scatter(100));
		var found = new List<EntityId>();
		var complete = world.QueryRect(new Vec2(-5f, -5f), new Vec2(100f, 100f), found, out _);
		AssertThat(complete).IsFalse();
		AssertThat(found.Count).IsEqual(10);
	}

	[TestCase]
	public void CircleQueryReturnsTheNearestUnitFirst()
	{
		var world = NewWorld();
		var ids = world.CreateUnits(new[] { new Vec2(10f, 10f), new Vec2(11f, 10f), new Vec2(30f, 30f) });
		var found = new List<EntityId>();
		world.QueryCircle(new Vec2(10.9f, 10f), 3f, 1, found);
		AssertThat(found.Count).IsEqual(1);
		AssertThat(found[0] == ids[1]).IsTrue();
	}

	[TestCase]
	public void ASelectionWideOrderIsOneCommandWithEveryRecipient()
	{
		var world = NewWorld();
		var ids = world.CreateUnits(Scatter(50));
		var recipients = ids.Take(20).ToArray();
		var order = SimCommand.Move(recipients, new Vec2(500f, 500f));
		AssertThat(order.Recipients.Length).IsEqual(20);
		world.SubmitCommands(new[] { order });
		for (var i = 0; i < 30; i++)
		{
			world.Step();
		}
		AssertThat(world.RejectedCommands).IsEqual(0L);
		var moved = 0;
		for (var i = 0; i < ids.Length; i++)
		{
			world.TryGetPosition(ids[i], out var p);
			var wasMoved = (p - Scatter(50)[i]).Length > 0.5f;
			AssertThat(wasMoved).OverrideFailureMessage($"unit {i}").IsEqual(i < 20);
			moved += wasMoved ? 1 : 0;
		}
		AssertThat(moved).IsEqual(20);
	}

	[TestCase]
	public void AStaleRecipientIsRejectedWithoutAffectingTheBatch()
	{
		var world = NewWorld();
		var ids = world.CreateUnits(new[] { new Vec2(0f, 0f), new Vec2(0f, 5f), new Vec2(0f, 10f) });
		var stale = new EntityId(ids[1].Index, ids[1].Generation + 1);
		var order = SimCommand.Move(new[] { ids[0], stale, EntityId.Invalid, ids[2] }, new Vec2(80f, 5f));
		var other = SimCommand.Move(new[] { new EntityId(9_999, 1) }, new Vec2(1f, 1f));
		world.SubmitCommands(new[] { order, other });
		for (var i = 0; i < 30; i++)
		{
			world.Step();
		}
		AssertThat(world.RejectedCommands).IsEqual(3L);
		world.TryGetPosition(ids[0], out var a);
		world.TryGetPosition(ids[1], out var b);
		world.TryGetPosition(ids[2], out var c);
		AssertThat(a.X > 1f).IsTrue();
		AssertThat(c.X > 1f).IsTrue();
		AssertThat(b.X).IsEqual(0f);
	}

	[TestCase]
	public void FirstIndexKeepsSimulatedIdsClearOfRegistryIds()
	{
		var world = NewWorld(0x1000_0000);
		var ids = world.CreateUnits(Scatter(10));
		AssertThat(ids[0].Index).IsEqual(0x1000_0000u);
		AssertThat(world.Contains(ids[9])).IsTrue();
		AssertThat(world.Contains(new EntityId(3, EntityId.FirstGeneration))).IsFalse();
		AssertThat(world.TryGetPosition(new EntityId(3, EntityId.FirstGeneration), out _)).IsFalse();
		var found = new List<EntityId>();
		world.QueryRect(new Vec2(-1000f, -1000f), new Vec2(1000f, 1000f), found, out _);
		AssertThat(found.Count).IsEqual(10);
	}

	[TestCase(2000)]
	[TestCase(5000)]
	public void SelectOneHundredOrderAMoveAndVerifyPositionsAfterNTicks(int count)
	{
		var world = NewWorld();
		var points = Scatter(count);
		var ids = world.CreateUnits(points);
		var side = MathF.Sqrt(count) * 3f;

		// Select: a box over the south-west corner, trimmed to the first 100 hits by ID.
		var found = new List<EntityId>();
		world.QueryRect(new Vec2(0f, 0f), new Vec2(side * 0.5f, side * 0.5f), found, out _);
		var selected = found.OrderBy(id => id.Index).Take(100).ToArray();
		AssertThat(selected.Length).IsEqual(100);

		// Order: one command, one submission, all recipients.
		var target = new Vec2(side + 50f, side + 50f);
		world.SubmitCommands(new[] { SimCommand.Move(selected, target) });
		const int ticks = 60;
		for (var i = 0; i < ticks; i++)
		{
			world.Step();
		}

		var selectedSet = selected.ToHashSet();
		for (var i = 0; i < ids.Length; i++)
		{
			world.TryGetPosition(ids[i], out var p);
			var travelled = (p - points[i]).Length;
			if (selectedSet.Contains(ids[i]))
			{
				AssertThat(travelled > 5f).OverrideFailureMessage($"selected unit {i} moved {travelled}").IsTrue();
				AssertThat((target - p).Length < (target - points[i]).Length).IsTrue();
			}
			else
			{
				AssertThat(travelled).OverrideFailureMessage($"unselected unit {i} moved").IsEqual(0f);
			}
		}
		AssertThat(world.RejectedCommands).IsEqual(0L);
		// The index follows the movement: the selected units are now where the world says.
		world.TryGetPosition(selected[0], out var moved);
		var near = new List<EntityId>();
		world.QueryRect(moved - new Vec2(0.01f, 0.01f), moved + new Vec2(0.01f, 0.01f), near, out _);
		AssertThat(near.Contains(selected[0])).IsTrue();
	}

	[TestCase]
	public void TheQueryCapAppliesToRectangleMembersNotCoveringCircleCandidates()
	{
		var world = new SimulationWorld(new SimulationConfig { MaxQueryResults = 1, Steering = SteeringConfig.Default with { SeparationWeight = 0f } });
		var ids = world.CreateUnits(new[] { new Vec2(0f, 2f), new Vec2(9f, 0f) });
		var found = new List<EntityId>();
		var complete = world.QueryRect(new Vec2(-10f, -1f), new Vec2(10f, 1f), found, out var total);
		AssertThat(complete).IsTrue();
		AssertThat(total).IsEqual(1);
		AssertThat(found.Count).IsEqual(1);
		AssertThat(found[0]).IsEqual(ids[1]);
	}

	[TestCase]
	public void ARectangleHoldingMoreUnitsThanTheCapReturnsTheNearestAndReportsTruncation()
	{
		var world = new SimulationWorld(new SimulationConfig { MaxQueryResults = 2, Steering = SteeringConfig.Default with { SeparationWeight = 0f } });
		var ids = world.CreateUnits(new[] { new Vec2(5f, 0f), new Vec2(1f, 0f), new Vec2(-3f, 0f) });
		var found = new List<EntityId>();
		var complete = world.QueryRect(new Vec2(-10f, -1f), new Vec2(10f, 1f), found, out var total);
		AssertThat(complete).IsFalse();
		AssertThat(total).IsEqual(3);
		AssertThat(found.Count).IsEqual(2);
		AssertThat(found[0]).IsEqual(ids[1]);
	}

	[TestCase]
	public void CreatingUnitsPastTheLastEntityIndexIsRejectedWholesale()
	{
		var world = NewWorld(EntityId.MaxIndex - 1);
		var threw = false;
		try { world.CreateUnits(new[] { new Vec2(0f, 0f), new Vec2(1f, 0f), new Vec2(2f, 0f) }); }
		catch (InvalidOperationException) { threw = true; }
		AssertThat(threw).IsTrue();
		AssertThat(world.UnitCount).IsEqual(0);
		var ok = world.CreateUnits(new[] { new Vec2(0f, 0f), new Vec2(1f, 0f) });
		AssertThat(world.Contains(ok[1])).IsTrue();
		AssertThat(ok[1].Index).IsEqual(EntityId.MaxIndex);
	}
}
