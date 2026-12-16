#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using Godot;
using RTSFramework.Core;
using RTSFramework.Simulation;

namespace RTSFramework.Presentation;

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

	/// <summary>Writes (spawns or updates) units. Arrays are parallel: packed id, simulation (x, y), facing, team, radius, visual state.</summary>
	public bool set_units(long[] ids, Vector2[] positions, float[] facing, int[] teams, float[] radii, int[] states)
	{
		var n = ids.Length;
		if (positions.Length != n || facing.Length != n || teams.Length != n || radii.Length != n || states.Length != n)
		{
			GD.PushError("MultiMeshFeed.set_units: parallel arrays differ in length");
			return false;
		}
		for (var i = 0; i < n; i++)
		{
			_snapshots.Set(EntityId.FromGodot(ids[i]), new SnapshotEntity(
				positions[i].X, positions[i].Y, facing[i], (ushort)teams[i], radii[i], (byte)states[i]));
		}
		return true;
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
