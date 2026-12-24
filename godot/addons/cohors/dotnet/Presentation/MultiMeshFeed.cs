#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using Godot;
using Cohors.Core;
using Cohors.Simulation;
using Cohors.Simulation.Hosting;

namespace Cohors.Presentation;

/// <summary>
/// GDScript handle between a <see cref="SnapshotBuffer"/> (C-13) and the MultiMesh backends (M4-05).
/// It owns the buffer and its batch writer API (<see cref="begin_tick"/>, <see cref="set_units"/>,
/// <see cref="remove_units"/>, <see cref="commit"/>), and packs the committed snapshot into the raw
/// MultiMesh buffer in one call (<see cref="pack_3d"/> / <see cref="pack_2d"/>), so the language
/// boundary is crossed once per batch (ADR-009). Presentation only reads the committed tick.
/// </summary>
[GlobalClass]
public partial class MultiMeshFeed : RefCounted
{
	private readonly SnapshotBuffer _snapshots;
	private float[] _staging = Array.Empty<float>();
	private float[] _palette = MultiMeshBatchWriter.DefaultPalette;

	public MultiMeshFeed() : this(1024) { }

	public MultiMeshFeed(int initialCapacity) => _snapshots = new SnapshotBuffer(Math.Max(1, initialCapacity));

	public SnapshotBuffer Snapshots => _snapshots;

	public void begin_tick() => _snapshots.BeginTick();

	public void commit() => _snapshots.Commit();

	/// <summary>
	/// Writes (spawns or updates) units. Arrays are parallel: packed id, simulation (x, y), facing, team, radius,
	/// visual state, height above the plane (3D y). An empty <paramref name="heights"/> puts every unit at height 0.
	/// </summary>
	public bool set_units(long[] ids, Vector2[] positions, float[] facing, int[] teams, float[] radii, int[] states, float[] heights)
	{
		var n = ids.Length;
		if (positions.Length != n || facing.Length != n || teams.Length != n || radii.Length != n || states.Length != n
			|| (heights.Length != 0 && heights.Length != n))
		{
			GD.PushError("MultiMeshFeed.set_units: parallel arrays differ in length");
			return false;
		}
		for (var i = 0; i < n; i++)
		{
			_snapshots.Set(EntityId.FromGodot(ids[i]), new SnapshotEntity(
				positions[i].X, positions[i].Y, facing[i], (ushort)teams[i], radii[i], (byte)states[i],
				heights.Length == 0 ? 0f : heights[i]));
		}
		return true;
	}

	/// <summary>
	/// Writes the driver's whole world into the snapshot in one call (M4-09): position and height, facing from the
	/// velocity (kept when the unit is nearly still), team by creation order modulo <paramref name="teams"/>,
	/// a constant radius. <paramref name="facing_sign"/> is 1 for 2D and -1 for 3D (yaw turns the other way).
	/// Brackets the write with begin_tick and commit. Returns the unit count. The snapshot is indexed by the
	/// slot of the ID, so the driver's <c>FirstIndex</c> must be small (0 for a scene with no Node entities).
	/// </summary>
	public int publish_world(SimulationDriver driver, float radius, int teams, float facing_sign)
	{
		var world = driver.World.GetSnapshot();
		var previous = _snapshots.Current;
		_snapshots.BeginTick();
		teams = Math.Max(1, teams);
		for (var i = 0; i < world.Count; i++)
		{
			var id = world.Ids[i];
			var v = world.Velocities[i];
			float facing;
			if (v.X * v.X + v.Y * v.Y > 0.0001f)
			{
				facing = MathF.Atan2(v.Y, v.X) * facing_sign;
			}
			else
			{
				facing = previous.TryGet(id, out var old) ? old.Facing : 0f;
			}
			var p = world.Positions[i];
			_snapshots.Set(id, new SnapshotEntity(p.X, p.Y, facing, (ushort)(i % teams), radius, 0, world.Heights[i]));
		}
		_snapshots.Commit();
		return world.Count;
	}

	public int remove_units(long[] ids)
	{
		var removed = 0;
		foreach (var id in ids)
		{
			if (_snapshots.Remove(EntityId.FromGodot(id))) removed++;
		}
		return removed;
	}

	/// <summary>
	/// The committed tick for Node presentation adapters (#350), as one Dictionary of packed arrays in slot order:
	/// <c>ids</c>, <c>positions</c> and <c>previous</c> (Vector3: simulation x, height, simulation y), <c>facings</c>
	/// and <c>visual_states</c>. <c>SnapshotBufferPresentation.load_states</c> reads it, so the boundary is crossed
	/// once per tick, not per entity.
	/// </summary>
	public Godot.Collections.Dictionary get_presentation_states()
	{
		var view = _snapshots.Current;
		var ids = new long[view.LiveCount];
		var positions = new Vector3[view.LiveCount];
		var previous = new Vector3[view.LiveCount];
		var facings = new float[view.LiveCount];
		var states = new int[view.LiveCount];
		var n = 0;
		var slots = view.Ids;
		for (var slot = 0; slot < slots.Length && n < ids.Length; slot++)
		{
			if (slots[slot] == 0) continue;
			ids[n] = unchecked((long)slots[slot]);
			positions[n] = new Vector3(view.X[slot], view.Height[slot], view.Y[slot]);
			previous[n] = new Vector3(view.PrevX[slot], view.PrevHeight[slot], view.PrevY[slot]);
			facings[n] = view.Facing[slot];
			states[n] = view.VisualState[slot];
			n++;
		}
		return new Godot.Collections.Dictionary
		{
			["tick"] = (long)view.Tick,
			["ids"] = ids,
			["positions"] = positions,
			["previous"] = previous,
			["facings"] = facings,
			["visual_states"] = states,
		};
	}

	public int get_live_count() => _snapshots.Current.LiveCount;

	public long get_tick() => (long)_snapshots.Tick;

	/// <summary>Team colors by team index (Godot Colors); an empty array restores the default palette.</summary>
	public void set_team_colors(Color[] colors)
	{
		if (colors.Length == 0) { _palette = MultiMeshBatchWriter.DefaultPalette; return; }
		_palette = new float[colors.Length * 4];
		for (var i = 0; i < colors.Length; i++)
		{
			_palette[i * 4] = colors[i].R; _palette[i * 4 + 1] = colors[i].G;
			_palette[i * 4 + 2] = colors[i].B; _palette[i * 4 + 3] = colors[i].A;
		}
	}

	private int _lastDropped;

	/// <summary>Entities the last pack could not fit in the capacity it was given.</summary>
	public int get_last_dropped() => _lastDropped;

	/// <summary>Packs the 3D buffer for <paramref name="capacity"/> instances; the live count is <see cref="get_live_count"/> (capped).</summary>
	public float[] pack_3d(float alpha, int capacity) => Pack(alpha, capacity, true);

	public float[] pack_2d(float alpha, int capacity) => Pack(alpha, capacity, false);

	private float[] Pack(float alpha, int capacity, bool threeD)
	{
		var stride = threeD ? MultiMeshBatchWriter.Stride3D : MultiMeshBatchWriter.Stride2D;
		var size = Math.Clamp(capacity, 0, MultiMeshBatchWriter.MaxInstances) * stride;
		if (_staging.Length != size) _staging = new float[size];
		var view = _snapshots.Current;
		if (threeD) MultiMeshBatchWriter.Write3D(view, alpha, _palette, _staging, out _lastDropped);
		else MultiMeshBatchWriter.Write2D(view, alpha, _palette, _staging, out _lastDropped);
		return _staging;
	}
}
