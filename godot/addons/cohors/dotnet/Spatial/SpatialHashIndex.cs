#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using System;
using Godot;

namespace Cohors.Spatial;

/// <summary>
/// GDScript facade over an <see cref="ISpatialIndex"/> backend (C-10, M3-03): the C++
/// <see cref="NativeSpatialIndex"/> (M3-04) when the cohors_native extension is loaded, else the C#
/// <see cref="SpatialHash"/>; <see cref="Implementation"/> selects one. Both give the same IDs in the same
/// order. Positions are simulation-plane
/// <c>Vector2</c>s (2D: x, y; 3D: x, z, as the spatial adapter's <c>get_sim_position</c>), IDs are packed
/// <c>EntityId</c> ints. Bulk calls take and return packed arrays and cross the boundary once per batch
/// (ADR-009).
///
/// Batch results are a Dictionary in compressed rows: <c>ids</c> (PackedInt64Array), <c>offsets</c>
/// (PackedInt32Array, one more than the query count; query i is <c>ids[offsets[i]..offsets[i + 1])</c>),
/// and <c>totals</c> (PackedInt32Array, matches before the <see cref="MaxResults"/> cap). A malformed
/// batch returns <c>{"error": message}</c> and pushes an error.
/// </summary>
[GlobalClass]
public partial class SpatialHashIndex : RefCounted
{
	private ISpatialIndex _index;
	private SpatialIndexImplementation _implementation;
	private int _lastTotal;

	public SpatialHashIndex()
	{
		_index = (ISpatialIndex?)NativeSpatialIndex.Create() ?? new SpatialHash();
		_implementation = SpatialIndexImplementation.Auto;
	}

	/// <summary>A facade over another backend, for C# callers and backend equivalence tests.</summary>
	public SpatialHashIndex(ISpatialIndex backend)
	{
		_index = backend ?? throw new ArgumentNullException(nameof(backend));
		_implementation = backend is NativeSpatialIndex ? SpatialIndexImplementation.Native : SpatialIndexImplementation.Managed;
	}

	/// <summary>
	/// Managed (C#), native (C++), or auto (native when the extension is loaded; the default). M3-04.
	/// Switching backends keeps <see cref="CellSize"/> and <see cref="MaxResults"/> and works only while
	/// the index is empty (set it before the first insert); otherwise, or when Native is asked for without
	/// the extension, it pushes an error and changes nothing.
	/// </summary>
	[Export]
	public SpatialIndexImplementation Implementation
	{
		get => _implementation;
		set
		{
			var useNative = value switch
			{
				SpatialIndexImplementation.Native => true,
				SpatialIndexImplementation.Managed => false,
				_ => NativeSpatialIndex.Available,
			};
			if (useNative == _index is NativeSpatialIndex)
			{
				_implementation = value;
				return;
			}
			if (_index.Count > 0)
			{
				GD.PushError($"SpatialHashIndex: set Implementation while the index is empty (it holds {_index.Count} IDs)");
				return;
			}
			ISpatialIndex? backend = useNative
				? NativeSpatialIndex.Create(_index.CellSize, _index.MaxResults)
				: new SpatialHash(_index.CellSize, _index.MaxResults);
			if (backend == null)
			{
				GD.PushError("SpatialHashIndex: Implementation is Native but the cohors_native extension is not loaded");
				return;
			}
			_index = backend;
			_implementation = value;
		}
	}

	/// <summary>"native" or "managed": the backend queries run on.</summary>
	public string get_implementation() => _index is NativeSpatialIndex ? "native" : "managed";

	/// <summary>Cell edge in simulation units. Changing it rehashes every stored point.</summary>
	[Export]
	public float CellSize
	{
		get => _index.CellSize;
		set
		{
			if (float.IsFinite(value) && value > 0f)
			{
				_index.SetCellSize(value);
			}
			else
			{
				GD.PushError($"SpatialHashIndex: cell size must be finite and > 0, got {value}");
			}
		}
	}

	/// <summary>Result cap per query: the nearest IDs are kept, <c>totals</c> reports the rest.</summary>
	[Export]
	public int MaxResults
	{
		get => _index.MaxResults;
		set
		{
			if (value >= 1)
			{
				_index.MaxResults = value;
			}
			else
			{
				GD.PushError($"SpatialHashIndex: max results must be >= 1, got {value}");
			}
		}
	}

	/// <summary>The backend, for C# callers.</summary>
	public ISpatialIndex Index => _index;

	public bool insert(long id, Vector2 position) => _index.Insert(id, position.X, position.Y);

	public bool update(long id, Vector2 position) => _index.Update(id, position.X, position.Y);

	public bool remove(long id) => _index.Remove(id);

	public bool has(long id) => _index.Contains(id);

	public void clear() => _index.Clear();

	public int get_count() => _index.Count;

	/// <summary>Inserts or moves every ID (upsert); returns how many were accepted. -1 if the lengths differ.</summary>
	public int set_positions(long[] ids, Vector2[] positions)
	{
		if (ids.Length != positions.Length)
		{
			GD.PushError("SpatialHashIndex.set_positions: ids and positions must have the same length");
			return -1;
		}
		if (_index is NativeSpatialIndex native)
		{
			return native.SetPositions(ids, positions);
		}
		var xs = new float[ids.Length];
		var ys = new float[ids.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			xs[i] = positions[i].X;
			ys[i] = positions[i].Y;
		}
		return _index.SetPositions(ids, xs, ys);
	}

	/// <summary>Removes every listed ID; returns how many were stored.</summary>
	public int remove_many(long[] ids) => _index.RemoveMany(ids);

	/// <summary>IDs within <paramref name="radius"/> (inclusive), nearest first; exclude_id 0 excludes nothing.</summary>
	public long[] query_radius(Vector2 center, float radius, long exclude_id)
	{
		// The cap can be large; no query returns more than the stored IDs.
		var output = new long[Math.Min(_index.MaxResults, _index.Count)];
		_lastTotal = _index.QueryRadius(center.X, center.Y, radius, exclude_id, output, out var written);
		return written == output.Length ? output : output[..written];
	}

	/// <summary>Matches found by the last <see cref="query_radius"/> before the cap.</summary>
	public int get_last_total() => _lastTotal;

	/// <summary>
	/// One call for many queries. <paramref name="radii"/> holds one radius or one per centre;
	/// <paramref name="exclude_ids"/> is empty or one per centre.
	/// </summary>
	public Godot.Collections.Dictionary query_radius_batch(Vector2[] centers, float[] radii, long[] exclude_ids)
	{
		if (radii.Length != 1 && radii.Length != centers.Length)
		{
			return Error("radii must hold one value or one per centre");
		}
		if (exclude_ids.Length != 0 && exclude_ids.Length != centers.Length)
		{
			return Error("exclude_ids must be empty or hold one per centre");
		}
		if (_index is NativeSpatialIndex native)
		{
			return native.QueryBatchPacked(centers, radii, exclude_ids);
		}
		var xs = new float[centers.Length];
		var ys = new float[centers.Length];
		for (var i = 0; i < centers.Length; i++)
		{
			xs[i] = centers[i].X;
			ys[i] = centers[i].Y;
		}
		return Pack(_index.QueryBatch(xs, ys, radii.Length == 0 ? new[] { 0f } : radii, exclude_ids));
	}

	/// <summary>Neighbours of stored IDs, each row excluding its own ID (the separation query).</summary>
	public Godot.Collections.Dictionary query_neighbors(long[] ids, float radius) =>
		_index is NativeSpatialIndex native ? native.QueryNeighborsPacked(ids, radius) : Pack(_index.QueryNeighbors(ids, radius));

	/// <summary>Approximate managed bytes held by the index (<see cref="ISpatialIndex.EstimatedBytes"/>).</summary>
	public long get_memory_bytes() => _index.EstimatedBytes();

	public Godot.Collections.Dictionary get_stats() => new()
	{
		{ "count", _index.Count },
		{ "cells", _index.CellCount },
		{ "cell_size", _index.CellSize },
		{ "max_results", _index.MaxResults },
		{ "memory_bytes", _index.EstimatedBytes() },
		{ "implementation", get_implementation() },
	};

	/// <summary>
	/// Calls the native backend has made across the C#/C++ boundary (0 for managed); reading it does not
	/// cross. Each batch method adds one, whatever the batch size; <see cref="get_stats"/> adds three.
	/// </summary>
	public long get_boundary_calls() => _index is NativeSpatialIndex native ? native.BoundaryCalls : 0;

	private static Godot.Collections.Dictionary Pack(SpatialBatchResult result) => new()
	{
		{ "ids", result.Ids },
		{ "offsets", result.Offsets },
		{ "totals", result.Totals },
	};

	private static Godot.Collections.Dictionary Error(string message)
	{
		GD.PushError($"SpatialHashIndex.query_radius_batch: {message}");
		return new Godot.Collections.Dictionary { { "error", message } };
	}
}
