namespace Cohors.Spatial;

using System;
using Godot;

/// <summary>Which <see cref="ISpatialIndex"/> backend <see cref="SpatialHashIndex"/> uses (M3-04).</summary>
public enum SpatialIndexImplementation
{
	/// <summary>Native when the cohors_native extension is loaded, else managed.</summary>
	Auto = 0,
	/// <summary>The C# <see cref="SpatialHash"/>: the reference and the fallback.</summary>
	Managed = 1,
	/// <summary>The C++ rts_core spatial hash through the CohorsSpatialHash extension class.</summary>
	Native = 2,
}

/// <summary>
/// <see cref="ISpatialIndex"/> over the native CohorsSpatialHash (C-10, M3-04): the C++ port of
/// <see cref="SpatialHash"/>, with the same IDs, order, and totals for the same calls. Every method is
/// one call across the language boundary, and the batch forms (<see cref="SetPositions"/>,
/// <see cref="RemoveMany"/>, <see cref="QueryBatch(ReadOnlySpan{float}, ReadOnlySpan{float}, ReadOnlySpan{float}, ReadOnlySpan{long})"/>,
/// <see cref="QueryNeighbors(ReadOnlySpan{long}, float)"/>) carry a whole batch as packed arrays
/// (ADR-009); per-tick callers use them, not the single-ID methods. Argument errors throw the same
/// exceptions as <see cref="SpatialHash"/>, before the call. The buffer forms copy the native rows into
/// the caller buffers, so they still allocate the packed arrays of one call. A batch whose kept IDs
/// exceed the int32 offset range throws <see cref="InvalidOperationException"/>. Not thread-safe.
/// </summary>
public sealed class NativeSpatialIndex : ISpatialIndex
{
	public const string ClassName = "CohorsSpatialHash";

	private static readonly StringName SetCellSizeMethod = "set_cell_size";
	private static readonly StringName SetMaxResultsMethod = "set_max_results";
	private static readonly StringName InsertMethod = "insert";
	private static readonly StringName UpdateMethod = "update";
	private static readonly StringName UpsertMethod = "upsert";
	private static readonly StringName RemoveMethod = "remove";
	private static readonly StringName HasMethod = "has";
	private static readonly StringName ClearMethod = "clear";
	private static readonly StringName CountMethod = "get_count";
	private static readonly StringName CellCountMethod = "get_cell_count";
	private static readonly StringName MemoryMethod = "get_memory_bytes";
	private static readonly StringName SetPositionsMethod = "set_positions";
	private static readonly StringName RemoveManyMethod = "remove_many";
	private static readonly StringName QueryBatchMethod = "query_radius_batch";
	private static readonly StringName QueryNeighborsMethod = "query_neighbors";

	private readonly GodotObject _native;
	private float _cellSize;
	private int _maxResults;

	private NativeSpatialIndex(GodotObject native, float cellSize, int maxResults)
	{
		_native = native;
		SetCellSize(cellSize);
		MaxResults = maxResults;
	}

	/// <summary>True when the cohors_native extension, and so CohorsSpatialHash, is loaded.</summary>
	public static bool Available => ClassDB.ClassExists(ClassName);

	/// <summary>A new native index, or null when the extension is not loaded.</summary>
	public static NativeSpatialIndex? Create(float cellSize = SpatialHash.DefaultCellSize, int maxResults = SpatialHash.DefaultMaxResults)
	{
		SpatialHash.ValidCellSize(cellSize);
		SpatialHash.ValidMaxResults(maxResults);
		return Available && ClassDB.Instantiate(ClassName).AsGodotObject() is { } native
			? new NativeSpatialIndex(native, cellSize, maxResults)
			: null;
	}

	/// <summary>Calls made across the language boundary so far; batch tests and diagnostics read it.</summary>
	public long BoundaryCalls { get; private set; }

	public float CellSize => _cellSize;

	public int MaxResults
	{
		get => _maxResults;
		set
		{
			_maxResults = SpatialHash.ValidMaxResults(value);
			Call(SetMaxResultsMethod, value);
		}
	}

	public int Count => Call(CountMethod).AsInt32();

	public int CellCount => Call(CellCountMethod).AsInt32();

	public void SetCellSize(float cellSize)
	{
		_cellSize = SpatialHash.ValidCellSize(cellSize);
		Call(SetCellSizeMethod, cellSize);
	}

	/// <summary>The native estimate: capacities of the C++ buffers and maps.</summary>
	public long EstimatedBytes() => Call(MemoryMethod).AsInt64();

	public bool Insert(long id, float x, float y) => Call(InsertMethod, id, new Vector2(x, y)).AsBool();

	public bool Update(long id, float x, float y) => Call(UpdateMethod, id, new Vector2(x, y)).AsBool();

	public bool Set(long id, float x, float y) => Call(UpsertMethod, id, new Vector2(x, y)).AsBool();

	public bool Remove(long id) => Call(RemoveMethod, id).AsBool();

	public int SetPositions(ReadOnlySpan<long> ids, ReadOnlySpan<float> xs, ReadOnlySpan<float> ys)
	{
		if (xs.Length != ids.Length || ys.Length != ids.Length)
		{
			throw new ArgumentException("xs and ys must hold one value per id");
		}
		var positions = new Vector2[ids.Length];
		for (var i = 0; i < positions.Length; i++)
		{
			positions[i] = new Vector2(xs[i], ys[i]);
		}
		return Call(SetPositionsMethod, ids.ToArray(), positions).AsInt32();
	}

	/// <summary><see cref="SetPositions(ReadOnlySpan{long}, ReadOnlySpan{float}, ReadOnlySpan{float})"/> from Godot arrays, without splitting them.</summary>
	public int SetPositions(long[] ids, Vector2[] positions)
	{
		if (positions.Length != ids.Length)
		{
			throw new ArgumentException("positions must hold one value per id");
		}
		return Call(SetPositionsMethod, ids, positions).AsInt32();
	}

	public int RemoveMany(ReadOnlySpan<long> ids) => Call(RemoveManyMethod, ids.ToArray()).AsInt32();

	public bool Contains(long id) => Call(HasMethod, id).AsBool();

	public void Clear() => Call(ClearMethod);

	public int QueryRadius(float x, float y, float radius, long excludeId, Span<long> output, out int written)
	{
		var rows = Checked(Call(QueryBatchMethod, new[] { new Vector2(x, y) }, new[] { radius }, new[] { excludeId }).AsGodotDictionary());
		var ids = rows["ids"].AsInt64Array();
		written = Math.Min(ids.Length, output.Length);
		ids.AsSpan(0, written).CopyTo(output);
		return rows["totals"].AsInt32Array()[0];
	}

	public SpatialBatchResult QueryBatch(ReadOnlySpan<float> xs, ReadOnlySpan<float> ys, ReadOnlySpan<float> radii, ReadOnlySpan<long> excludeIds)
	{
		SpatialHash.ValidateBatch(xs, ys, radii, excludeIds);
		return Unpack(NativeBatch(xs, ys, radii, excludeIds));
	}

	public int QueryBatch(ReadOnlySpan<float> xs, ReadOnlySpan<float> ys, ReadOnlySpan<float> radii, ReadOnlySpan<long> excludeIds, Span<long> ids, Span<int> offsets, Span<int> totals)
	{
		SpatialHash.ValidateBatch(xs, ys, radii, excludeIds);
		SpatialHash.ValidateBuffers(xs.Length, excludeIds, ids, offsets, totals);
		return CopyRows(NativeBatch(xs, ys, radii, excludeIds), ids, offsets, totals);
	}

	public SpatialBatchResult QueryNeighbors(ReadOnlySpan<long> ids, float radius) =>
		Unpack(Call(QueryNeighborsMethod, ids.ToArray(), radius).AsGodotDictionary());

	public int QueryNeighbors(ReadOnlySpan<long> ids, float radius, Span<long> output, Span<int> offsets, Span<int> totals)
	{
		SpatialHash.ValidateBuffers(ids.Length, ids, output, offsets, totals);
		return CopyRows(Call(QueryNeighborsMethod, ids.ToArray(), radius).AsGodotDictionary(), output, offsets, totals);
	}

	/// <summary>The packed rows of one native batch, for callers that hand them on to GDScript as is.</summary>
	public Godot.Collections.Dictionary QueryNeighborsPacked(long[] ids, float radius) =>
		Call(QueryNeighborsMethod, ids, radius).AsGodotDictionary();

	/// <summary>The packed rows of one native batch; the arguments are checked as in <see cref="QueryBatch(ReadOnlySpan{float}, ReadOnlySpan{float}, ReadOnlySpan{float}, ReadOnlySpan{long})"/>.</summary>
	public Godot.Collections.Dictionary QueryBatchPacked(Vector2[] centers, float[] radii, long[] excludeIds) =>
		Call(QueryBatchMethod, centers, radii, excludeIds).AsGodotDictionary();

	private Godot.Collections.Dictionary NativeBatch(ReadOnlySpan<float> xs, ReadOnlySpan<float> ys, ReadOnlySpan<float> radii, ReadOnlySpan<long> excludeIds)
	{
		var centers = new Vector2[xs.Length];
		for (var i = 0; i < centers.Length; i++)
		{
			centers[i] = new Vector2(xs[i], ys[i]);
		}
		return Call(QueryBatchMethod, centers, radii.ToArray(), excludeIds.ToArray()).AsGodotDictionary();
	}

	private static SpatialBatchResult Unpack(Godot.Collections.Dictionary rows) =>
		new(Checked(rows)["ids"].AsInt64Array(), rows["offsets"].AsInt32Array(), rows["totals"].AsInt32Array());

	/// <summary>The rows, or an exception for the extension's error result (a batch too large for int32 offsets).</summary>
	private static Godot.Collections.Dictionary Checked(Godot.Collections.Dictionary rows) =>
		rows.TryGetValue("error", out var error) ? throw new InvalidOperationException($"CohorsSpatialHash: {error}") : rows;

	/// <summary>Copies native rows into caller buffers, with the managed backend's overflow rule per row.</summary>
	private static int CopyRows(Godot.Collections.Dictionary rows, Span<long> ids, Span<int> offsets, Span<int> totals)
	{
		var rowIds = Checked(rows)["ids"].AsInt64Array();
		var rowOffsets = rows["offsets"].AsInt32Array();
		var rowTotals = rows["totals"].AsInt32Array();
		for (var q = 0; q < rowTotals.Length; q++)
		{
			if (rowOffsets[q + 1] > ids.Length)
			{
				throw new ArgumentException("ids buffer too small: query count x MaxResults always fits", nameof(ids));
			}
			rowIds.AsSpan(rowOffsets[q], rowOffsets[q + 1] - rowOffsets[q]).CopyTo(ids[rowOffsets[q]..]);
			totals[q] = rowTotals[q];
			offsets[q + 1] = rowOffsets[q + 1];
		}
		return rowOffsets[^1];
	}

	private Variant Call(StringName method, params Variant[] args)
	{
		BoundaryCalls++;
		return _native.Call(method, args);
	}
}
