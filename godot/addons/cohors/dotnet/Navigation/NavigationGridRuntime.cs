#pragma warning disable IDE1006 // Contract method and signal names are snake_case so GDScript can use them.
using System;
using Godot;
using Cohors.Navigation.Grid;

namespace Cohors.Navigation;

/// <summary>
/// The runtime grid (M2-05): owns a working copy of a baked <see cref="NavigationGridResource"/>
/// and lets gameplay block, unblock, or clear areas. Each call, or each <see cref="apply_updates"/>
/// batch, bumps every changed chunk once and emits <c>chunks_changed</c> once with those chunks.
/// Areas are on the grid plane: (x, y) in 2D, (x, z) in 3D. Main thread only in M2. It is a tool
/// class so editor tool scripts (AreaScatter3D, #440) can read it in an edited scene; it has no
/// process or tree callbacks, so it changes nothing in the editor unless a script calls it.
/// </summary>
[Tool]
[GlobalClass]
[Icon("res://addons/cohors/icons/navigation_grid_runtime.svg")]
public partial class NavigationGridRuntime : Node
{
	[Signal]
	public delegate void chunks_changedEventHandler(Godot.Collections.Array<Vector2I> chunks, long revision);

	private NavigationGridResource? _grid;
	private NavigationObstacleMap? _map;

	/// <summary>The baked grid. Setting it drops all runtime obstacles.</summary>
	[Export]
	public NavigationGridResource? Grid
	{
		get => _grid;
		set
		{
			_grid = value;
			_map = null;
		}
	}

	/// <summary>The live grid for C# consumers (path and flow-field backends), or null without a grid.</summary>
	public NavigationWorld? World => Map?.World;

	private NavigationObstacleMap? Map => _map ??= _grid?.World is { } baked ? new NavigationObstacleMap(baked) : null;

	public bool has_grid() => Map != null;

	/// <summary>Drops every runtime obstacle and returns to the baked grid (revisions restart).</summary>
	public void reset()
	{
		_map = null;
	}

	public long get_revision() => (long)(Map?.Revision ?? 0UL);

	public long get_chunk_revision(Vector2I chunk) => Map?.World.ChunkRevision(new ChunkCoord(chunk.X, chunk.Y)) ?? 0;

	public bool is_blocked(Vector2I cell) => Map?.World.GetCell(new CellCoord(cell.X, cell.Y)).Blocked ?? true;

	public int cost_at(Vector2I cell) => Map?.World.GetCell(new CellCoord(cell.X, cell.Y)).Cost ?? GridCell.OutOfBounds.Cost;

	public Vector2I world_to_cell(Vector2 point)
	{
		if (Map is not { } map)
		{
			return new Vector2I(-1, -1);
		}
		var cell = map.World.WorldToCell(point.X, point.Y);
		return new Vector2I(cell.X, cell.Y);
	}

	public Vector2I chunk_of(Vector2I cell)
	{
		var chunk = Map?.World.ChunkOf(new CellCoord(cell.X, cell.Y)) ?? new ChunkCoord(-1, -1);
		return new Vector2I(chunk.X, chunk.Y);
	}

	/// <summary>Blocks (or unblocks) every cell overlapping a plane rectangle. Returns the changed chunk count.</summary>
	public int set_area_blocked(Rect2 area, bool blocked) =>
		Run(map => map.FillRect(area.Position.X, area.Position.Y, area.Size.X, area.Size.Y, Op(blocked)));

	/// <summary>Restores the baked cells overlapping a plane rectangle.</summary>
	public int clear_area(Rect2 area) =>
		Run(map => map.FillRect(area.Position.X, area.Position.Y, area.Size.X, area.Size.Y, ObstacleOp.Clear));

	public int set_circle_blocked(Vector2 center, float radius, bool blocked) =>
		Run(map => map.FillCircle(center.X, center.Y, radius, Op(blocked)));

	public int clear_circle(Vector2 center, float radius) =>
		Run(map => map.FillCircle(center.X, center.Y, radius, ObstacleOp.Clear));

	/// <summary>Cell-space form: cells in [position, end) of <paramref name="cells"/>.</summary>
	public int set_cells_blocked(Rect2I cells, bool blocked) =>
		Run(map => map.FillCells(cells.Position.X, cells.Position.Y, cells.End.X, cells.End.Y, Op(blocked)));

	public int clear_cells(Rect2I cells) =>
		Run(map => map.FillCells(cells.Position.X, cells.Position.Y, cells.End.X, cells.End.Y, ObstacleOp.Clear));

	/// <summary>
	/// Applies many updates as one: each chunk is bumped once and the signal fires once. Each entry is
	/// a Dictionary with one area, "rect" (Rect2), "cells" (Rect2i), or "center" (Vector2) plus
	/// "radius" (float), and either "blocked" (bool, default true) or "clear": true. Returns the
	/// changed chunk count; an entry without an area is an error and nothing is applied.
	/// </summary>
	public int apply_updates(Godot.Collections.Array updates)
	{
		foreach (var entry in updates)
		{
			if (entry.VariantType != Variant.Type.Dictionary || !HasArea(entry.AsGodotDictionary()))
			{
				GD.PushError($"NavigationGridRuntime.apply_updates: {entry} needs \"rect\", \"cells\", or \"center\" and \"radius\"");
				return 0;
			}
		}
		return Run(map =>
		{
			foreach (var entry in updates)
			{
				var update = entry.AsGodotDictionary();
				var op = update.TryGetValue("clear", out var clear) && clear.AsBool()
					? ObstacleOp.Clear
					: Op(!update.TryGetValue("blocked", out var blocked) || blocked.AsBool());
				if (update.TryGetValue("rect", out var rect))
				{
					var r = rect.AsRect2();
					map.FillRect(r.Position.X, r.Position.Y, r.Size.X, r.Size.Y, op);
				}
				else if (update.TryGetValue("cells", out var cells))
				{
					var c = cells.AsRect2I();
					map.FillCells(c.Position.X, c.Position.Y, c.End.X, c.End.Y, op);
				}
				else
				{
					var center = update["center"].AsVector2();
					map.FillCircle(center.X, center.Y, update["radius"].AsSingle(), op);
				}
			}
		});
	}

	private static bool HasArea(Godot.Collections.Dictionary update) =>
		update.ContainsKey("rect") || update.ContainsKey("cells") || (update.ContainsKey("center") && update.ContainsKey("radius"));

	private static ObstacleOp Op(bool blocked) => blocked ? ObstacleOp.Block : ObstacleOp.Unblock;

	private int Run(Action<NavigationObstacleMap> fill)
	{
		if (Map is not { } map)
		{
			GD.PushError("NavigationGridRuntime has no baked grid");
			return 0;
		}
		map.Begin();
		fill(map);
		var count = map.Commit();
		if (count > 0)
		{
			var chunks = new Godot.Collections.Array<Vector2I>();
			foreach (var chunk in map.ChangedChunks)
			{
				chunks.Add(new Vector2I(chunk.X, chunk.Y));
			}
			EmitSignal(SignalName.chunks_changed, chunks, (long)map.Revision);
		}
		return count;
	}
}
