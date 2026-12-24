namespace Cohors.Spatial;

using System;

/// <summary>
/// ISpatialIndex (C-10, M3-03): neighbour queries over simulation-plane points keyed by packed
/// <c>EntityId</c> (C-01, the signed 64-bit Godot form). A simulation structure, never physics bodies.
///
/// Observable contract, shared by every backend (the C# <see cref="SpatialHash"/> and the C++
/// <see cref="NativeSpatialIndex"/>, M3-04):
/// <list type="bullet">
/// <item>An ID is stored at most once; inserting a stored ID fails, updating a missing one fails.</item>
/// <item>A radius query returns every stored ID whose distance to the centre is &lt;= radius
/// (inclusive), and no other.</item>
/// <item>Results are ordered by squared distance, then by packed ID ascending (unsigned 64-bit, as
/// <c>EntityId.Packed</c>). The order never
/// depends on insertion order or hashing.</item>
/// <item>A query returns at most <see cref="MaxResults"/> IDs: the nearest ones in that order. The
/// total match count is always reported, so a caller can tell the result was capped.</item>
/// <item>The normative cell and distance rules (double precision, <c>floor(v / CellSize)</c> clamped
/// to the int range, the <c>|dx| &lt;= r &amp;&amp; |dy| &lt;= r</c> prefilter) are in
/// <c>docs/spatial-index.md</c>; every backend applies them exactly.</item>
/// </list>
///
/// Each batch query has a form that returns a new <see cref="SpatialBatchResult"/> and a form that writes
/// into caller-owned buffers, which per-tick callers (M3-05 steering) keep between ticks. The buffer
/// forms fill <c>offsets[0 .. count]</c> and <c>totals[0 .. count)</c> as in
/// <see cref="SpatialBatchResult"/> and return the IDs written; an <c>ids</c> buffer of query count ×
/// <see cref="MaxResults"/> always fits, and a smaller one that runs out throws
/// <see cref="ArgumentException"/>. An output buffer that overlaps an input span (the <c>ids</c> output
/// and <c>excludeIds</c>, or the <c>output</c> and the queried <c>ids</c>) throws
/// <see cref="ArgumentException"/> before anything is written.
///
/// Caller buffers save the result arrays, not every allocation: the managed backend grows its match
/// scratch buffer when a query first finds more matches than it holds, and the native backend
/// allocates the packed arrays that carry each call across the boundary.
/// </summary>
public interface ISpatialIndex
{
	/// <summary>Cell edge length in simulation units.</summary>
	float CellSize { get; }

	/// <summary>Result cap per query, >= 1.</summary>
	int MaxResults { get; set; }

	/// <summary>Stored IDs.</summary>
	int Count { get; }

	/// <summary>Occupied cells (a diagnostic; backends without cells report their node count).</summary>
	int CellCount { get; }

	/// <summary>
	/// Changes the cell size (finite, > 0) and rehashes every stored point. Query results do not change,
	/// only their cost. Not a per-tick operation.
	/// </summary>
	void SetCellSize(float cellSize);

	/// <summary>Approximate bytes held by the index, for budgets and benchmarks.</summary>
	long EstimatedBytes();

	bool Insert(long id, float x, float y);

	bool Update(long id, float x, float y);

	/// <summary>Insert or update.</summary>
	bool Set(long id, float x, float y);

	bool Remove(long id);

	/// <summary>
	/// Inserts or moves every ID (<see cref="Set"/> for each, in order) in one call, the per-tick update
	/// form; a native backend crosses the language boundary once (ADR-009). Returns how many were
	/// accepted. <paramref name="xs"/> and <paramref name="ys"/> must have the length of <paramref name="ids"/>.
	/// </summary>
	int SetPositions(ReadOnlySpan<long> ids, ReadOnlySpan<float> xs, ReadOnlySpan<float> ys);

	/// <summary>Removes every listed ID in one call; returns how many were stored.</summary>
	int RemoveMany(ReadOnlySpan<long> ids);

	bool Contains(long id);

	void Clear();

	/// <summary>
	/// One radius query. Writes up to <see cref="MaxResults"/> IDs into <paramref name="output"/>
	/// (which must hold that many, or fewer results are written) and returns the total match count.
	/// <paramref name="excludeId"/> (e.g. the querying unit) is never returned; pass 0 for none.
	/// </summary>
	int QueryRadius(float x, float y, float radius, long excludeId, Span<long> output, out int written);

	/// <summary>
	/// Many radius queries in one call; query <c>i</c> gives the same IDs, in the same order, as
	/// <see cref="QueryRadius"/> with the same arguments. <paramref name="radii"/> holds one radius for
	/// every query or one per query; <paramref name="excludeIds"/> is empty or one per query.
	/// </summary>
	SpatialBatchResult QueryBatch(ReadOnlySpan<float> xs, ReadOnlySpan<float> ys, ReadOnlySpan<float> radii, ReadOnlySpan<long> excludeIds);

	/// <summary><see cref="QueryBatch(ReadOnlySpan{float}, ReadOnlySpan{float}, ReadOnlySpan{float}, ReadOnlySpan{long})"/> into caller buffers.</summary>
	int QueryBatch(ReadOnlySpan<float> xs, ReadOnlySpan<float> ys, ReadOnlySpan<float> radii, ReadOnlySpan<long> excludeIds, Span<long> ids, Span<int> offsets, Span<int> totals);

	/// <summary>
	/// Neighbours of stored IDs, the separation query: query <c>i</c> is centred on <c>ids[i]</c>'s stored
	/// position with <paramref name="radius"/> and excludes <c>ids[i]</c> itself. A missing ID gives an
	/// empty row.
	/// </summary>
	SpatialBatchResult QueryNeighbors(ReadOnlySpan<long> ids, float radius);

	/// <summary><see cref="QueryNeighbors(ReadOnlySpan{long}, float)"/> into caller buffers.</summary>
	int QueryNeighbors(ReadOnlySpan<long> ids, float radius, Span<long> output, Span<int> offsets, Span<int> totals);
}

/// <summary>
/// Batch query output in compressed rows: the IDs of query <c>i</c> are
/// <c>Ids[Offsets[i] .. Offsets[i + 1])</c>; <c>Totals[i]</c> is its match count before the cap.
/// </summary>
public sealed class SpatialBatchResult
{
	public SpatialBatchResult(long[] ids, int[] offsets, int[] totals)
	{
		Ids = ids;
		Offsets = offsets;
		Totals = totals;
	}

	public long[] Ids { get; }

	public int[] Offsets { get; }

	public int[] Totals { get; }

	public int QueryCount => Totals.Length;

	public ReadOnlySpan<long> For(int query) => Ids.AsSpan(Offsets[query], Offsets[query + 1] - Offsets[query]);

	public bool Truncated(int query) => Totals[query] > Offsets[query + 1] - Offsets[query];
}
