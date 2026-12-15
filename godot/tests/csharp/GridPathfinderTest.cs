namespace RTSFramework.Tests;

using System;
using System.Linq;
using GdUnit4;
using RTSFramework.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>M2-06: A* and Dijkstra over NavigationWorld on hand-built grids.</summary>
[TestSuite]
public class GridPathfinderTest
{
	/// <summary>Rows top to bottom (y = 0 first): '.' normal, '#' blocked, '1'..'9' cost x100, 'h' cost 50.</summary>
	private static NavigationWorld Grid(params string[] rows)
	{
		var world = new NavigationWorld(rows[0].Length, rows.Length, 1f, 4);
		for (var y = 0; y < rows.Length; y++)
		{
			for (var x = 0; x < rows[y].Length; x++)
			{
				var c = rows[y][x];
				var cell = new CellCoord(x, y);
				if (c == '#')
				{
					world.SetBlocked(cell, true);
				}
				else if (c == 'h')
				{
					world.SetCost(cell, 50);
				}
				else if (char.IsDigit(c))
				{
					world.SetCost(cell, (ushort)((c - '0') * 100));
				}
			}
		}
		return world;
	}

	private static GridPathResult Find(NavigationWorld world, (int, int) from, (int, int) to,
		GridSearchAlgorithm algorithm = GridSearchAlgorithm.AStar, DiagonalPolicy diagonals = DiagonalPolicy.NoCornerCutting, int budget = 100_000) =>
		new GridPathfinder().Find(world, new CellCoord(from.Item1, from.Item2), new CellCoord(to.Item1, to.Item2), algorithm, diagonals, budget);

	private static bool Adjacent(CellCoord a, CellCoord b) => Math.Max(Math.Abs(a.X - b.X), Math.Abs(a.Y - b.Y)) == 1;

	[TestCase]
	public void StraightLine()
	{
		var result = Find(Grid("........"), (0, 0), (7, 0));
		AssertThat(result.Status).IsEqual(GridPathStatus.Found);
		AssertThat(result.Cells.Length).IsEqual(8);
		AssertThat(result.Cells.Select(c => c.X).ToArray()).IsEqual(Enumerable.Range(0, 8).ToArray());
		AssertThat(result.Cost).IsEqual(7L * 100 * GridPathfinder.CardinalStep);
		// A* on an open line expands only the cells along it.
		AssertThat(result.Expanded).IsEqual(7);
	}

	[TestCase]
	public void ObstacleDetour()
	{
		var world = Grid(
			".......",
			"...#...",
			"...#...",
			"...#...",
			".......");
		var result = Find(world, (1, 2), (5, 2));
		AssertThat(result.Found).IsTrue();
		AssertThat(result.Cells.Any(c => world.GetCell(c).Blocked)).IsFalse();
		for (var i = 1; i < result.Cells.Length; i++)
		{
			AssertThat(Adjacent(result.Cells[i - 1], result.Cells[i])).IsTrue();
		}
		AssertThat(result.Cells[0]).IsEqual(new CellCoord(1, 2));
		AssertThat(result.Cells[^1]).IsEqual(new CellCoord(5, 2));
	}

	[TestCase]
	public void CheaperTerrainIsPreferred()
	{
		// The direct row costs 9 per cell; the detour row above is normal.
		var world = Grid(
			".......",
			".99999.");
		var result = Find(world, (0, 1), (6, 1), diagonals: DiagonalPolicy.Never);
		AssertThat(result.Found).IsTrue();
		AssertThat(result.Cells.Count(c => c.Y == 0)).IsEqual(7);
		AssertThat(result.Cost).IsEqual(8L * 100 * GridPathfinder.CardinalStep);
	}

	[TestCase]
	public void UnreachableTargetFailsWithinTheBudget()
	{
		var world = Grid(
			"......",
			"....##",
			"....#.");
		var result = Find(world, (0, 0), (5, 2), budget: 1000);
		AssertThat(result.Status).IsEqual(GridPathStatus.Unreachable);
		AssertThat(result.Cells).IsEmpty();
		AssertThat(result.Expanded).IsLessEqual(1000);
		// Every reachable cell is expanded once: 18 cells minus 3 blocked minus the island.
		AssertThat(result.Expanded).IsEqual(14);
		var small = Find(Grid(new string('.', 50)), (0, 0), (49, 0), budget: 10);
		AssertThat(small.Status).IsEqual(GridPathStatus.BudgetExceeded);
		AssertThat(small.Expanded).IsEqual(10);
	}

	[TestCase]
	public void InvalidEndpoints()
	{
		var world = Grid("..#");
		AssertThat(Find(world, (0, 0), (2, 0)).Status).IsEqual(GridPathStatus.InvalidEndpoint);
		AssertThat(Find(world, (-1, 0), (1, 0)).Status).IsEqual(GridPathStatus.InvalidEndpoint);
		AssertThat(Find(world, (0, 0), (5, 0)).Status).IsEqual(GridPathStatus.InvalidEndpoint);
		// A blocked start is allowed: the unit steps out of it.
		var blockedStart = Grid("#..");
		AssertThat(Find(blockedStart, (0, 0), (2, 0)).Found).IsTrue();
	}

	[TestCase]
	public void DiagonalCornerCuttingFollowsThePolicy()
	{
		// (0,0) to (1,1) squeezes between two blocked corners.
		var world = Grid(
			".#.",
			"#..",
			"...");
		var noCut = Find(world, (0, 0), (1, 1), diagonals: DiagonalPolicy.NoCornerCutting);
		AssertThat(noCut.Status).IsEqual(GridPathStatus.Unreachable);
		var cut = Find(world, (0, 0), (1, 1), diagonals: DiagonalPolicy.Always);
		AssertThat(cut.Found).IsTrue();
		AssertThat(cut.Cells.Length).IsEqual(2);
		var never = Find(Grid("...", "...", "..."), (0, 0), (2, 2), diagonals: DiagonalPolicy.Never);
		AssertThat(never.Cells.Length).IsEqual(5);
		var always = Find(Grid("...", "...", "..."), (0, 0), (2, 2), diagonals: DiagonalPolicy.Always);
		AssertThat(always.Cells.Length).IsEqual(3);
		AssertThat(always.Cost).IsEqual(2L * 100 * GridPathfinder.DiagonalStep);
	}

	[TestCase]
	public void AStarAndDijkstraAgreeOnCostAndAStarExpandsNoMore()
	{
		var random = new Random(1234);
		foreach (var diagonals in new[] { DiagonalPolicy.Never, DiagonalPolicy.NoCornerCutting, DiagonalPolicy.Always })
		{
			for (var trial = 0; trial < 40; trial++)
			{
				var world = new NavigationWorld(24, 24, 1f, 8);
				for (var i = 0; i < 24 * 24; i++)
				{
					var cell = new CellCoord(i % 24, i / 24);
					var roll = random.Next(10);
					if (roll < 2)
					{
						world.SetBlocked(cell, true);
					}
					else if (roll < 4)
					{
						// Includes costs below 1 (50) to exercise the scaled heuristic.
						world.SetCost(cell, (ushort)(random.Next(2) == 0 ? 50 : random.Next(150, 600)));
					}
				}
				var from = new CellCoord(random.Next(24), random.Next(24));
				var to = new CellCoord(random.Next(24), random.Next(24));
				world.SetBlocked(to, false);
				var pathfinder = new GridPathfinder();
				var astar = pathfinder.Find(world, from, to, GridSearchAlgorithm.AStar, diagonals, 100_000);
				var dijkstra = pathfinder.Find(world, from, to, GridSearchAlgorithm.Dijkstra, diagonals, 100_000);
				AssertThat(astar.Status).IsEqual(dijkstra.Status);
				AssertThat(astar.Cost).IsEqual(dijkstra.Cost);
				AssertThat(astar.Expanded).IsLessEqual(dijkstra.Expanded);
			}
		}
	}

	[TestCase]
	public void RepeatedQueriesReturnIdenticalPaths()
	{
		// An open field has many equal-cost paths; tie-breaking must pick the same one every time.
		var world = new NavigationWorld(30, 30, 1f, 8);
		var pathfinder = new GridPathfinder();
		var first = pathfinder.Find(world, new CellCoord(2, 3), new CellCoord(27, 21), GridSearchAlgorithm.AStar, DiagonalPolicy.Never, 100_000);
		for (var i = 0; i < 5; i++)
		{
			var again = pathfinder.Find(world, new CellCoord(2, 3), new CellCoord(27, 21), GridSearchAlgorithm.AStar, DiagonalPolicy.Never, 100_000);
			AssertThat(again.Cells.SequenceEqual(first.Cells)).IsTrue();
			AssertThat(again.Expanded).IsEqual(first.Expanded);
		}
		var fresh = new GridPathfinder().Find(world, new CellCoord(2, 3), new CellCoord(27, 21), GridSearchAlgorithm.AStar, DiagonalPolicy.Never, 100_000);
		AssertThat(fresh.Cells.SequenceEqual(first.Cells)).IsTrue();
	}

	[TestCase]
	public void HeuristicStaysAdmissibleBelowUnitCost()
	{
		// Every cell costs 0.5: the heuristic must scale down or A* would overestimate.
		var world = Grid("hhhhhhhh", "hhhhhhhh", "hhhhhhhh");
		var astar = Find(world, (0, 0), (7, 2));
		var dijkstra = Find(world, (0, 0), (7, 2), GridSearchAlgorithm.Dijkstra);
		AssertThat(astar.Cost).IsEqual(dijkstra.Cost);
		AssertThat(astar.Cost).IsEqual(50L * (2 * GridPathfinder.DiagonalStep + 5 * GridPathfinder.CardinalStep));
	}
}
