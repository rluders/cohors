using System;
using Godot;
using RTSFramework.Navigation.Grid;

namespace RTSFramework.Navigation;

/// <summary>Which grid search implementation <see cref="GridNavigationBackend"/> uses (M2-09).</summary>
public enum GridPathfinderImplementation
{
	/// <summary>Native when the cohors_native extension is loaded, else managed.</summary>
	Auto = 0,
	/// <summary>The C# <see cref="GridPathfinder"/>: the reference and the fallback.</summary>
	Managed = 1,
	/// <summary>The C++ rts_core pathfinder through the CohorsGridPathfinder extension class.</summary>
	Native = 2,
}

/// <summary>
/// Bridges a <see cref="NavigationWorld"/> to the native CohorsGridPathfinder (M2-09). The grid is
/// uploaded as packed arrays when the world or its revision changes; queries go in batches, one
/// boundary call per batch, and come back as packed arrays.
/// </summary>
public sealed class NativeGridPathfinder
{
	public const string ClassName = "CohorsGridPathfinder";

	private readonly GodotObject _native;
	private NavigationWorld? _world;
	private ulong _revision;

	private NativeGridPathfinder(GodotObject native)
	{
		_native = native;
	}

	public static bool Available => ClassDB.ClassExists(ClassName);

	/// <summary>A new native pathfinder, or null when the extension is not loaded.</summary>
	public static NativeGridPathfinder? Create() =>
		Available && ClassDB.Instantiate(ClassName).AsGodotObject() is { } native ? new NativeGridPathfinder(native) : null;

	/// <summary>Results in query order, with the same meaning as <see cref="GridPathfinder.Find"/>.</summary>
	public GridPathResult[] FindMany(NavigationWorld world, ReadOnlySpan<(CellCoord Start, CellCoord Goal)> queries,
		GridSearchAlgorithm algorithm, DiagonalPolicy diagonals, int maxExpansions)
	{
		Sync(world);
		var packed = new int[queries.Length * 4];
		for (var i = 0; i < queries.Length; i++)
		{
			packed[i * 4] = queries[i].Start.X;
			packed[i * 4 + 1] = queries[i].Start.Y;
			packed[i * 4 + 2] = queries[i].Goal.X;
			packed[i * 4 + 3] = queries[i].Goal.Y;
		}
		var output = _native.Call("find_paths", packed, (int)algorithm, (int)diagonals, maxExpansions).AsGodotDictionary();
		var status = output["status"].AsInt32Array();
		var cost = output["cost"].AsInt64Array();
		var expanded = output["expanded"].AsInt32Array();
		var offsets = output["offsets"].AsInt32Array();
		var cells = output["cells"].AsInt32Array();
		var results = new GridPathResult[queries.Length];
		for (var i = 0; i < queries.Length; i++)
		{
			var path = new CellCoord[offsets[i + 1] - offsets[i]];
			for (var k = 0; k < path.Length; k++)
			{
				var at = (offsets[i] + k) * 2;
				path[k] = new CellCoord(cells[at], cells[at + 1]);
			}
			results[i] = new GridPathResult((GridPathStatus)status[i], path, cost[i], expanded[i]);
		}
		return results;
	}

	/// <summary>A native flow field towards the goal (M2-10), or null when the goal is outside the grid or blocked.</summary>
	public NativeFlowField? BuildFlowField(NavigationWorld world, CellCoord goal, DiagonalPolicy diagonals)
	{
		Sync(world);
		var native = _native.Call("build_flow_field", goal.X, goal.Y, (int)diagonals).AsGodotObject();
		return native == null ? null : new NativeFlowField(native, world, goal, diagonals);
	}

	private void Sync(NavigationWorld world)
	{
		if (ReferenceEquals(world, _world) && world.Revision == _revision)
		{
			return;
		}
		var width = world.WidthCells;
		var height = world.HeightCells;
		var cost = new int[width * height];
		var blocked = new byte[width * height];
		for (var y = 0; y < height; y++)
		{
			for (var x = 0; x < width; x++)
			{
				var cell = world.GetCell(new CellCoord(x, y));
				cost[y * width + x] = cell.Cost;
				blocked[y * width + x] = cell.Blocked ? (byte)1 : (byte)0;
			}
		}
		if (!_native.Call("set_grid", width, height, cost, blocked).AsBool())
		{
			throw new InvalidOperationException($"native pathfinder rejected a {width}x{height} grid");
		}
		_native.Call("set_layout", world.CellSize, new Vector2(world.OriginX, world.OriginY), world.ChunkSize);
		_world = world;
		_revision = world.Revision;
	}
}
