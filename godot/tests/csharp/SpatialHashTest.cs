namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Spatial;
using static GdUnit4.Assertions;

/// <summary>M3-03: the uniform spatial hash (C-10) against a brute-force reference.</summary>
[TestSuite]
public class SpatialHashTest
{
	private static long Id(uint index, uint generation = 1) => new EntityId(index, generation).ToGodot();

	/// <summary>The reference: every point within radius, ordered by (squared distance, unsigned ID).</summary>
	private static long[] BruteForce(IReadOnlyDictionary<long, (float X, float Y)> points, float x, float y, float r, long exclude = 0)
	{
		var matches = new List<(double D2, long Id)>();
		foreach (var (id, p) in points)
		{
			double dx = p.X - (double)x, dy = p.Y - (double)y;
			var d2 = dx * dx + dy * dy;
			if (id != exclude && Math.Abs(dx) <= r && Math.Abs(dy) <= r && d2 <= (double)r * r)
			{
				matches.Add((d2, id));
			}
		}
		return matches.OrderBy(m => m.D2).ThenBy(m => unchecked((ulong)m.Id)).Select(m => m.Id).ToArray();
	}

	private static Dictionary<long, (float X, float Y)> RandomPoints(SpatialHash hash, int count, int seed, float extent, bool snapToCells = false)
	{
		var rng = new Random(seed);
		var points = new Dictionary<long, (float, float)>();
		for (var i = 0; i < count; i++)
		{
			var x = (float)(rng.NextDouble() * 2 - 1) * extent;
			var y = (float)(rng.NextDouble() * 2 - 1) * extent;
			if (snapToCells && i % 3 == 0)
			{
				x = MathF.Round(x / hash.CellSize) * hash.CellSize;
				y = MathF.Round(y / hash.CellSize) * hash.CellSize;
			}
			var id = Id((uint)i, (uint)(1 + rng.Next(3)));
			AssertThat(hash.Insert(id, x, y)).IsTrue();
			points[id] = (x, y);
		}
		return points;
	}

	[TestCase]
	public void RadiusQueryReturnsEveryIdInsideAndNoneOutside()
	{
		var hash = new SpatialHash(cellSize: 3f, maxResults: 10_000);
		var points = RandomPoints(hash, 600, 11, 40f, snapToCells: true);
		var rng = new Random(5);
		for (var q = 0; q < 200; q++)
		{
			var x = (float)(rng.NextDouble() * 100 - 50);
			var y = (float)(rng.NextDouble() * 100 - 50);
			var r = (float)(rng.NextDouble() * 12);
			var expected = BruteForce(points, x, y, r);
			AssertThat(hash.QueryRadius(x, y, r)).IsEqual(expected);
		}
	}

	[TestCase]
	public void QueryOverlappingManyCellsAndLargeRadiiMatchesBruteForce()
	{
		var hash = new SpatialHash(cellSize: 0.5f, maxResults: 10_000);
		var points = RandomPoints(hash, 300, 23, 20f);
		// A radius covering far more cells than are occupied takes the occupied-cell path.
		foreach (var r in new[] { 0f, 0.5f, 7.3f, 60f, float.PositiveInfinity })
		{
			AssertThat(hash.QueryRadius(1.25f, -2f, r)).IsEqual(BruteForce(points, 1.25f, -2f, r));
		}
		AssertThat(hash.QueryRadius(0f, 0f, float.PositiveInfinity).Length).IsEqual(300);
	}

	[TestCase]
	public void PointsOnCellBoundariesAreNeitherLostNorDuplicated()
	{
		var hash = new SpatialHash(cellSize: 2f, maxResults: 100);
		var points = new Dictionary<long, (float X, float Y)>();
		uint index = 0;
		// Corners, edges, and the origin of a 5x5 lattice on cell boundaries, negatives included.
		for (var y = -4; y <= 4; y += 2)
		{
			for (var x = -4; x <= 4; x += 2)
			{
				var id = Id(index++);
				hash.Insert(id, x, y);
				points[id] = (x, y);
			}
		}
		// The radius reaches exactly the boundary points (inclusive) from cell centres and boundaries.
		foreach (var (cx, cy, r) in new[] { (0f, 0f, 2f), (1f, 1f, 1.5f), (-2f, 2f, 2f), (0f, 0f, 4f), (-4f, -4f, 0f) })
		{
			var result = hash.QueryRadius(cx, cy, r);
			AssertThat(result.Distinct().Count()).IsEqual(result.Length);
			AssertThat(result).IsEqual(BruteForce(points, cx, cy, r));
		}
		AssertThat(hash.QueryRadius(0f, 0f, 2f).Length).IsEqual(5);
		AssertThat(hash.QueryRadius(1f, 1f, 1.5f).Length).IsEqual(4);
		AssertThat(hash.QueryRadius(0f, 0f, 100f).Length).IsEqual(25);
	}

	[TestCase]
	public void AnIdIsStoredOnceAndInvalidInputIsRejected()
	{
		var hash = new SpatialHash(cellSize: 1f);
		var id = Id(7);
		AssertThat(hash.Insert(id, 0.5f, 0.5f)).IsTrue();
		AssertThat(hash.Insert(id, 9f, 9f)).IsFalse();
		AssertThat(hash.Count).IsEqual(1);
		AssertThat(hash.QueryRadius(9f, 9f, 1f)).IsEmpty();
		AssertThat(hash.Set(id, 9f, 9f)).IsTrue();
		AssertThat(hash.QueryRadius(0f, 0f, 100f)).IsEqual(new[] { id });

		AssertThat(hash.Insert(EntityId.Invalid.ToGodot(), 0f, 0f)).IsFalse();
		AssertThat(hash.Insert(0, 0f, 0f)).IsFalse();
		AssertThat(hash.Insert(Id(8), float.NaN, 0f)).IsFalse();
		AssertThat(hash.Update(id, float.PositiveInfinity, 0f)).IsFalse();
		AssertThat(hash.Update(Id(9), 0f, 0f)).IsFalse();
		AssertThat(hash.Count).IsEqual(1);
	}

	[TestCase]
	public void RemovalUpdateAndReinsertionLeaveNoStaleEntries()
	{
		var hash = new SpatialHash(cellSize: 2f);
		var a = Id(1);
		var b = Id(2);
		var c = Id(3);
		hash.Insert(a, 0.5f, 0.5f);
		hash.Insert(b, 0.6f, 0.6f);
		hash.Insert(c, 0.7f, 0.7f);
		AssertThat(hash.Remove(b)).IsTrue();
		AssertThat(hash.Remove(b)).IsFalse();
		AssertThat(hash.QueryRadius(0f, 0f, 5f)).IsEqual(new[] { a, c });

		// Moving across cells leaves nothing behind in the old cell.
		AssertThat(hash.Update(a, 10.5f, 10.5f)).IsTrue();
		AssertThat(hash.QueryRadius(0f, 0f, 5f)).IsEqual(new[] { c });
		AssertThat(hash.QueryRadius(10f, 10f, 1f)).IsEqual(new[] { a });

		// The same index with a new generation is a different ID; the stale one stays gone.
		var bNext = Id(2, 2);
		AssertThat(hash.Insert(bNext, 0.6f, 0.6f)).IsTrue();
		AssertThat(hash.Insert(b, 20f, 20f)).IsTrue();
		AssertThat(hash.QueryRadius(0f, 0f, 5f)).IsEqual(new[] { bNext, c });
		AssertThat(hash.Remove(b)).IsTrue();
		AssertThat(hash.QueryRadius(20f, 20f, 1f)).IsEmpty();
		AssertThat(hash.Count).IsEqual(3);

		hash.Clear();
		AssertThat(hash.Count).IsEqual(0);
		AssertThat(hash.CellCount).IsEqual(0);
		AssertThat(hash.QueryRadius(0f, 0f, 1000f)).IsEmpty();
		AssertThat(hash.Insert(a, 1f, 1f)).IsTrue();
		AssertThat(hash.QueryRadius(0f, 0f, 1000f)).IsEqual(new[] { a });
	}

	[TestCase]
	public void ChurnMatchesBruteForce()
	{
		var hash = new SpatialHash(cellSize: 1.5f, maxResults: 10_000);
		var points = new Dictionary<long, (float X, float Y)>();
		var rng = new Random(99);
		for (var step = 0; step < 4000; step++)
		{
			var id = Id((uint)rng.Next(200));
			var x = (float)(rng.NextDouble() * 30 - 15);
			var y = (float)(rng.NextDouble() * 30 - 15);
			switch (rng.Next(3))
			{
				case 0:
					AssertThat(hash.Remove(id)).IsEqual(points.Remove(id));
					break;
				default:
					AssertThat(hash.Set(id, x, y)).IsTrue();
					points[id] = (x, y);
					break;
			}
			if (step % 100 == 0)
			{
				AssertThat(hash.QueryRadius(x, y, 6f)).IsEqual(BruteForce(points, x, y, 6f));
			}
		}
		AssertThat(hash.Count).IsEqual(points.Count);
		AssertThat(hash.QueryRadius(0f, 0f, 100f).Length).IsEqual(points.Count);
	}

	[TestCase]
	public void EmptyResults()
	{
		var hash = new SpatialHash();
		AssertThat(hash.QueryRadius(0f, 0f, 10f)).IsEmpty();
		hash.Insert(Id(1), 0f, 0f);
		AssertThat(hash.QueryRadius(50f, 50f, 10f)).IsEmpty();
		AssertThat(hash.QueryRadius(0f, 0f, -1f)).IsEmpty();
		AssertThat(hash.QueryRadius(0f, 0f, float.NaN)).IsEmpty();
		AssertThat(hash.QueryRadius(float.NaN, 0f, 1f)).IsEmpty();
		AssertThat(hash.QueryRadius(0f, 0f, 1f, excludeId: Id(1))).IsEmpty();
		var batch = hash.QueryBatch(Array.Empty<float>(), Array.Empty<float>(), Array.Empty<float>(), Array.Empty<long>());
		AssertThat(batch.QueryCount).IsEqual(0);
		AssertThat(batch.Offsets).IsEqual(new[] { 0 });
	}

	[TestCase]
	public void ResultCapKeepsTheNearestAndReportsTheTotal()
	{
		var hash = new SpatialHash(cellSize: 1f, maxResults: 3);
		for (uint i = 0; i < 10; i++)
		{
			hash.Insert(Id(i), i, 0f);
		}
		// Ties at equal distance break by ID: 4 and 6 are both 1 away from 5.
		var output = new long[3];
		var total = hash.QueryRadius(5f, 0f, 3f, 0, output, out var written);
		AssertThat(total).IsEqual(7);
		AssertThat(written).IsEqual(3);
		AssertThat(output).IsEqual(new[] { Id(5), Id(4), Id(6) });

		var batch = hash.QueryBatch(new[] { 5f, 0f }, new[] { 0f, 0f }, new[] { 3f }, Array.Empty<long>());
		AssertThat(batch.For(0).ToArray()).IsEqual(output);
		AssertThat(batch.Totals).IsEqual(new[] { 7, 4 });
		AssertThat(batch.Truncated(0)).IsTrue();
		AssertThat(batch.Truncated(1)).IsTrue();

		hash.MaxResults = 100;
		var full = hash.QueryBatch(new[] { 5f }, new[] { 0f }, new[] { 3f }, Array.Empty<long>());
		AssertThat(full.Truncated(0)).IsFalse();
		AssertThat(full.For(0).Length).IsEqual(7);
	}

	[TestCase]
	public void BatchMatchesSingleQueries()
	{
		var hash = new SpatialHash(cellSize: 2.5f, maxResults: 12);
		var points = RandomPoints(hash, 1000, 3, 50f);
		var ids = points.Keys.OrderBy(id => unchecked((ulong)id)).ToArray();
		var xs = ids.Select(id => points[id].X).ToArray();
		var ys = ids.Select(id => points[id].Y).ToArray();
		var radii = ids.Select((_, i) => 1f + i % 7).ToArray();
		var batch = hash.QueryBatch(xs, ys, radii, ids);
		var neighbors = hash.QueryNeighbors(ids, 4f);
		var output = new long[hash.MaxResults];
		for (var i = 0; i < ids.Length; i++)
		{
			var total = hash.QueryRadius(xs[i], ys[i], radii[i], ids[i], output, out var written);
			AssertThat(batch.For(i).ToArray()).IsEqual(output[..written]);
			AssertThat(batch.Totals[i]).IsEqual(total);
			AssertThat(batch.For(i).ToArray()).NotContains(ids[i]);

			total = hash.QueryRadius(xs[i], ys[i], 4f, ids[i], output, out written);
			AssertThat(neighbors.For(i).ToArray()).IsEqual(output[..written]);
			AssertThat(neighbors.Totals[i]).IsEqual(total);
		}
		var missing = hash.QueryNeighbors(new[] { Id(999_999) }, 4f);
		AssertThat(missing.For(0).Length).IsEqual(0);
	}

	[TestCase]
	public void BufferBatchFormsMatchTheAllocatingForms()
	{
		ISpatialIndex index = new SpatialHash(cellSize: 2f, maxResults: 6);
		var points = RandomPoints((SpatialHash)index, 400, 17, 20f);
		var ids = points.Keys.OrderBy(id => unchecked((ulong)id)).Append(Id(999_999)).ToArray();
		var xs = ids.Select(id => points.TryGetValue(id, out var p) ? p.X : 0f).ToArray();
		var ys = ids.Select(id => points.TryGetValue(id, out var p) ? p.Y : 0f).ToArray();
		var outIds = new long[ids.Length * index.MaxResults];
		var offsets = new int[ids.Length + 1];
		var totals = new int[ids.Length];

		var expected = index.QueryBatch(xs, ys, new[] { 3f }, ids);
		var written = index.QueryBatch(xs, ys, new[] { 3f }, ids, outIds, offsets, totals);
		AssertThat(outIds[..written]).IsEqual(expected.Ids);
		AssertThat(offsets).IsEqual(expected.Offsets);
		AssertThat(totals).IsEqual(expected.Totals);

		expected = index.QueryNeighbors(ids, 3f);
		written = index.QueryNeighbors(ids, 3f, outIds, offsets, totals);
		AssertThat(outIds[..written]).IsEqual(expected.Ids);
		AssertThat(offsets).IsEqual(expected.Offsets);
		AssertThat(totals).IsEqual(expected.Totals);
		AssertThat(totals[^1]).IsEqual(0);

		AssertThrown(() => index.QueryNeighbors(ids, 3f, new long[1], offsets, totals)).IsInstanceOf<ArgumentException>();
		AssertThrown(() => index.QueryNeighbors(ids, 3f, outIds, new int[ids.Length], totals)).IsInstanceOf<ArgumentException>();
	}

	/// <summary>An output buffer that shares storage with an input is refused before any row is written.</summary>
	[TestCase]
	public void BufferFormsRejectOutputOverlappingTheInput()
	{
		var hash = new SpatialHash(maxResults: 1);
		hash.Insert(Id(1), 0f, 0f);
		hash.Insert(Id(2), 1f, 0f);
		hash.Insert(Id(3), 10f, 0f);
		long[] shared = { Id(1), Id(2), Id(3), 0 };
		var offsets = new int[4];
		var totals = new int[3];
		AssertThrown(() => hash.QueryNeighbors(shared.AsSpan(0, 3), 2f, shared.AsSpan(1, 3), offsets, totals))
			.IsInstanceOf<ArgumentException>();
		AssertThat(shared).IsEqual(new[] { Id(1), Id(2), Id(3), 0L });
		AssertThrown(() => hash.QueryBatch(new[] { 0f, 1f, 10f }, new float[3], new[] { 2f }, shared.AsSpan(0, 3), shared.AsSpan(2, 2), offsets, totals))
			.IsInstanceOf<ArgumentException>();
		AssertThat(shared).IsEqual(new[] { Id(1), Id(2), Id(3), 0L });
		// Adjacent, non-overlapping parts of one array are fine.
		AssertThat(hash.QueryNeighbors(shared.AsSpan(0, 3), 2f, new long[3], offsets, totals)).IsEqual(2);
		AssertThat(totals).IsEqual(new[] { 1, 1, 0 });
	}

	/// <summary>A huge cap allocates by matches, and the estimate keeps the capacity a cleared index retains.</summary>
	[TestCase]
	public void AllocationAndMemoryEstimateFollowRetainedStorage()
	{
		var hash = new SpatialHash(maxResults: int.MaxValue);
		AssertThat(hash.QueryRadius(0f, 0f, 5f)).IsEmpty();
		hash.Insert(Id(1), 0f, 0f);
		AssertThat(hash.QueryRadius(0f, 0f, 5f)).ContainsExactly(Id(1));
		hash.Clear();
		var empty = hash.EstimatedBytes();
		RandomPoints(hash, 2000, 5, 100f);
		var full = hash.EstimatedBytes();
		AssertThat(full).IsGreater(empty);
		hash.Clear();
		// The maps keep their arrays and the cell lists are pooled: the estimate stays near the full one.
		AssertThat(hash.EstimatedBytes()).IsGreaterEqual(full - 2000L * 16);
	}

	[TestCase]
	public void RoundedDistanceAcceptsAreFoundWhateverTheCellSize()
	{
		// dx = 1 - (-1e20) rounds to exactly 1e20 = r, so rule 1 accepts the point although x + r is 0
		// and the point lies in cell 1 at cell size 1: the widened cell range must still reach it.
		var id = Id(1);
		var points = new Dictionary<long, (float X, float Y)> { [id] = (1f, 1f) };
		foreach (var cellSize in new[] { 4f, 1f, 0.25f })
		{
			var hash = new SpatialHash(cellSize, maxResults: 4);
			AssertThat(hash.Insert(id, 1f, 1f)).IsTrue();
			foreach (var (cx, cy, r) in new[] { (-1e20f, 0f, 1e20f), (0f, -1e20f, 1e20f), (1e20f, 1f, 1e20f), (1f, 1e20f, 1e20f) })
			{
				var expected = BruteForce(points, cx, cy, r);
				AssertThat(expected).IsEqual(new[] { id });
				AssertThat(hash.QueryRadius(cx, cy, r)).IsEqual(expected);
			}
		}
	}

	[TestCase]
	public void FarFromTheOriginCellIndicesClampAndMatchBruteForce()
	{
		// At |v| ~ 1e10 a float step is 1,024 and floor(v / 1) is far outside the int range, so every
		// point clamps into the edge cells: the prefilter and distance test still select exactly.
		var hash = new SpatialHash(cellSize: 1f, maxResults: 10_000);
		var points = new Dictionary<long, (float X, float Y)>();
		var rng = new Random(9);
		uint next = 0;
		foreach (var (bx, by) in new[] { (1e10f, 1e10f), (-1e10f, -1e10f), (1e10f, -1e10f), (-1e10f, 1e10f), (2.147483e9f, 0f), (0f, 0f) })
		{
			for (var i = 0; i < 60; i++)
			{
				var x = bx + rng.Next(-8, 9) * 1024f;
				var y = by + rng.Next(-8, 9) * 1024f;
				var id = Id(next++);
				AssertThat(hash.Insert(id, x, y)).IsTrue();
				points[id] = (x, y);
			}
		}
		foreach (var (cx, cy) in new[] { (1e10f, 1e10f), (-1e10f, -1e10f), (1e10f, -1e10f), (-1e10f, 1e10f), (2.147483e9f, 0f), (2.2e9f, 0f), (0f, 0f) })
		{
			foreach (var r in new[] { 0f, 1023f, 1024f, 3000f, 1e5f, 3e10f })
			{
				AssertThat(hash.QueryRadius(cx, cy, r)).IsEqual(BruteForce(points, cx, cy, r));
			}
		}
		AssertThat(hash.QueryRadius(0f, 0f, 3e10f).Length).IsEqual(points.Count);
	}

	[TestCase]
	public void OrderingIsIndependentOfInsertionOrderAndCellSize()
	{
		var rng = new Random(42);
		var points = new List<(long Id, float X, float Y)>();
		for (uint i = 0; i < 400; i++)
		{
			// A coarse lattice makes many equal distances, so ties exercise the ID order.
			points.Add((Id(i, 1 + i % 2), rng.Next(-10, 10), rng.Next(-10, 10)));
		}
		long[]? reference = null;
		foreach (var (cellSize, shuffleSeed) in new[] { (1f, 0), (1f, 1), (3.7f, 2), (64f, 3) })
		{
			var hash = new SpatialHash(cellSize, maxResults: 50);
			var shuffle = new Random(shuffleSeed);
			foreach (var p in points.OrderBy(_ => shuffle.Next()))
			{
				hash.Insert(p.Id, p.X, p.Y);
			}
			var result = hash.QueryRadius(0.5f, -0.5f, 6f);
			AssertThat(result.Length).IsEqual(50);
			reference ??= result;
			AssertThat(result).IsEqual(reference);
		}
		var resized = new SpatialHash(1f, 50);
		foreach (var p in points)
		{
			resized.Insert(p.Id, p.X, p.Y);
		}
		resized.SetCellSize(5f);
		AssertThat(resized.QueryRadius(0.5f, -0.5f, 6f)).IsEqual(reference);
	}

	[TestCase]
	public void ConfigurationIsValidated()
	{
		AssertThrown(() => new SpatialHash(cellSize: 0f)).IsInstanceOf<ArgumentOutOfRangeException>();
		AssertThrown(() => new SpatialHash(cellSize: float.NaN)).IsInstanceOf<ArgumentOutOfRangeException>();
		AssertThrown(() => new SpatialHash(maxResults: 0)).IsInstanceOf<ArgumentOutOfRangeException>();
		var hash = new SpatialHash();
		AssertThrown(() => hash.QueryBatch(new[] { 0f }, Array.Empty<float>(), new[] { 1f }, Array.Empty<long>()))
			.IsInstanceOf<ArgumentException>();
		AssertThrown(() => hash.QueryBatch(Array.Empty<float>(), Array.Empty<float>(), new[] { 1f, 2f }, Array.Empty<long>()))
			.IsInstanceOf<ArgumentException>();
		AssertThat(hash.QueryBatch(Array.Empty<float>(), Array.Empty<float>(), Array.Empty<float>(), Array.Empty<long>()).QueryCount).IsEqual(0);
		AssertThat(hash.QueryBatch(Array.Empty<float>(), Array.Empty<float>(), new[] { 1f }, Array.Empty<long>()).QueryCount).IsEqual(0);
		AssertThrown(() => hash.QueryBatch(new[] { 0f, 1f }, new[] { 0f, 1f }, new[] { 1f, 2f, 3f }, Array.Empty<long>()))
			.IsInstanceOf<ArgumentException>();
		AssertThat(hash.EstimatedBytes()).IsGreater(0);
		AssertThrown(() => hash.SetPositions(new[] { Id(1) }, Array.Empty<float>(), new[] { 0f })).IsInstanceOf<ArgumentException>();
	}

	/// <summary>M3-04: the batch update and removal forms equal the single-ID calls, in order.</summary>
	[TestCase]
	public void BatchSetAndRemoveMatchSingleCalls()
	{
		var batch = new SpatialHash(cellSize: 2f);
		var single = new SpatialHash(cellSize: 2f);
		long[] ids = { Id(1), Id(2), Id(1), 0, Id(3) };
		float[] xs = { 0f, 1f, 5f, 0f, float.NaN };
		float[] ys = { 0f, 1f, 5f, 0f, 0f };
		var accepted = 0;
		for (var i = 0; i < ids.Length; i++)
		{
			accepted += single.Set(ids[i], xs[i], ys[i]) ? 1 : 0;
		}
		AssertThat(batch.SetPositions(ids, xs, ys)).IsEqual(accepted).IsEqual(3);
		AssertThat(batch.Count).IsEqual(2);
		AssertThat(batch.QueryRadius(5f, 5f, 0f)).ContainsExactly(Id(1));
		AssertThat(batch.RemoveMany(new[] { Id(1), Id(1), Id(9) })).IsEqual(1);
		AssertThat(batch.Contains(Id(1))).IsFalse();
		AssertThat(batch.Count).IsEqual(1);
	}
}

/// <summary>M3-03: the GDScript facade holds any <see cref="ISpatialIndex"/> backend (C-10).</summary>
[TestSuite]
[RequireGodotRuntime]
public class SpatialHashIndexBackendTest
{
	// #528: keep the C# scripts loaded so the finalizer never tears one down while a test registers it.
	[Before]
	public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();

	[TestCase]
	public void FacadeHoldsAnyBackend()
	{
		var backend = new SpatialHash(cellSize: 2f, maxResults: 4);
		var facade = new SpatialHashIndex(backend);
		AssertThat(facade.Index).IsSame(backend);
		AssertThat(facade.insert(new EntityId(1, 1).ToGodot(), new Godot.Vector2(1f, 1f))).IsTrue();
		AssertThat(backend.Contains(new EntityId(1, 1).ToGodot())).IsTrue();
		facade.CellSize = 5f;
		AssertThat(backend.CellSize).IsEqual(5f);
		AssertThrown(() => new SpatialHashIndex(null!)).IsInstanceOf<ArgumentNullException>();
		AssertThat(facade.Implementation).IsEqual(SpatialIndexImplementation.Managed);
		AssertThat(facade.get_implementation()).IsEqual("managed");
	}

	/// <summary>M3-04: the managed backend stays selectable; the switch keeps the settings and needs an empty index.</summary>
	[TestCase]
	public void ImplementationSelectsTheBackend()
	{
		var facade = new SpatialHashIndex { Implementation = SpatialIndexImplementation.Managed, CellSize = 3f, MaxResults = 5 };
		AssertThat(facade.Index).IsInstanceOf<SpatialHash>();
		var native = NativeSpatialIndex.Create(3f, 5);
		AssertThat(native != null).IsEqual(NativeSpatialIndex.Available);
		if (native == null)
		{
			return;
		}
		facade.Implementation = SpatialIndexImplementation.Native;
		AssertThat(facade.Index).IsInstanceOf<NativeSpatialIndex>();
		AssertThat(facade.Index.CellSize).IsEqual(3f);
		AssertThat(facade.Index.MaxResults).IsEqual(5);
		long[] ids = { Id(1), Id(2), Id(3) };
		AssertThat(facade.set_positions(ids, new[] { new Godot.Vector2(0, 0), new Godot.Vector2(1, 0), new Godot.Vector2(2, 0) })).IsEqual(3);
		// The same buffer-form rows as the managed backend.
		var managed = new SpatialHash(3f, 5);
		managed.SetPositions(ids, new[] { 0f, 1f, 2f }, new[] { 0f, 0f, 0f });
		var expectedIds = new long[15];
		var expectedOffsets = new int[4];
		var expectedTotals = new int[3];
		var gotIds = new long[15];
		var gotOffsets = new int[4];
		var gotTotals = new int[3];
		AssertThat(native.SetPositions(ids, new[] { 0f, 1f, 2f }, new[] { 0f, 0f, 0f })).IsEqual(3);
		AssertThat(native.QueryNeighbors(ids, 1.5f, gotIds, gotOffsets, gotTotals))
			.IsEqual(managed.QueryNeighbors(ids, 1.5f, expectedIds, expectedOffsets, expectedTotals));
		AssertThat(gotIds).IsEqual(expectedIds);
		AssertThat(gotOffsets).IsEqual(expectedOffsets);
		AssertThat(gotTotals).IsEqual(expectedTotals);
		AssertThrown(() => native.QueryNeighbors(ids, 1.5f, new long[1], gotOffsets, gotTotals)).IsInstanceOf<ArgumentException>();
		// The facade allocates a radius query by the stored IDs, not the cap.
		facade.MaxResults = int.MaxValue;
		AssertThat(facade.query_radius(Godot.Vector2.Zero, 1.5f, 0)).ContainsExactly(ids[0], ids[1]);
		AssertThat(facade.get_last_total()).IsEqual(2);
		AssertThrown(() => native.QueryNeighbors(gotIds.AsSpan(0, 3), 1.5f, gotIds.AsSpan(1, 14), gotOffsets, gotTotals))
			.IsInstanceOf<ArgumentException>();
		// Switching back is refused while the index holds IDs.
		facade.Implementation = SpatialIndexImplementation.Managed;
		AssertThat(facade.Index).IsInstanceOf<NativeSpatialIndex>();
	}

	private static long Id(uint index) => new EntityId(index, 1).ToGodot();
}
