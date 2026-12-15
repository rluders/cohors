using System;
using System.Collections.Generic;

namespace RTSFramework.Navigation.Grid;

/// <summary>What an obstacle update does to each overlapped cell.</summary>
public enum ObstacleOp
{
	/// <summary>Mark the cell blocked; cost and elevation stay.</summary>
	Block = 0,
	/// <summary>Mark the cell walkable; cost and elevation stay.</summary>
	Unblock = 1,
	/// <summary>Restore the baked cell (blocked flag, cost, elevation).</summary>
	Clear = 2,
}

/// <summary>
/// Runtime obstacle updates over a baked grid (M2-05). It owns a working copy of the baked
/// <see cref="NavigationWorld"/> and keeps the baked one as the baseline that <see cref="ObstacleOp.Clear"/>
/// restores. An update is Begin → any number of fills → Commit: every chunk with at least one
/// changed cell gets exactly one revision bump at Commit, and <see cref="ChangedChunks"/> lists
/// those chunks in the order they were first touched. Cells that already hold the target value
/// change nothing, so repeating an update bumps no revision.
///
/// Main thread only in M2 (no locking). The fill path does not allocate: the touched-chunk buffers
/// are sized once.
/// </summary>
public sealed class NavigationObstacleMap
{
	private readonly NavigationWorld _baseline;
	private readonly bool[] _touched;
	private readonly List<ChunkCoord> _changed;
	private bool _open;

	public NavigationObstacleMap(NavigationWorld baked)
	{
		ArgumentNullException.ThrowIfNull(baked);
		_baseline = baked;
		World = NavigationWorld.Deserialize(baked.Serialize());
		_touched = new bool[World.ChunksX * World.ChunksY];
		_changed = new List<ChunkCoord>(_touched.Length);
	}

	/// <summary>The live grid: the baked grid plus runtime obstacles. Path queries read this.</summary>
	public NavigationWorld World { get; }

	/// <summary>Chunks changed by the last committed (or the open) update, each once.</summary>
	public IReadOnlyList<ChunkCoord> ChangedChunks => _changed;

	public ulong Revision => World.Revision;

	public void Begin()
	{
		foreach (var chunk in _changed)
		{
			_touched[chunk.Y * World.ChunksX + chunk.X] = false;
		}
		_changed.Clear();
		_open = true;
	}

	/// <summary>Bumps each changed chunk once and returns how many chunks changed.</summary>
	public int Commit()
	{
		if (!_open)
		{
			throw new InvalidOperationException("Commit without Begin");
		}
		foreach (var chunk in _changed)
		{
			World.TouchChunk(chunk);
		}
		_open = false;
		return _changed.Count;
	}

	/// <summary>Cells x in [x0, x1), y in [y0, y1), clamped to the grid.</summary>
	public void FillCells(int x0, int y0, int x1, int y1, ObstacleOp op)
	{
		RequireOpen();
		x0 = Math.Max(x0, 0);
		y0 = Math.Max(y0, 0);
		x1 = Math.Min(x1, World.WidthCells);
		y1 = Math.Min(y1, World.HeightCells);
		for (var y = y0; y < y1; y++)
		{
			for (var x = x0; x < x1; x++)
			{
				Apply(new CellCoord(x, y), op);
			}
		}
	}

	/// <summary>Every cell whose square overlaps the plane rectangle (touching an edge is not overlap).</summary>
	public void FillRect(float x, float y, float width, float height, ObstacleOp op)
	{
		if (!(width > 0f) || !(height > 0f))
		{
			RequireOpen();
			return;
		}
		var size = World.CellSize;
		FillCells(
			(int)MathF.Floor((x - World.OriginX) / size),
			(int)MathF.Floor((y - World.OriginY) / size),
			(int)MathF.Ceiling((x + width - World.OriginX) / size),
			(int)MathF.Ceiling((y + height - World.OriginY) / size),
			op);
	}

	/// <summary>
	/// Every cell whose square comes closer than <paramref name="radius"/> to the centre, plus the cell
	/// containing the centre (so radius 0 is that one cell).
	/// </summary>
	public void FillCircle(float centerX, float centerY, float radius, ObstacleOp op)
	{
		RequireOpen();
		radius = MathF.Max(radius, 0f);
		var size = World.CellSize;
		var origin = World.WorldToCell(centerX, centerY);
		if (World.InBounds(origin))
		{
			Apply(origin, op);
		}
		var x0 = Math.Max((int)MathF.Floor((centerX - radius - World.OriginX) / size), 0);
		var y0 = Math.Max((int)MathF.Floor((centerY - radius - World.OriginY) / size), 0);
		var x1 = Math.Min((int)MathF.Floor((centerX + radius - World.OriginX) / size), World.WidthCells - 1);
		var y1 = Math.Min((int)MathF.Floor((centerY + radius - World.OriginY) / size), World.HeightCells - 1);
		var limit = radius * radius;
		for (var y = y0; y <= y1; y++)
		{
			var cellY = World.OriginY + y * size;
			var dy = MathF.Max(MathF.Max(cellY - centerY, centerY - (cellY + size)), 0f);
			for (var x = x0; x <= x1; x++)
			{
				var cellX = World.OriginX + x * size;
				var dx = MathF.Max(MathF.Max(cellX - centerX, centerX - (cellX + size)), 0f);
				if (dx * dx + dy * dy < limit)
				{
					Apply(new CellCoord(x, y), op);
				}
			}
		}
	}

	private void Apply(CellCoord cell, ObstacleOp op)
	{
		var current = World.GetCell(cell);
		var target = op switch
		{
			ObstacleOp.Block => current with { Blocked = true },
			ObstacleOp.Unblock => current with { Blocked = false },
			_ => _baseline.GetCell(cell),
		};
		if (!World.SetCellUntracked(cell, target))
		{
			return;
		}
		var chunk = World.ChunkOf(cell);
		var index = chunk.Y * World.ChunksX + chunk.X;
		if (!_touched[index])
		{
			_touched[index] = true;
			_changed.Add(chunk);
		}
	}

	private void RequireOpen()
	{
		if (!_open)
		{
			throw new InvalidOperationException("call Begin before filling");
		}
	}
}
