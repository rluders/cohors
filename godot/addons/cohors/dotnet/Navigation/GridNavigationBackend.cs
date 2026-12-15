#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using Godot;
using RTSFramework.Navigation.Grid;

namespace RTSFramework.Navigation;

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
public partial class GridNavigationBackend : NavigationBackend
{
	private readonly GridPathfinder _pathfinder = new();

	/// <summary>The live grid; takes precedence over <see cref="Grid"/>.</summary>
	[Export]
	public NavigationGridRuntime? Runtime { get; set; }

	/// <summary>A baked grid, used as is when there is no runtime.</summary>
	[Export]
	public NavigationGridResource? Grid { get; set; }

	[Export]
	public GridSearchAlgorithm Algorithm { get; set; } = GridSearchAlgorithm.AStar;

	/// <summary>Expanded cells after which a query gives up (status BudgetExceeded).</summary>
	[Export]
	public int MaxExpansions { get; set; } = 100_000;

	/// <summary>The result of the last query, for diagnostics; null before the first.</summary>
	public GridPathResult? LastResult { get; private set; }

	public NavigationWorld? World => Runtime?.World ?? Grid?.World;

	public override Variant get_revision() => (long)(World?.Revision ?? 0UL);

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

	protected override Vector2[] FindPath2D(Vector2 from, Vector2 to)
	{
		if (Search(from, to) is not { } cells || World is not { } world)
		{
			return Array.Empty<Vector2>();
		}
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

	protected override Vector3[] FindPath3D(Vector3 from, Vector3 to)
	{
		if (Search(new Vector2(from.X, from.Z), new Vector2(to.X, to.Z)) is not { } cells || World is not { } world)
		{
			return Array.Empty<Vector3>();
		}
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
		var policy = Profile != null ? (DiagonalPolicy)(int)Profile.Get("diagonal_policy") : DiagonalPolicy.NoCornerCutting;
		LastResult = _pathfinder.Find(world, world.WorldToCell(from.X, from.Y), world.WorldToCell(to.X, to.Y), Algorithm, policy, MaxExpansions);
		return LastResult.Found ? LastResult.Cells : null;
	}
}
