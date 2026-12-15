using System;
using System.Collections.Generic;

namespace RTSFramework.Navigation.Grid;

/// <summary>
/// An integration field and a flow field towards one goal cell (M2-07, C# interim tier). Built by a
/// reverse Dijkstra from the goal with the same integer costs and diagonal rules as
/// <see cref="GridPathfinder"/>: a cell's cost-to-goal is the cost of the cheapest path from it, and
/// its direction points to the neighbour that path enters first. Ties keep the first neighbour in
/// the fixed order (E, W, S, N, SE, SW, NE, NW), so builds are deterministic.
///
/// <see cref="Dependencies"/> lists every chunk the build read, each with the revision it had then:
/// the whole reachable region plus the blocked cells around it. A change anywhere else cannot change
/// the field.
/// </summary>
public sealed class FlowField : ICachedFlowField
{
	/// <summary>Cost-to-goal of a cell that cannot reach the goal.</summary>
	public const long Unreachable = long.MaxValue;

	/// <summary>Direction code of the goal cell.</summary>
	public const sbyte AtGoal = 8;

	/// <summary>Direction code of a cell with no way to the goal.</summary>
	public const sbyte NoDirection = -1;

	internal static readonly (int Dx, int Dy)[] Directions =
	{
		(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1),
	};

	private readonly long[] _cost;
	private readonly sbyte[] _direction;

	private FlowField(int width, int height, CellCoord goal, DiagonalPolicy diagonals, long[] cost, sbyte[] direction,
		(ChunkCoord Chunk, uint Revision)[] dependencies, int expanded)
	{
		Width = width;
		Height = height;
		Goal = goal;
		Diagonals = diagonals;
		_cost = cost;
		_direction = direction;
		Dependencies = dependencies;
		Expanded = expanded;
	}

	public int Width { get; }
	public int Height { get; }
	public CellCoord Goal { get; }
	public DiagonalPolicy Diagonals { get; }

	/// <summary>Chunks the build read and their revisions at that time.</summary>
	public IReadOnlyList<(ChunkCoord Chunk, uint Revision)> Dependencies { get; }

	/// <summary>Cells settled by the build (the reachable region).</summary>
	public int Expanded { get; }

	/// <summary>Approximate memory held by the field: cost and direction per cell, plus dependencies.</summary>
	public long Bytes => (long)_cost.Length * (sizeof(long) + sizeof(sbyte)) + Dependencies.Count * 12L;

	public long CostAt(CellCoord cell) => InBounds(cell) ? _cost[cell.Y * Width + cell.X] : Unreachable;

	/// <summary>0..7 into the fixed neighbour order, <see cref="AtGoal"/>, or <see cref="NoDirection"/>.</summary>
	public sbyte DirectionCodeAt(CellCoord cell) => InBounds(cell) ? _direction[cell.Y * Width + cell.X] : NoDirection;

	/// <summary>The cell step towards the goal; (0, 0) at the goal or when unreachable.</summary>
	public (int Dx, int Dy) DirectionAt(CellCoord cell)
	{
		var code = DirectionCodeAt(cell);
		return code is >= 0 and < AtGoal ? Directions[code] : (0, 0);
	}

	/// <summary>True while every dependency chunk still has the revision it had at build time.</summary>
	public bool IsCurrent(NavigationWorld world) => DependenciesCurrent(world, Width, Height, Dependencies);

	/// <summary>The shared validity rule (M2-07, M2-10): same size and every dependency revision unchanged.</summary>
	public static bool DependenciesCurrent(NavigationWorld world, int width, int height, IReadOnlyList<(ChunkCoord Chunk, uint Revision)> dependencies)
	{
		if (world.WidthCells != width || world.HeightCells != height)
		{
			return false;
		}
		foreach (var (chunk, revision) in dependencies)
		{
			if (world.ChunkRevision(chunk) != revision)
			{
				return false;
			}
		}
		return true;
	}

	/// <summary>Builds the field; null when the goal is outside the grid or blocked.</summary>
	public static FlowField? Build(NavigationWorld world, CellCoord goal, DiagonalPolicy diagonals)
	{
		ArgumentNullException.ThrowIfNull(world);
		if (!world.InBounds(goal) || world.GetCell(goal).Blocked)
		{
			return null;
		}
		var width = world.WidthCells;
		var cells = width * world.HeightCells;
		var cost = new long[cells];
		Array.Fill(cost, Unreachable);
		var direction = new sbyte[cells];
		Array.Fill(direction, NoDirection);
		var settled = new bool[cells];
		var read = new bool[world.ChunksX * world.ChunksY];
		var open = new PriorityQueue<int, (long Cost, int Index)>();
		var directionCount = diagonals == DiagonalPolicy.Never ? 4 : 8;

		var goalIndex = goal.Y * width + goal.X;
		cost[goalIndex] = 0;
		direction[goalIndex] = AtGoal;
		Mark(world, read, goal);
		open.Enqueue(goalIndex, (0, goalIndex));
		var expanded = 0;
		while (open.TryDequeue(out var index, out var priority))
		{
			if (settled[index] || priority.Cost != cost[index])
			{
				continue;
			}
			settled[index] = true;
			expanded++;
			var x = index % width;
			var y = index / width;
			// Entering this cell costs its cell cost; a neighbour that steps here pays it.
			long enter = world.GetCell(new CellCoord(x, y)).Cost;
			for (var d = 0; d < directionCount; d++)
			{
				var (dx, dy) = Directions[d];
				var neighbour = new CellCoord(x + dx, y + dy);
				if (!world.InBounds(neighbour))
				{
					continue;
				}
				Mark(world, read, neighbour);
				if (world.GetCell(neighbour).Blocked)
				{
					continue;
				}
				var diagonal = dx != 0 && dy != 0;
				if (diagonal && diagonals == DiagonalPolicy.NoCornerCutting)
				{
					var sideA = new CellCoord(x + dx, y);
					var sideB = new CellCoord(x, y + dy);
					Mark(world, read, sideA);
					Mark(world, read, sideB);
					if (!world.IsWalkable(sideA) || !world.IsWalkable(sideB))
					{
						continue;
					}
				}
				var neighbourIndex = neighbour.Y * width + neighbour.X;
				if (settled[neighbourIndex])
				{
					continue;
				}
				var candidate = cost[index] + enter * (diagonal ? GridPathfinder.DiagonalStep : GridPathfinder.CardinalStep);
				if (candidate < cost[neighbourIndex])
				{
					cost[neighbourIndex] = candidate;
					// The neighbour moves opposite to (dx, dy): towards this cell.
					direction[neighbourIndex] = Opposite(d);
					open.Enqueue(neighbourIndex, (candidate, neighbourIndex));
				}
			}
		}

		var dependencies = new List<(ChunkCoord, uint)>();
		for (var cy = 0; cy < world.ChunksY; cy++)
		{
			for (var cx = 0; cx < world.ChunksX; cx++)
			{
				if (read[cy * world.ChunksX + cx])
				{
					var chunk = new ChunkCoord(cx, cy);
					dependencies.Add((chunk, world.ChunkRevision(chunk)));
				}
			}
		}
		return new FlowField(width, world.HeightCells, goal, diagonals, cost, direction, dependencies.ToArray(), expanded);
	}

	private bool InBounds(CellCoord cell) => cell.X >= 0 && cell.Y >= 0 && cell.X < Width && cell.Y < Height;

	private static void Mark(NavigationWorld world, bool[] read, CellCoord cell)
	{
		var chunk = world.ChunkOf(cell);
		if (world.ChunkInBounds(chunk))
		{
			read[chunk.Y * world.ChunksX + chunk.X] = true;
		}
	}

	private static sbyte Opposite(int d) => d switch
	{
		0 => 1, 1 => 0, 2 => 3, 3 => 2,
		4 => 7, 5 => 6, 6 => 5, _ => 4,
	};
}
