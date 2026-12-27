#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using System.Collections.Generic;
using Godot;
using Cohors.Navigation.Grid;

namespace Cohors.Navigation;

/// <summary>
/// A baked <see cref="NavigationWorld"/> saved as a resource (M2-04). <see cref="Data"/> holds the
/// versioned binary format (magic CNWG); the world is decoded on first use. GDScript fills it with
/// <see cref="set_cells"/> (the grid bake) and reads it through the query methods. It is a tool
/// class so editor tool scripts (AreaScatter3D, #440) can query a saved grid; it only stores and
/// decodes data, so nothing of the running game happens in the editor.
///
/// A grid loaded from a file stays in memory for the session, one per resource path (#398). Godot's C#
/// bindings cannot bring back the managed side of a cached C# resource once the GC has collected it.
/// A map loaded again after its last user was freed reuses the cached grid (a sub-resource is cached
/// as "map.tres::id"); if the GC collected the managed object first, every call fails with "Handle is
/// not initialized" and its finalizer aborts the engine ("gchandle.is_released()"). Keeping a strong
/// managed reference to each cached grid prevents that. A grid built in code and never loaded is not
/// kept.
/// </summary>
[Tool]
[GlobalClass]
[Icon("res://addons/cohors/icons/navigation_grid_resource.svg")]
public partial class NavigationGridResource : Resource
{
	/// <summary>The loaded grid of each resource path; see the class remarks.</summary>
	private static readonly Dictionary<string, NavigationGridResource> Loaded = new();
	private static readonly object LoadedLock = new();

	private byte[] _data = Array.Empty<byte>();
	private NavigationWorld? _world;

	/// <summary>The serialized grid. Setting it drops the decoded world.</summary>
	[Export]
	public byte[] Data
	{
		get => _data;
		set
		{
			_data = value ?? Array.Empty<byte>();
			_world = null;
			// The loader sets Data before a file's own path (a sub-resource has its path already), so
			// look at the path once loading is done. The pending call holds this object until then.
			Callable.From(KeepIfLoaded).CallDeferred();
		}
	}

	/// <summary>True when this grid is the one kept for its resource path.</summary>
	public bool is_kept_loaded()
	{
		lock (LoadedLock)
		{
			return ResourcePath.Length > 0 && Loaded.TryGetValue(ResourcePath, out var kept) && kept == this;
		}
	}

	private void KeepIfLoaded()
	{
		if (ResourcePath.Length == 0)
		{
			return;
		}
		lock (LoadedLock)
		{
			Loaded[ResourcePath] = this;
		}
	}

	/// <summary>The decoded grid, or null when there is no data. Throws on malformed data.</summary>
	public NavigationWorld? World => _world ??= _data.Length == 0 ? null : NavigationWorld.Deserialize(_data);

	/// <summary>
	/// Replaces the grid from row-major arrays (index = y * width + x). Costs are 1/100 multipliers
	/// (100 = normal); blocked is 0 or 1. Returns an empty string, or the error.
	/// </summary>
	public string set_cells(int width, int height, float cellSize, int chunkSize, Vector2 origin,
		int[] cost, float[] elevation, byte[] blocked)
	{
		try
		{
			var costs = new ushort[cost.Length];
			for (var i = 0; i < cost.Length; i++)
			{
				costs[i] = (ushort)Math.Clamp(cost[i], 1, ushort.MaxValue);
			}
			var world = NavigationWorld.FromCells(width, height, cellSize, chunkSize, origin.X, origin.Y, costs, elevation, blocked);
			_data = world.Serialize();
			_world = world;
			EmitChanged();
			return string.Empty;
		}
		catch (ArgumentException error)
		{
			return error.Message;
		}
	}

	public bool has_grid() => _data.Length > 0;

	public int width_cells() => World?.WidthCells ?? 0;

	public int height_cells() => World?.HeightCells ?? 0;

	public float cell_size() => World?.CellSize ?? 0f;

	public int chunk_size() => World?.ChunkSize ?? 0;

	/// <summary>The chunk containing a cell (floored), or (-1, -1) without a grid.</summary>
	public Vector2I chunk_of(Vector2I cell)
	{
		if (World is not { } w)
		{
			return new Vector2I(-1, -1);
		}
		var chunk = w.ChunkOf(new CellCoord(cell.X, cell.Y));
		return new Vector2I(chunk.X, chunk.Y);
	}

	/// <summary>The baked revision of a chunk (0 outside the grid).</summary>
	public long chunk_revision(Vector2I chunk) => World?.ChunkRevision(new ChunkCoord(chunk.X, chunk.Y)) ?? 0;

	public Vector2 origin() => World is { } w ? new Vector2(w.OriginX, w.OriginY) : Vector2.Zero;

	/// <summary>True for blocked cells and for every cell outside the grid.</summary>
	public bool is_blocked(int x, int y) => World?.GetCell(new CellCoord(x, y)).Blocked ?? true;

	public int cost_at(int x, int y) => World?.GetCell(new CellCoord(x, y)).Cost ?? GridCell.OutOfBounds.Cost;

	/// <summary>The cell containing a point on the grid plane (x, y in 2D; x, z in 3D).</summary>
	public Vector2I world_to_cell(Vector2 point) =>
		World is { } w ? new Vector2I(w.WorldToCell(point.X, point.Y).X, w.WorldToCell(point.X, point.Y).Y) : new Vector2I(-1, -1);

	public int blocked_count()
	{
		if (World is not { } w)
		{
			return 0;
		}
		var count = 0;
		for (var y = 0; y < w.HeightCells; y++)
		{
			for (var x = 0; x < w.WidthCells; x++)
			{
				if (w.GetCell(new CellCoord(x, y)).Blocked)
				{
					count++;
				}
			}
		}
		return count;
	}

	/// <summary>
	/// Every cell's blocked flag (0 or 1), row-major (index = y * width + x), in one call: the batch
	/// read map validation and the preview bake use (#404). Empty without a grid.
	/// </summary>
	public byte[] blocked_cells()
	{
		if (World is not { } w)
		{
			return Array.Empty<byte>();
		}
		var cells = new byte[w.WidthCells * w.HeightCells];
		for (var y = 0; y < w.HeightCells; y++)
		{
			for (var x = 0; x < w.WidthCells; x++)
			{
				cells[y * w.WidthCells + x] = w.GetCell(new CellCoord(x, y)).Blocked ? (byte)1 : (byte)0;
			}
		}
		return cells;
	}

	/// <summary>NavigationWorld.ContentHash as 16 hex digits; empty without a grid.</summary>
	public string content_hash() => World is { } w ? w.ContentHash().ToString("x16") : string.Empty;
}
