namespace RTSFramework.Tests;

using System;
using GdUnit4;
using RTSFramework.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>M2-07: flow fields over NavigationWorld and their bounded, revision-keyed cache.</summary>
[TestSuite]
public class FlowFieldTest
{
	private static NavigationWorld Grid(int width, int height, int chunk, params (int X, int Y)[] blocked)
	{
		var world = new NavigationWorld(width, height, 1f, chunk);
		foreach (var (x, y) in blocked)
		{
			world.SetBlocked(new CellCoord(x, y), true);
		}
		return world;
	}

	/// <summary>Follows the field from a cell; returns the cells walked, or null if it stalls or loops.</summary>
	private static int? Walk(NavigationWorld world, FlowField field, CellCoord from)
	{
		var cell = from;
		for (var steps = 0; steps <= world.WidthCells * world.HeightCells; steps++)
		{
			if (cell == field.Goal)
			{
				return steps;
			}
			var (dx, dy) = field.DirectionAt(cell);
			if (dx == 0 && dy == 0)
			{
				return null;
			}
			cell = new CellCoord(cell.X + dx, cell.Y + dy);
			if (world.GetCell(cell).Blocked)
			{
				return null;
			}
		}
		return null;
	}

	[TestCase]
	public void SingleGoalFieldLeadsEveryCellToTheGoalAtAStarCost()
	{
		var world = Grid(12, 9, 4);
		var goal = new CellCoord(8, 3);
		var field = FlowField.Build(world, goal, DiagonalPolicy.NoCornerCutting)!;
		AssertThat(field.DirectionCodeAt(goal)).IsEqual(FlowField.AtGoal);
		AssertThat(field.Expanded).IsEqual(12 * 9);
		var pathfinder = new GridPathfinder();
		for (var y = 0; y < 9; y++)
		{
			for (var x = 0; x < 12; x++)
			{
				var cell = new CellCoord(x, y);
				AssertThat(Walk(world, field, cell)).IsNotNull();
				var astar = pathfinder.Find(world, cell, goal, GridSearchAlgorithm.AStar, DiagonalPolicy.NoCornerCutting, 100_000);
				AssertThat(field.CostAt(cell)).IsEqual(astar.Cost);
			}
		}
	}

	[TestCase]
	public void FieldRoutesAroundBlockedCells()
	{
		// A wall at x = 5 from y = 0 to 7; the only way round is y = 8.
		var wall = new (int, int)[8];
		for (var y = 0; y < 8; y++)
		{
			wall[y] = (5, y);
		}
		var world = Grid(10, 9, 4, wall);
		var field = FlowField.Build(world, new CellCoord(8, 1), DiagonalPolicy.Always)!;
		var steps = Walk(world, field, new CellCoord(1, 1));
		AssertThat(steps).IsNotNull();
		AssertThat(steps!.Value).IsGreater(7);
		AssertThat(field.DirectionCodeAt(new CellCoord(5, 3))).IsEqual(FlowField.NoDirection);
		var astar = new GridPathfinder().Find(world, new CellCoord(1, 1), new CellCoord(8, 1), GridSearchAlgorithm.AStar, DiagonalPolicy.Always, 100_000);
		AssertThat(field.CostAt(new CellCoord(1, 1))).IsEqual(astar.Cost);
	}

	[TestCase]
	public void UnreachableCellsHaveNoDirectionAndInvalidGoalsHaveNoField()
	{
		var world = Grid(6, 3, 4, (2, 0), (2, 1), (2, 2));
		var field = FlowField.Build(world, new CellCoord(0, 0), DiagonalPolicy.Always)!;
		AssertThat(field.DirectionCodeAt(new CellCoord(4, 1))).IsEqual(FlowField.NoDirection);
		AssertThat(field.CostAt(new CellCoord(4, 1))).IsEqual(FlowField.Unreachable);
		AssertThat(FlowField.Build(world, new CellCoord(2, 1), DiagonalPolicy.Always)).IsNull();
		AssertThat(FlowField.Build(world, new CellCoord(9, 9), DiagonalPolicy.Always)).IsNull();
	}

	[TestCase]
	public void MultipleGoalsGetTheirOwnFields()
	{
		var world = Grid(16, 16, 8);
		var cache = new FlowFieldCache();
		var a = cache.Get(world, new CellCoord(1, 1), DiagonalPolicy.Never)!;
		var b = cache.Get(world, new CellCoord(14, 14), DiagonalPolicy.Never)!;
		AssertThat(cache.Count).IsEqual(2);
		AssertThat(a.DirectionAt(new CellCoord(5, 1))).IsEqual((-1, 0));
		AssertThat(b.DirectionAt(new CellCoord(10, 14))).IsEqual((1, 0));
		// Same goal, other policy: another field.
		cache.Get(world, new CellCoord(1, 1), DiagonalPolicy.Always);
		AssertThat(cache.Count).IsEqual(3);
	}

	[TestCase]
	public void SecondQueryWithTheSameGoalAndRevisionsHitsTheCache()
	{
		var world = Grid(16, 16, 8);
		var cache = new FlowFieldCache();
		var first = cache.Get(world, new CellCoord(3, 3), DiagonalPolicy.NoCornerCutting);
		var second = cache.Get(world, new CellCoord(3, 3), DiagonalPolicy.NoCornerCutting);
		AssertThat(ReferenceEquals(first, second)).IsTrue();
		AssertThat(cache.Hits).IsEqual(1L);
		AssertThat(cache.Misses).IsEqual(1L);
	}

	[TestCase]
	public void ChangingADependencyChunkInvalidatesButOtherChunksDoNot()
	{
		// 16x4, chunks of 4: chunk 1 (x 4..7) is solid wall, so the goal region is chunk 0 and the
		// build reads chunks 0 and 1 only.
		var wall = new System.Collections.Generic.List<(int, int)>();
		for (var x = 4; x < 8; x++)
		{
			for (var y = 0; y < 4; y++)
			{
				wall.Add((x, y));
			}
		}
		var world = Grid(16, 4, 4, wall.ToArray());
		var cache = new FlowFieldCache();
		var field = cache.Get(world, new CellCoord(1, 1), DiagonalPolicy.Always)!;
		AssertThat(field.Dependencies.Count).IsEqual(2);
		// A change in chunk 3, which the field never read: still a hit.
		world.SetCost(new CellCoord(14, 2), 400);
		AssertThat(ReferenceEquals(cache.Get(world, new CellCoord(1, 1), DiagonalPolicy.Always), field)).IsTrue();
		// A change in the wall chunk (a contributing chunk, though no walkable cell): invalidated.
		world.SetBlocked(new CellCoord(4, 0), false);
		var rebuilt = cache.Get(world, new CellCoord(1, 1), DiagonalPolicy.Always)!;
		AssertThat(ReferenceEquals(rebuilt, field)).IsFalse();
		AssertThat(cache.Invalidations).IsEqual(1L);
		AssertThat(rebuilt.CostAt(new CellCoord(4, 0))).IsNotEqual(FlowField.Unreachable);
	}

	[TestCase]
	public void CacheMemoryIsBounded()
	{
		var world = Grid(32, 32, 8);
		var one = FlowField.Build(world, new CellCoord(0, 0), DiagonalPolicy.Never)!.Bytes;
		var cache = new FlowFieldCache(maxEntries: 10, maxBytes: one * 3 + 1);
		for (var i = 0; i < 6; i++)
		{
			cache.Get(world, new CellCoord(i, i), DiagonalPolicy.Never);
			AssertThat(cache.Bytes).IsLessEqual(cache.MaxBytes);
		}
		AssertThat(cache.Count).IsEqual(3);
		AssertThat(cache.Evictions).IsEqual(3L);
		// Least recently used goes first: (3,3) was evicted, (5,5) is still there.
		var hits = cache.Hits;
		cache.Get(world, new CellCoord(5, 5), DiagonalPolicy.Never);
		AssertThat(cache.Hits).IsEqual(hits + 1);
		var byCount = new FlowFieldCache(maxEntries: 2);
		for (var i = 0; i < 5; i++)
		{
			byCount.Get(world, new CellCoord(i, 0), DiagonalPolicy.Never);
		}
		AssertThat(byCount.Count).IsEqual(2);
		// A field bigger than the whole budget is returned but never cached.
		var tiny = new FlowFieldCache(maxEntries: 4, maxBytes: 16);
		AssertThat(tiny.Get(world, new CellCoord(0, 0), DiagonalPolicy.Never)).IsNotNull();
		AssertThat(tiny.Count).IsEqual(0);
		AssertThrown(() => new FlowFieldCache(0, 10)).IsInstanceOf<ArgumentOutOfRangeException>();
	}
}
