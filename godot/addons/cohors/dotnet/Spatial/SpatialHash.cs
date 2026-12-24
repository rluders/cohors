namespace Cohors.Spatial;

using System;
using System.Collections.Generic;
using Cohors.Core;

/// <summary>
/// Uniform spatial hash (C-10, M3-03, ADR-007): the C# interim <see cref="ISpatialIndex"/>.
///
/// Each stored point lives in exactly one cell, <c>(floor(x / CellSize), floor(y / CellSize))</c>, so a
/// point on a cell boundary belongs to the cell on its positive side and is never stored twice. A radius
/// query visits every cell its bounding square overlaps (or, when that is more cells than are occupied,
/// the occupied cells) and keeps the points that pass the inclusive distance test in double precision.
/// The test also requires <c>|dx| &lt;= r</c> and <c>|dy| &lt;= r</c>, and the visited cell range is widened
/// by a few ULPs so that a point that passes always lies in a visited cell, whatever the cell size (see
/// the normative rules in <c>docs/spatial-index.md</c>).
///
/// Storage is dense: slot arrays for ID, position, cell, and position within the cell's list, an ID →
/// slot map, and a cell → slot list map with swap-removal. Nothing depends on dictionary or insertion
/// order: results are sorted by (squared distance, unsigned packed ID). Not thread-safe.
/// </summary>
public sealed class SpatialHash : ISpatialIndex
{
	public const float DefaultCellSize = 4f;
	public const int DefaultMaxResults = 32;

	private readonly Dictionary<long, int> _slotById = new();
	private readonly Dictionary<long, List<int>> _cells = new();
	private readonly Stack<List<int>> _spareLists = new();
	private readonly Stack<int> _freeSlots = new();
	private long[] _ids = new long[16];
	private float[] _xs = new float[16];
	private float[] _ys = new float[16];
	private long[] _cellOf = new long[16];
	private int[] _indexInCell = new int[16];
	private int _slotCount;
	private Match[] _scratch = new Match[64];
	private float _cellSize;
	private int _maxResults;

	public SpatialHash(float cellSize = DefaultCellSize, int maxResults = DefaultMaxResults)
	{
		_cellSize = ValidCellSize(cellSize);
		_maxResults = ValidMaxResults(maxResults);
	}

	public float CellSize => _cellSize;

	public int MaxResults
	{
		get => _maxResults;
		set => _maxResults = ValidMaxResults(value);
	}

	public int Count => _slotById.Count;

	public int CellCount => _cells.Count;

	public void SetCellSize(float cellSize)
	{
		var size = ValidCellSize(cellSize);
		if (size == _cellSize)
		{
			return;
		}
		_cellSize = size;
		foreach (var list in _cells.Values)
		{
			list.Clear();
			_spareLists.Push(list);
		}
		_cells.Clear();
		foreach (var slot in _slotById.Values)
		{
			AddToCell(slot, CellKey(_xs[slot], _ys[slot]));
		}
	}

	public bool Insert(long id, float x, float y)
	{
		if (!ValidId(id) || !float.IsFinite(x) || !float.IsFinite(y) || _slotById.ContainsKey(id))
		{
			return false;
		}
		var slot = _freeSlots.Count > 0 ? _freeSlots.Pop() : NewSlot();
		_ids[slot] = id;
		_xs[slot] = x;
		_ys[slot] = y;
		_slotById[id] = slot;
		AddToCell(slot, CellKey(x, y));
		return true;
	}

	public bool Update(long id, float x, float y)
	{
		if (!float.IsFinite(x) || !float.IsFinite(y) || !_slotById.TryGetValue(id, out var slot))
		{
			return false;
		}
		_xs[slot] = x;
		_ys[slot] = y;
		var key = CellKey(x, y);
		if (key != _cellOf[slot])
		{
			RemoveFromCell(slot);
			AddToCell(slot, key);
		}
		return true;
	}

	public bool Set(long id, float x, float y) => _slotById.ContainsKey(id) ? Update(id, x, y) : Insert(id, x, y);

	public bool Remove(long id)
	{
		if (!_slotById.Remove(id, out var slot))
		{
			return false;
		}
		RemoveFromCell(slot);
		_ids[slot] = 0;
		_freeSlots.Push(slot);
		return true;
	}

	public int SetPositions(ReadOnlySpan<long> ids, ReadOnlySpan<float> xs, ReadOnlySpan<float> ys)
	{
		if (xs.Length != ids.Length || ys.Length != ids.Length)
		{
			throw new ArgumentException("xs and ys must hold one value per id");
		}
		var accepted = 0;
		for (var i = 0; i < ids.Length; i++)
		{
			accepted += Set(ids[i], xs[i], ys[i]) ? 1 : 0;
		}
		return accepted;
	}

	public int RemoveMany(ReadOnlySpan<long> ids)
	{
		var removed = 0;
		foreach (var id in ids)
		{
			removed += Remove(id) ? 1 : 0;
		}
		return removed;
	}

	public bool Contains(long id) => _slotById.ContainsKey(id);

	public bool TryGetPosition(long id, out float x, out float y)
	{
		if (_slotById.TryGetValue(id, out var slot))
		{
			x = _xs[slot];
			y = _ys[slot];
			return true;
		}
		x = y = 0f;
		return false;
	}

	public void Clear()
	{
		foreach (var list in _cells.Values)
		{
			list.Clear();
			_spareLists.Push(list);
		}
		_cells.Clear();
		_slotById.Clear();
		_freeSlots.Clear();
		_slotCount = 0;
	}

	public int QueryRadius(float x, float y, float radius, long excludeId, Span<long> output, out int written)
	{
		var total = Collect(x, y, radius, excludeId);
		written = Math.Min(Math.Min(total, _maxResults), output.Length);
		for (var i = 0; i < written; i++)
		{
			output[i] = _scratch[i].Id;
		}
		return total;
	}

	/// <summary>Convenience form of <see cref="QueryRadius"/> that allocates its result.</summary>
	public long[] QueryRadius(float x, float y, float radius, long excludeId = 0)
	{
		var output = new long[Math.Min(Collect(x, y, radius, excludeId), _maxResults)];
		for (var i = 0; i < output.Length; i++)
		{
			output[i] = _scratch[i].Id;
		}
		return output;
	}

	public SpatialBatchResult QueryBatch(ReadOnlySpan<float> xs, ReadOnlySpan<float> ys, ReadOnlySpan<float> radii, ReadOnlySpan<long> excludeIds)
	{
		ValidateBatch(xs, ys, radii, excludeIds);
		var count = xs.Length;
		var offsets = new int[count + 1];
		var totals = new int[count];
		var ids = new List<long>(count * Math.Min(_maxResults, 8));
		for (var q = 0; q < count; q++)
		{
			var radius = radii.Length == 1 ? radii[0] : radii[q];
			totals[q] = Collect(xs[q], ys[q], radius, excludeIds.Length == 0 ? 0 : excludeIds[q]);
			var kept = Math.Min(totals[q], _maxResults);
			for (var i = 0; i < kept; i++)
			{
				ids.Add(_scratch[i].Id);
			}
			offsets[q + 1] = ids.Count;
		}
		return new SpatialBatchResult(ids.ToArray(), offsets, totals);
	}

	public int QueryBatch(ReadOnlySpan<float> xs, ReadOnlySpan<float> ys, ReadOnlySpan<float> radii, ReadOnlySpan<long> excludeIds, Span<long> ids, Span<int> offsets, Span<int> totals)
	{
		ValidateBatch(xs, ys, radii, excludeIds);
		ValidateBuffers(xs.Length, excludeIds, ids, offsets, totals);
		var written = 0;
		for (var q = 0; q < xs.Length; q++)
		{
			var radius = radii.Length == 1 ? radii[0] : radii[q];
			var total = Collect(xs[q], ys[q], radius, excludeIds.Length == 0 ? 0 : excludeIds[q]);
			WriteRow(q, total, ids, offsets, totals, ref written);
		}
		return written;
	}

	/// <summary>
	/// Neighbours of stored IDs (the separation slice): query <c>i</c> is centred on <c>ids[i]</c>'s
	/// stored position and excludes <c>ids[i]</c> itself. A missing ID gives an empty row.
	/// </summary>
	public SpatialBatchResult QueryNeighbors(ReadOnlySpan<long> ids, float radius)
	{
		var offsets = new int[ids.Length + 1];
		var totals = new int[ids.Length];
		var output = new List<long>(ids.Length * Math.Min(_maxResults, 8));
		for (var q = 0; q < ids.Length; q++)
		{
			totals[q] = CollectNeighbors(ids[q], radius);
			var kept = Math.Min(totals[q], _maxResults);
			for (var i = 0; i < kept; i++)
			{
				output.Add(_scratch[i].Id);
			}
			offsets[q + 1] = output.Count;
		}
		return new SpatialBatchResult(output.ToArray(), offsets, totals);
	}

	public int QueryNeighbors(ReadOnlySpan<long> ids, float radius, Span<long> output, Span<int> offsets, Span<int> totals)
	{
		ValidateBuffers(ids.Length, ids, output, offsets, totals);
		var written = 0;
		for (var q = 0; q < ids.Length; q++)
		{
			WriteRow(q, CollectNeighbors(ids[q], radius), output, offsets, totals, ref written);
		}
		return written;
	}

	/// <summary>
	/// Slot arrays, both maps, the cell lists, the free stacks, and the query scratch buffer, by retained
	/// capacity (a cleared map keeps its arrays); an estimate, not an exact heap measurement.
	/// </summary>
	public long EstimatedBytes()
	{
		const int mapSlot = 28; // Dictionary<long, int|ref>: a 24-byte entry and a 4-byte bucket per slot.
		const int listObject = 32;
		long bytes = (long)_ids.Length * (sizeof(long) + sizeof(float) * 2 + sizeof(long) + sizeof(int));
		// EnsureCapacity(0) reports the current capacity without changing it.
		bytes += (long)(_slotById.EnsureCapacity(0) + _cells.EnsureCapacity(0)) * mapSlot;
		foreach (var list in _cells.Values)
		{
			bytes += listObject + (long)list.Capacity * sizeof(int);
		}
		foreach (var list in _spareLists)
		{
			bytes += listObject + (long)list.Capacity * sizeof(int);
		}
		bytes += (long)_spareLists.EnsureCapacity(0) * IntPtr.Size;
		bytes += (long)_freeSlots.EnsureCapacity(0) * sizeof(int);
		bytes += (long)_scratch.Length * 16;
		return bytes;
	}

	private int CollectNeighbors(long id, float radius) =>
		_slotById.TryGetValue(id, out var slot) ? Collect(_xs[slot], _ys[slot], radius, id) : 0;

	/// <summary>Copies the kept part of the scratch buffer into row <paramref name="q"/> of caller buffers.</summary>
	private void WriteRow(int q, int total, Span<long> ids, Span<int> offsets, Span<int> totals, ref int written)
	{
		var kept = Math.Min(total, _maxResults);
		if (written + kept > ids.Length)
		{
			throw new ArgumentException("ids buffer too small: query count x MaxResults always fits", nameof(ids));
		}
		for (var i = 0; i < kept; i++)
		{
			ids[written + i] = _scratch[i].Id;
		}
		written += kept;
		totals[q] = total;
		offsets[q + 1] = written;
	}

	internal static void ValidateBatch(ReadOnlySpan<float> xs, ReadOnlySpan<float> ys, ReadOnlySpan<float> radii, ReadOnlySpan<long> excludeIds)
	{
		if (ys.Length != xs.Length)
		{
			throw new ArgumentException("xs and ys must have the same length");
		}
		if (radii.Length != 1 && radii.Length != xs.Length)
		{
			throw new ArgumentException("radii must hold one value or one per query");
		}
		if (excludeIds.Length != 0 && excludeIds.Length != xs.Length)
		{
			throw new ArgumentException("excludeIds must be empty or hold one per query");
		}
	}

	/// <summary>
	/// Checks the caller buffers of a buffer-form batch: sizes, and that the <paramref name="ids"/> output
	/// does not overlap <paramref name="inputIds"/> (an earlier row would overwrite a later row's input).
	/// </summary>
	internal static void ValidateBuffers(int count, ReadOnlySpan<long> inputIds, Span<long> ids, Span<int> offsets, Span<int> totals)
	{
		if (offsets.Length < count + 1 || totals.Length < count)
		{
			throw new ArgumentException("offsets must hold query count + 1 entries and totals query count");
		}
		if (inputIds.Overlaps(ids))
		{
			throw new ArgumentException("the ids output must not overlap the input ids", nameof(ids));
		}
		offsets[0] = 0;
	}

	/// <summary>Fills the scratch buffer with every match, sorted; returns the match count.</summary>
	private int Collect(float x, float y, float radius, long excludeId)
	{
		if (!float.IsFinite(x) || !float.IsFinite(y) || !(radius >= 0f) || _slotById.Count == 0)
		{
			return 0;
		}
		double r = radius;
		double r2 = r * r;
		// The rounded dx = px - x can be <= r while the exact distance is slightly above r, so the cell
		// range is widened by a few ULPs: BitIncrement(r) exceeds r * (1 + 2^-53), the largest exact
		// |px - x| that rounds to <= r, and the outer step covers the rounding of x +/- that bound.
		var reach = Math.BitIncrement(r);
		long cx0 = CellIndex(Math.BitDecrement(x - reach)), cx1 = CellIndex(Math.BitIncrement(x + reach));
		long cy0 = CellIndex(Math.BitDecrement(y - reach)), cy1 = CellIndex(Math.BitIncrement(y + reach));
		var found = 0;
		if ((double)(cx1 - cx0 + 1) * (cy1 - cy0 + 1) > _cells.Count)
		{
			foreach (var (key, list) in _cells)
			{
				var cx = key >> 32;
				var cy = (long)(int)(uint)key;
				if (cx >= cx0 && cx <= cx1 && cy >= cy0 && cy <= cy1)
				{
					found = Scan(list, x, y, r, r2, excludeId, found);
				}
			}
		}
		else
		{
			for (var cy = cy0; cy <= cy1; cy++)
			{
				for (var cx = cx0; cx <= cx1; cx++)
				{
					if (_cells.TryGetValue(Key(cx, cy), out var list))
					{
						found = Scan(list, x, y, r, r2, excludeId, found);
					}
				}
			}
		}
		if (found > 1)
		{
			Array.Sort(_scratch, 0, found);
		}
		return found;
	}

	private int Scan(List<int> list, double x, double y, double r, double r2, long excludeId, int found)
	{
		foreach (var slot in list)
		{
			var dx = _xs[slot] - x;
			var dy = _ys[slot] - y;
			if (Math.Abs(dx) > r || Math.Abs(dy) > r)
			{
				continue;
			}
			var d2 = dx * dx + dy * dy;
			if (d2 > r2 || _ids[slot] == excludeId)
			{
				continue;
			}
			if (found == _scratch.Length)
			{
				Array.Resize(ref _scratch, found * 2);
			}
			_scratch[found++] = new Match(d2, _ids[slot]);
		}
		return found;
	}

	private int NewSlot()
	{
		if (_slotCount == _ids.Length)
		{
			var size = _ids.Length * 2;
			Array.Resize(ref _ids, size);
			Array.Resize(ref _xs, size);
			Array.Resize(ref _ys, size);
			Array.Resize(ref _cellOf, size);
			Array.Resize(ref _indexInCell, size);
		}
		return _slotCount++;
	}

	private void AddToCell(int slot, long key)
	{
		if (!_cells.TryGetValue(key, out var list))
		{
			list = _spareLists.Count > 0 ? _spareLists.Pop() : new List<int>(4);
			_cells[key] = list;
		}
		_cellOf[slot] = key;
		_indexInCell[slot] = list.Count;
		list.Add(slot);
	}

	private void RemoveFromCell(int slot)
	{
		var key = _cellOf[slot];
		var list = _cells[key];
		var index = _indexInCell[slot];
		var last = list.Count - 1;
		if (index != last)
		{
			var moved = list[last];
			list[index] = moved;
			_indexInCell[moved] = index;
		}
		list.RemoveAt(last);
		if (list.Count == 0)
		{
			_cells.Remove(key);
			_spareLists.Push(list);
		}
	}

	private long CellKey(float x, float y) => Key(CellIndex(x), CellIndex(y));

	/// <summary>floor(v / CellSize), clamped to the int range.</summary>
	private long CellIndex(double v) => (long)Math.Clamp(Math.Floor(v / _cellSize), int.MinValue, int.MaxValue);

	private static long Key(long cx, long cy) => (cx << 32) | (uint)(int)cy;

	internal static bool ValidId(long id) => EntityId.FromGodot(id).IsValid;

	internal static float ValidCellSize(float cellSize) =>
		float.IsFinite(cellSize) && cellSize > 0f ? cellSize : throw new ArgumentOutOfRangeException(nameof(cellSize), "cell size must be finite and > 0");

	internal static int ValidMaxResults(int maxResults) =>
		maxResults >= 1 ? maxResults : throw new ArgumentOutOfRangeException(nameof(maxResults), "max results must be >= 1");

	private readonly record struct Match(double DistanceSquared, long Id) : IComparable<Match>
	{
		public int CompareTo(Match other)
		{
			var byDistance = DistanceSquared.CompareTo(other.DistanceSquared);
			return byDistance != 0 ? byDistance : unchecked((ulong)Id).CompareTo(unchecked((ulong)other.Id));
		}
	}
}
