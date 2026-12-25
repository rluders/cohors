#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using Godot;
using Cohors.Navigation.Grid;

namespace Cohors.Navigation;

/// <summary>
/// The grid navigation backend (C-07 over C-08, M2-06): A* or Dijkstra over a
/// <see cref="NavigationWorld"/>. The grid comes from <see cref="Runtime"/> (live, with runtime
/// obstacles) or, without one, from <see cref="Grid"/> (as baked). The profile supplies the
/// dimension and the diagonal policy; the map RID passed to prepare is ignored.
///
/// Paths start at the query start, pass through the centres of the intermediate cells, and end at
/// the query goal. In 3D the grid plane is (x, z) and intermediate points take the cell elevation.
/// </summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/grid_navigation_backend.svg")]
public partial class GridNavigationBackend : NavigationBackend
{
	private readonly GridPathfinder _pathfinder = new();
	private FlowFieldCache? _flowCache;
	private FlowFieldCache<NativeFlowField>? _nativeFlowCache;
	private NativeGridPathfinder? _native;

	/// <summary>The live grid; takes precedence over <see cref="Grid"/>.</summary>
	[Export]
	public NavigationGridRuntime? Runtime { get; set; }

	/// <summary>A baked grid, used as is when there is no runtime.</summary>
	[Export]
	public NavigationGridResource? Grid { get; set; }

	/// <summary>Managed (C#), native (C++), or auto (native when the extension is loaded). M2-09.</summary>
	[Export]
	public GridPathfinderImplementation Implementation { get; set; } = GridPathfinderImplementation.Auto;

	[Export]
	public GridSearchAlgorithm Algorithm { get; set; } = GridSearchAlgorithm.AStar;

	/// <summary>Expanded cells after which a query gives up (status BudgetExceeded).</summary>
	[Export]
	public int MaxExpansions { get; set; } = 100_000;

	/// <summary>Flow-field cache limits (M2-07); changing them takes effect when the cache is next created.</summary>
	[Export]
	public int FlowCacheMaxEntries { get; set; } = FlowFieldCache.DefaultMaxEntries;

	[Export]
	public long FlowCacheMaxBytes { get; set; } = FlowFieldCache.DefaultMaxBytes;

	public FlowFieldCache FlowCache => _flowCache ??= new FlowFieldCache(FlowCacheMaxEntries, FlowCacheMaxBytes);

	/// <summary>The native flow-field cache (M2-10): same key, validity, and limits as <see cref="FlowCache"/>.</summary>
	public FlowFieldCache<NativeFlowField> NativeFlowCache =>
		_nativeFlowCache ??= new FlowFieldCache<NativeFlowField>(FlowCacheMaxEntries, FlowCacheMaxBytes);

	/// <summary>The result of the last query, for diagnostics; null before the first.</summary>
	public GridPathResult? LastResult { get; private set; }

	public NavigationWorld? World => Runtime?.World ?? Grid?.World;

	/// <summary>True when queries run natively: Native, or Auto with the extension loaded.</summary>
	public bool UsesNative => Implementation switch
	{
		GridPathfinderImplementation.Native => true,
		GridPathfinderImplementation.Managed => false,
		_ => NativeGridPathfinder.Available,
	};

	/// <summary>"native" or "managed": what the next query uses.</summary>
	public string get_implementation() => UsesNative ? "native" : "managed";

	/// <summary>
	/// Batch form (C-07). With the native implementation the whole batch crosses the boundary in one
	/// call; with the managed one it runs the queries in order. Results keep the query order.
	/// </summary>
	public override Godot.Collections.Array find_paths(Godot.Collections.Array queries)
	{
		if (!UsesNative || World is not { } world || !IsPrepared)
		{
			return base.find_paths(queries);
		}
		var dimension = get_dimension();
		var pairs = new (CellCoord, CellCoord)[queries.Count];
		var ends = new (Variant From, Variant To)[queries.Count];
		var valid = new bool[queries.Count];
		for (var i = 0; i < queries.Count; i++)
		{
			var pair = queries[i].VariantType == Variant.Type.Array ? queries[i].AsGodotArray() : new Godot.Collections.Array();
			if (pair.Count == 2 && PlanePoint(pair[0], dimension) is { } from && PlanePoint(pair[1], dimension) is { } to)
			{
				pairs[i] = (world.WorldToCell(from.X, from.Y), world.WorldToCell(to.X, to.Y));
				ends[i] = (pair[0], pair[1]);
				valid[i] = true;
			}
			else
			{
				pairs[i] = (new CellCoord(-1, -1), new CellCoord(-1, -1));
			}
		}
		var results = NativeFinder().FindMany(world, pairs, Algorithm, Policy, MaxExpansions);
		var limit = Math.Max(0, (int)Profile!.Get("max_path_points"));
		var output = new Godot.Collections.Array();
		for (var i = 0; i < results.Length; i++)
		{
			LastResult = results[i];
			if (dimension == 2)
			{
				var path = valid[i] && results[i].Found ? Path2D(world, results[i].Cells, ends[i].From.AsVector2(), ends[i].To.AsVector2()) : Array.Empty<Vector2>();
				output.Add(path.Length > limit ? path[..limit] : path);
			}
			else
			{
				var path = valid[i] && results[i].Found ? Path3D(world, results[i].Cells, ends[i].From.AsVector3(), ends[i].To.AsVector3()) : Array.Empty<Vector3>();
				output.Add(path.Length > limit ? path[..limit] : path);
			}
		}
		return output;
	}

	public override Variant get_revision() => (long)(World?.Revision ?? 0UL);

	/// <summary>A point is walkable when its cell is in the grid and not blocked; without a grid, all is.</summary>
	protected override bool IsWalkablePoint(Vector2 point, float height) =>
		World is not { } world || world.IsWalkable(world.WorldToCell(point.X, point.Y));

	/// <summary>
	/// The last query's diagnostics: {"status": String, "expanded": int, "cost": int, "cells": int};
	/// empty before the first query.
	/// </summary>
	public Godot.Collections.Dictionary get_last_query()
	{
		if (LastResult is not { } result)
		{
			return new Godot.Collections.Dictionary();
		}
		return new Godot.Collections.Dictionary
		{
			["status"] = result.Status.ToString(),
			["expanded"] = result.Expanded,
			["cost"] = result.Cost,
			["cells"] = result.Cells.Length,
		};
	}

	/// <summary>
	/// The flow direction at <paramref name="position"/> towards <paramref name="goal"/>: a unit vector
	/// on the grid plane (Vector2, or Vector3 with y = 0 in 3D), or zero in the goal cell, in a cell that
	/// cannot reach the goal, or without a grid. Uses the cached field for the goal.
	/// </summary>
	public Variant get_flow_direction(Variant goal, Variant position)
	{
		if (get_dimension() == 2)
		{
			var point = position.VariantType == Variant.Type.Vector2 ? position.AsVector2() : (Vector2?)null;
			var result = point is { } p ? SampleFlow2D(goal, new[] { p }) : null;
			return result is { Length: 1 } ? result[0] : Vector2.Zero;
		}
		var point3 = position.VariantType == Variant.Type.Vector3 ? position.AsVector3() : (Vector3?)null;
		var result3 = point3 is { } p3 ? SampleFlow3D(goal, new[] { p3 }) : null;
		return result3 is { Length: 1 } ? result3[0] : Vector3.Zero;
	}

	/// <summary>
	/// Batch form for many entities sharing a goal: one field lookup and, with the native
	/// implementation, one boundary call for every position. Takes and returns PackedVector2Array in
	/// 2D and PackedVector3Array in 3D, one direction per position, in order.
	/// </summary>
	public Variant get_flow_directions(Variant goal, Variant positions)
	{
		if (get_dimension() == 2)
		{
			var points = positions.VariantType == Variant.Type.PackedVector2Array ? positions.AsVector2Array() : Array.Empty<Vector2>();
			return SampleFlow2D(goal, points) ?? new Vector2[points.Length];
		}
		var points3 = positions.VariantType == Variant.Type.PackedVector3Array ? positions.AsVector3Array() : Array.Empty<Vector3>();
		return SampleFlow3D(goal, points3) ?? new Vector3[points3.Length];
	}

	private Vector2[]? SampleFlow2D(Variant goal, Vector2[] points)
	{
		if (UsesNative)
		{
			return NativeField(goal)?.Sample2D(points);
		}
		if (Field(goal) is not { } field)
		{
			return null;
		}
		var result = new Vector2[points.Length];
		for (var i = 0; i < points.Length; i++)
		{
			result[i] = Direction2D(field, points[i]);
		}
		return result;
	}

	private Vector3[]? SampleFlow3D(Variant goal, Vector3[] points)
	{
		if (UsesNative)
		{
			return NativeField(goal)?.Sample3D(points);
		}
		if (Field(goal) is not { } field)
		{
			return null;
		}
		var result = new Vector3[points.Length];
		for (var i = 0; i < points.Length; i++)
		{
			result[i] = Direction3D(field, points[i]);
		}
		return result;
	}

	/// <summary>{"entries", "bytes", "max_entries", "max_bytes", "hits", "misses", "invalidations", "evictions"}.</summary>
	/// <summary>The stats of the cache the current implementation uses.</summary>
	public Godot.Collections.Dictionary get_flow_cache_stats() =>
		UsesNative ? Stats(NativeFlowCache) : Stats(FlowCache);

	private static Godot.Collections.Dictionary Stats<TField>(FlowFieldCache<TField> cache) where TField : class, ICachedFlowField =>
		new()
		{
			["entries"] = cache.Count,
			["bytes"] = cache.Bytes,
			["max_entries"] = cache.MaxEntries,
			["max_bytes"] = cache.MaxBytes,
			["hits"] = cache.Hits,
			["misses"] = cache.Misses,
			["invalidations"] = cache.Invalidations,
			["evictions"] = cache.Evictions,
		};

	/// <summary>Drops every cached flow field (keeps the statistics).</summary>
	public void clear_flow_cache()
	{
		_flowCache?.Clear();
		_nativeFlowCache?.Clear();
	}

	private FlowField? Field(Variant goal) =>
		GoalCell(goal) is { } goalCell ? FlowCache.Get(World!, goalCell, Policy) : null;

	private NativeFlowField? NativeField(Variant goal) =>
		GoalCell(goal) is { } goalCell ? NativeFlowCache.Get(World!, goalCell, Policy, NativeFinder().BuildFlowField) : null;

	private CellCoord? GoalCell(Variant goal)
	{
		if (World is not { } world || !IsPrepared)
		{
			return null;
		}
		var plane = goal.VariantType switch
		{
			Variant.Type.Vector2 => goal.AsVector2(),
			Variant.Type.Vector3 => new Vector2(goal.AsVector3().X, goal.AsVector3().Z),
			_ => (Vector2?)null,
		};
		return plane is { } p ? world.WorldToCell(p.X, p.Y) : null;
	}

	private Vector2 Direction2D(FlowField field, Vector2 position)
	{
		var (dx, dy) = field.DirectionAt(World!.WorldToCell(position.X, position.Y));
		return new Vector2(dx, dy).Normalized();
	}

	private Vector3 Direction3D(FlowField field, Vector3 position)
	{
		var (dx, dz) = field.DirectionAt(World!.WorldToCell(position.X, position.Z));
		return new Vector3(dx, 0, dz).Normalized();
	}

	private NativeGridPathfinder NativeFinder() =>
		_native ??= NativeGridPathfinder.Create()
			?? throw new InvalidOperationException("GridNavigationBackend: Implementation is Native but the cohors_native extension is not loaded");

	private static Vector2? PlanePoint(Variant point, int dimension) => dimension == 2
		? (point.VariantType == Variant.Type.Vector2 ? point.AsVector2() : null)
		: (point.VariantType == Variant.Type.Vector3 ? new Vector2(point.AsVector3().X, point.AsVector3().Z) : null);

	private DiagonalPolicy Policy => Profile != null ? (DiagonalPolicy)(int)Profile.Get("diagonal_policy") : DiagonalPolicy.NoCornerCutting;

	protected override Vector2[] FindPath2D(Vector2 from, Vector2 to) =>
		Search(from, to) is { } cells && World is { } world ? Path2D(world, cells, from, to) : Array.Empty<Vector2>();

	protected override Vector3[] FindPath3D(Vector3 from, Vector3 to) =>
		Search(new Vector2(from.X, from.Z), new Vector2(to.X, to.Z)) is { } cells && World is { } world ? Path3D(world, cells, from, to) : Array.Empty<Vector3>();

	private static Vector2[] Path2D(NavigationWorld world, CellCoord[] cells, Vector2 from, Vector2 to)
	{
		var path = new Vector2[Math.Max(2, cells.Length)];
		path[0] = from;
		for (var i = 1; i < cells.Length - 1; i++)
		{
			var (x, y) = world.CellToWorld(cells[i]);
			path[i] = new Vector2(x, y);
		}
		path[^1] = to;
		return path;
	}

	private static Vector3[] Path3D(NavigationWorld world, CellCoord[] cells, Vector3 from, Vector3 to)
	{
		var path = new Vector3[Math.Max(2, cells.Length)];
		path[0] = from;
		for (var i = 1; i < cells.Length - 1; i++)
		{
			var (x, z) = world.CellToWorld(cells[i]);
			path[i] = new Vector3(x, world.GetCell(cells[i]).Elevation, z);
		}
		path[^1] = to;
		return path;
	}

	private CellCoord[]? Search(Vector2 from, Vector2 to)
	{
		if (World is not { } world)
		{
			LastResult = null;
			return null;
		}
		var start = world.WorldToCell(from.X, from.Y);
		var goal = world.WorldToCell(to.X, to.Y);
		LastResult = UsesNative
			? NativeFinder().FindMany(world, new[] { (start, goal) }, Algorithm, Policy, MaxExpansions)[0]
			: _pathfinder.Find(world, start, goal, Algorithm, Policy, MaxExpansions);
		return LastResult.Found ? LastResult.Cells : null;
	}
}
