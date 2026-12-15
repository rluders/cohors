using System;
using System.Collections.Generic;

namespace RTSFramework.Navigation.Grid;

public enum GridSearchAlgorithm
{
	AStar = 0,
	Dijkstra = 1,
}

public enum GridPathStatus
{
	Found = 0,
	/// <summary>The search ran out of open cells: no path exists.</summary>
	Unreachable = 1,
	/// <summary>The expansion budget ran out before the goal was reached.</summary>
	BudgetExceeded = 2,
	/// <summary>The start is outside the grid, or the goal is outside the grid or blocked.</summary>
	InvalidEndpoint = 3,
}

/// <summary>A search result: the cells from start to goal (inclusive) and diagnostics.</summary>
public sealed record GridPathResult(GridPathStatus Status, CellCoord[] Cells, long Cost, int Expanded)
{
	public bool Found => Status == GridPathStatus.Found;
}

/// <summary>
/// A* and Dijkstra over a <see cref="NavigationWorld"/> (M2-06, C# interim tier).
///
/// Costs are integers: entering a cell costs its cell cost (1/100 multiplier, 100 = normal) times
/// <see cref="CardinalStep"/> straight or <see cref="DiagonalStep"/> diagonally. Integers keep the
/// results bit-identical across runs and platforms.
///
/// A* uses the octile distance (Manhattan without diagonals) times the grid's lowest cell cost.
/// That keeps the heuristic admissible and consistent even when terrain costs are below 1 (cost
/// below 100): it never assumes a step cheaper than the cheapest cell. With all costs at 100 or
/// above it is the plain octile heuristic.
///
/// Ties break deterministically: lower f, then lower h (closer to the goal), then lower cell index
/// (row-major). Neighbours are visited in a fixed order (E, W, S, N, SE, SW, NE, NW), so a repeated
/// query returns the same path. Blocked cells are never entered; a blocked start is allowed (the unit
/// steps out). Buffers are reused between queries on grids of the same size; not thread-safe.
/// </summary>
public sealed class GridPathfinder
{
	public const int CardinalStep = 1000;
	public const int DiagonalStep = 1414;

	private static readonly (int Dx, int Dy)[] Directions =
	{
		(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1),
	};

	private readonly PriorityQueue<int, (long F, long H, int Index)> _open = new();
	private long[] _g = Array.Empty<long>();
	private int[] _parent = Array.Empty<int>();
	private int[] _seen = Array.Empty<int>();
	private int[] _closed = Array.Empty<int>();
	private int _stamp;

	private NavigationWorld? _costWorld;
	private ulong _costRevision;
	private long _minCost;

	public GridPathResult Find(NavigationWorld world, CellCoord start, CellCoord goal, GridSearchAlgorithm algorithm,
		DiagonalPolicy diagonals, int maxExpansions)
	{
		ArgumentNullException.ThrowIfNull(world);
		if (!world.InBounds(start) || !world.InBounds(goal) || world.GetCell(goal).Blocked)
		{
			return new GridPathResult(GridPathStatus.InvalidEndpoint, Array.Empty<CellCoord>(), 0, 0);
		}
		Prepare(world);
		var width = world.WidthCells;
		var heuristicScale = algorithm == GridSearchAlgorithm.AStar ? MinCost(world) : 0;
		var startIndex = start.Y * width + start.X;
		var goalIndex = goal.Y * width + goal.X;
		var directions = diagonals == DiagonalPolicy.Never ? 4 : 8;

		_g[startIndex] = 0;
		_parent[startIndex] = -1;
		_seen[startIndex] = _stamp;
		var h0 = Heuristic(start, goal, diagonals, heuristicScale);
		_open.Clear();
		_open.Enqueue(startIndex, (h0, h0, startIndex));
		var expanded = 0;
		while (_open.TryDequeue(out var index, out var priority))
		{
			if (_closed[index] == _stamp || priority.F - priority.H != _g[index])
			{
				continue; // stale entry
			}
			if (index == goalIndex)
			{
				return new GridPathResult(GridPathStatus.Found, Trace(goalIndex, width), _g[goalIndex], expanded);
			}
			if (expanded >= maxExpansions)
			{
				return new GridPathResult(GridPathStatus.BudgetExceeded, Array.Empty<CellCoord>(), 0, expanded);
			}
			_closed[index] = _stamp;
			expanded++;
			var x = index % width;
			var y = index / width;
			for (var d = 0; d < directions; d++)
			{
				var (dx, dy) = Directions[d];
				var next = new CellCoord(x + dx, y + dy);
				if (!world.InBounds(next))
				{
					continue;
				}
				var cell = world.GetCell(next);
				if (cell.Blocked)
				{
					continue;
				}
				var diagonal = dx != 0 && dy != 0;
				if (diagonal && diagonals == DiagonalPolicy.NoCornerCutting
					&& (!world.IsWalkable(new CellCoord(x + dx, y)) || !world.IsWalkable(new CellCoord(x, y + dy))))
				{
					continue;
				}
				var nextIndex = next.Y * width + next.X;
				if (_closed[nextIndex] == _stamp)
				{
					continue;
				}
				var g = _g[index] + (long)cell.Cost * (diagonal ? DiagonalStep : CardinalStep);
				if (_seen[nextIndex] == _stamp && g >= _g[nextIndex])
				{
					continue;
				}
				_seen[nextIndex] = _stamp;
				_g[nextIndex] = g;
				_parent[nextIndex] = index;
				var h = Heuristic(next, goal, diagonals, heuristicScale);
				_open.Enqueue(nextIndex, (g + h, h, nextIndex));
			}
		}
		return new GridPathResult(GridPathStatus.Unreachable, Array.Empty<CellCoord>(), 0, expanded);
	}

	/// <summary>Octile (or Manhattan) distance in step units times the lowest cell cost.</summary>
	public static long Heuristic(CellCoord from, CellCoord to, DiagonalPolicy diagonals, long scale)
	{
		if (scale == 0)
		{
			return 0;
		}
		var dx = Math.Abs(from.X - to.X);
		var dy = Math.Abs(from.Y - to.Y);
		if (diagonals == DiagonalPolicy.Never)
		{
			return (dx + dy) * (long)CardinalStep * scale;
		}
		var diagonal = Math.Min(dx, dy);
		var straight = Math.Max(dx, dy) - diagonal;
		return (diagonal * (long)DiagonalStep + straight * (long)CardinalStep) * scale;
	}

	private void Prepare(NavigationWorld world)
	{
		var cells = world.WidthCells * world.HeightCells;
		if (_g.Length != cells)
		{
			_g = new long[cells];
			_parent = new int[cells];
			_seen = new int[cells];
			_closed = new int[cells];
			_stamp = 0;
		}
		if (++_stamp == int.MaxValue)
		{
			Array.Clear(_seen);
			Array.Clear(_closed);
			_stamp = 1;
		}
	}

	/// <summary>The lowest cell cost in the grid, recomputed only when the grid changes.</summary>
	private long MinCost(NavigationWorld world)
	{
		if (ReferenceEquals(world, _costWorld) && world.Revision == _costRevision)
		{
			return _minCost;
		}
		long min = ushort.MaxValue;
		for (var y = 0; y < world.HeightCells; y++)
		{
			for (var x = 0; x < world.WidthCells; x++)
			{
				var cell = world.GetCell(new CellCoord(x, y));
				if (!cell.Blocked)
				{
					min = Math.Min(min, cell.Cost);
				}
			}
		}
		_costWorld = world;
		_costRevision = world.Revision;
		_minCost = Math.Max(min, 1);
		return _minCost;
	}

	private CellCoord[] Trace(int goalIndex, int width)
	{
		var count = 0;
		for (var i = goalIndex; i != -1; i = _parent[i])
		{
			count++;
		}
		var cells = new CellCoord[count];
		for (int i = goalIndex, k = count - 1; i != -1; i = _parent[i], k--)
		{
			cells[k] = new CellCoord(i % width, i / width);
		}
		return cells;
	}
}
