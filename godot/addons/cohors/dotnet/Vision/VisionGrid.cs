#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using System;
using Godot;
using RTSFramework.Core;
using RTSFramework.Navigation.Grid;

namespace RTSFramework.Vision;

/// <summary>
/// GDScript facade over <see cref="IVisionBackend"/> (C-15, M5-03). It owns one backend and its own
/// <see cref="NavigationWorld"/> for geometry, so blockers are set here and never touch navigation
/// data. Everything crosses the boundary as packed arrays, once per batch (ADR-009): viewers and
/// targets as parallel arrays of packed <c>EntityId</c>s, teams, positions (simulation plane: x, y; x, z
/// in 3D) and radii; results as a Dictionary of E-07 batches; the fog as one byte per cell.
/// </summary>
[GlobalClass]
public partial class VisionGrid : RefCounted
{
	private readonly IVisionBackend _backend = new GridVisionBackend();
	private NavigationWorld? _world;

	public int width_cells => _backend.WidthCells;
	public int height_cells => _backend.HeightCells;
	public int team_count => _backend.TeamCount;

	/// <summary>Builds a width × height grid of <paramref name="cell_size"/> world units from <paramref name="origin"/>; clears all state. False on bad arguments.</summary>
	public bool configure(int width, int height, float cell_size, Vector2 origin, int teams)
	{
		if (width < 1 || height < 1 || !(cell_size > 0f) || !float.IsFinite(cell_size) || teams < 1 || teams > ushort.MaxValue
			|| !float.IsFinite(origin.X) || !float.IsFinite(origin.Y))
		{
			GD.PushError("VisionGrid.configure: needs width, height, cell_size and teams above zero and a finite origin");
			return false;
		}
		_world = new NavigationWorld(width, height, cell_size, 16, origin.X, origin.Y);
		_backend.Configure(_world, teams);
		return true;
	}

	/// <summary>Marks cells (x, y as a Vector2 of whole numbers) as sight blockers (walls) or clears them; out-of-grid cells are ignored. Returns how many were applied.</summary>
	public int set_blocked(Vector2[] cells, bool blocked)
	{
		if (_world == null)
		{
			return 0;
		}
		var applied = 0;
		foreach (var c in cells)
		{
			var x = (int)MathF.Floor(c.X);
			var y = (int)MathF.Floor(c.Y);
			if (x >= 0 && y >= 0 && x < _world.WidthCells && y < _world.HeightCells)
			{
				_world.SetBlocked(new CellCoord(x, y), blocked);
				applied++;
			}
		}
		_backend.SyncBlockers(_world);
		return applied;
	}

	/// <summary>Adds or updates viewers from parallel arrays; returns how many were accepted. A size mismatch accepts none.</summary>
	public int update_viewers(long[] ids, int[] teams, Vector2[] positions, float[] radii)
	{
		if (_world == null || ids.Length != teams.Length || ids.Length != positions.Length || ids.Length != radii.Length)
		{
			return 0;
		}
		var viewers = new VisionViewer[ids.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			// A negative team maps to ushort.MaxValue, which the backend rejects.
			var team = teams[i] < 0 ? ushort.MaxValue : (ushort)Math.Min(teams[i], ushort.MaxValue);
			viewers[i] = new VisionViewer(EntityId.FromGodot(ids[i]), team, positions[i].X, positions[i].Y, radii[i]);
		}
		return _backend.UpdateViewers(viewers);
	}

	public void remove_viewers(long[] ids)
	{
		foreach (var id in ids)
		{
			_backend.RemoveViewer(EntityId.FromGodot(id));
		}
	}

	/// <summary>Adds or updates tracked entities (their reveal and hide is reported per team); returns how many were accepted.</summary>
	public int update_targets(long[] ids, Vector2[] positions)
	{
		if (_world == null || ids.Length != positions.Length)
		{
			return 0;
		}
		var targets = new VisionTarget[ids.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			targets[i] = new VisionTarget(EntityId.FromGodot(ids[i]), positions[i].X, positions[i].Y);
		}
		return _backend.UpdateTargets(targets);
	}

	public void remove_targets(long[] ids)
	{
		foreach (var id in ids)
		{
			_backend.RemoveTarget(EntityId.FromGodot(id));
		}
	}

	/// <summary>
	/// Recomputes visibility and returns the E-07 batch: <c>tick</c>, <c>vision_changed</c> (per team:
	/// <c>team</c>, <c>revealed</c> and <c>hidden</c> cell indices y * width + x, <c>newly_explored</c>),
	/// <c>entity_revealed</c> and <c>entity_hidden</c> (per team: <c>team</c>, <c>ids</c>). Empty arrays when nothing changed.
	/// </summary>
	public Godot.Collections.Dictionary compute(long tick)
	{
		var result = new Godot.Collections.Dictionary
		{
			["tick"] = tick,
			["vision_changed"] = new Godot.Collections.Array(),
			["entity_revealed"] = new Godot.Collections.Array(),
			["entity_hidden"] = new Godot.Collections.Array(),
		};
		if (_world == null)
		{
			return result;
		}
		var batch = _backend.Compute((ulong)Math.Max(0, tick));
		var changes = (Godot.Collections.Array)result["vision_changed"];
		foreach (var c in batch.VisionChanged)
		{
			changes.Add(new Godot.Collections.Dictionary
			{
				["team"] = (int)c.Team,
				["revealed"] = c.RevealedCells,
				["hidden"] = c.HiddenCells,
				["newly_explored"] = c.NewlyExploredCount,
			});
		}
		AddEntities((Godot.Collections.Array)result["entity_revealed"], batch.EntityRevealed);
		AddEntities((Godot.Collections.Array)result["entity_hidden"], batch.EntityHidden);
		return result;
	}

	private static void AddEntities(Godot.Collections.Array into, System.Collections.Generic.IReadOnlyList<EntityRevealed> events)
	{
		foreach (var e in events)
		{
			into.Add(Row(e.Team, e.Entities));
		}
	}

	private static void AddEntities(Godot.Collections.Array into, System.Collections.Generic.IReadOnlyList<EntityHidden> events)
	{
		foreach (var e in events)
		{
			into.Add(Row(e.Team, e.Entities));
		}
	}

	private static Godot.Collections.Dictionary Row(ushort team, EntityId[] entities)
	{
		var ids = new long[entities.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			ids[i] = entities[i].ToGodot();
		}
		return new Godot.Collections.Dictionary { ["team"] = (int)team, ["ids"] = ids };
	}

	public bool is_visible(int team, Vector2I cell) =>
		team >= 0 && team < _backend.TeamCount && _backend.IsVisible((ushort)team, new CellCoord(cell.X, cell.Y));

	public bool is_explored(int team, Vector2I cell) =>
		team >= 0 && team < _backend.TeamCount && _backend.IsExplored((ushort)team, new CellCoord(cell.X, cell.Y));

	public bool is_entity_visible(int team, long id) =>
		team >= 0 && team < _backend.TeamCount && _backend.IsEntityVisible((ushort)team, EntityId.FromGodot(id));

	/// <summary>
	/// One byte per cell for a team, row by row: 0 unseen, 1 explored but not visible, 2 visible now.
	/// The fog texture is painted from this, so it always matches the backend state.
	/// </summary>
	public byte[] get_state_bytes(int team)
	{
		var bytes = new byte[_backend.WidthCells * _backend.HeightCells];
		if (team < 0 || team >= _backend.TeamCount)
		{
			return bytes;
		}
		for (var y = 0; y < _backend.HeightCells; y++)
		{
			for (var x = 0; x < _backend.WidthCells; x++)
			{
				var cell = new CellCoord(x, y);
				bytes[y * _backend.WidthCells + x] = _backend.IsVisible((ushort)team, cell) ? (byte)2
					: _backend.IsExplored((ushort)team, cell) ? (byte)1 : (byte)0;
			}
		}
		return bytes;
	}

	/// <summary>
	/// RGBA8 pixels (4 bytes per cell, row by row) of one fog layer for a team: <paramref name="color"/>
	/// where the cell's state (see <see cref="get_state_bytes"/>) is at least <paramref name="min_state"/>
	/// (1 = explored or visible, 2 = visible now), transparent elsewhere. The VisionManager turns each
	/// layer into one image, so the fog costs two textures however many units there are.
	/// </summary>
	public byte[] get_layer_pixels(int team, int min_state, Color color)
	{
		var state = get_state_bytes(team);
		var pixels = new byte[state.Length * 4];
		var r = (byte)Math.Round(Math.Clamp(color.R, 0f, 1f) * 255f);
		var g = (byte)Math.Round(Math.Clamp(color.G, 0f, 1f) * 255f);
		var b = (byte)Math.Round(Math.Clamp(color.B, 0f, 1f) * 255f);
		var a = (byte)Math.Round(Math.Clamp(color.A, 0f, 1f) * 255f);
		for (var i = 0; i < state.Length; i++)
		{
			if (state[i] >= min_state)
			{
				pixels[i * 4] = r;
				pixels[i * 4 + 1] = g;
				pixels[i * 4 + 2] = b;
				pixels[i * 4 + 3] = a;
			}
		}
		return pixels;
	}
}
