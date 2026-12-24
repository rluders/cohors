namespace Cohors.Tests;

using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Simulation;
using static GdUnit4.Assertions;

/// <summary>M4-03: SnapshotBuffer (C-13) swap, consistency, dirty IDs, despawn reporting and events (E-09).</summary>
[TestSuite]
public class SnapshotBufferTest
{
	private static EntityId Id(uint i, uint g = 1) => new(i, g);
	private static SnapshotEntity E(float x, float y = 0, byte v = 0) => new(x, y, 0, 1, 0.5f, v);

	private static SnapshotBuffer Populated(int n)
	{
		var b = new SnapshotBuffer(4);
		b.FullThreshold = 10; // keep the lists in tests unless a test wants the full flag
		b.BeginTick();
		for (uint i = 0; i < n; i++) b.Set(Id(i), E(i));
		b.Commit();
		return b;
	}

	[TestCase]
	public void SwapPublishesOnlyOnCommit()
	{
		var b = Populated(2);
		b.BeginTick();
		b.Set(Id(0), E(99));
		AssertThat(b.Current.X[0]).IsEqual(0f); // not visible before commit
		b.Commit();
		AssertThat(b.Current.X[0]).IsEqual(99f);
		AssertThat(b.Current.Tick).IsEqual(2UL);
		AssertThat(b.Current.SchemaVersion).IsEqual(SnapshotSchema.Version);
	}

	[TestCase]
	public void ReaderSeesConsistentTickWhileNextIsWritten()
	{
		var b = Populated(100);
		var view = b.Current;
		b.BeginTick();
		for (uint i = 0; i < 100; i++)
		{
			b.Set(Id(i), E(1000 + i, 5)); // half-written tick: a reader mid-way must still see tick 1
			if (i == 50)
				AssertThat(Enumerable.Range(0, 100).All(s => view.X[s] == s && view.Y[s] == 0)).IsTrue();
		}
		b.Commit();
		AssertThat(view.Tick).IsEqual(1UL);
		AssertThat(b.Current.X[99]).IsEqual(1099f);
	}

	[TestCase]
	public void DirtyListHoldsExactlyTheChangedIds()
	{
		var b = Populated(10);
		b.BeginTick();
		b.Set(Id(3), E(30));
		b.Set(Id(5), E(5));      // same value: not dirty
		b.Set(Id(7), E(70, 0, 2));
		b.Set(Id(7), E(71, 0, 2)); // duplicate write: one entry
		b.Commit();
		var v = b.Current;
		AssertThat(v.ChangedIds.ToArray()).IsEqual(new[] { Id(3).Packed, Id(7).Packed });
		AssertThat(v.SpawnedIds.Length).IsEqual(0);
		AssertThat(v.DespawnedIds.Length).IsEqual(0);
		AssertThat(v.IsFull).IsFalse();
	}

	[TestCase]
	public void SpawnsAndDespawnsAreDistinguished()
	{
		var b = Populated(3);
		b.BeginTick();
		b.Set(Id(3), E(3));           // spawn
		b.Remove(Id(1));              // despawn
		b.Set(Id(9), E(9));           // spawn then despawn in one tick: invisible
		b.Remove(Id(9));
		b.Commit();
		var v = b.Current;
		AssertThat(v.SpawnedIds.ToArray()).IsEqual(new[] { Id(3).Packed });
		AssertThat(v.DespawnedIds.ToArray()).IsEqual(new[] { Id(1).Packed });
		AssertThat(v.ChangedIds.Length).IsEqual(0);
		AssertThat(v.LiveCount).IsEqual(3);
		AssertThat(v.TryGet(Id(1), out _)).IsFalse();
		AssertThat(v.TryGet(Id(3), out var e)).IsTrue();
		AssertThat(e.X).IsEqual(3f);
	}

	[TestCase]
	public void ReusedSlotReportsOldDespawnAndNewSpawn()
	{
		var b = Populated(2);
		b.BeginTick();
		b.Remove(Id(1, 1));
		b.Set(Id(1, 2), E(5));
		b.Commit();
		var v = b.Current;
		AssertThat(v.DespawnedIds.ToArray()).IsEqual(new[] { Id(1, 1).Packed });
		AssertThat(v.SpawnedIds.ToArray()).IsEqual(new[] { Id(1, 2).Packed });
		AssertThat(v.TryGet(Id(1, 1), out _)).IsFalse(); // stale ID cannot read the new occupant
		AssertThat(v.TryGet(Id(1, 2), out _)).IsTrue();
		AssertThat(v.PrevX[1]).IsEqual(5f); // no interpolation from the old occupant
	}

	[TestCase]
	public void MostlyDirtyTickSendsFullFlagInsteadOfIds()
	{
		var b = Populated(10);
		b.FullThreshold = 0.5;
		b.BeginTick();
		for (uint i = 0; i < 8; i++) b.Set(Id(i), E(i + 100));
		b.Commit();
		AssertThat(b.Current.IsFull).IsTrue();
		AssertThat(b.Current.ChangedIds.Length).IsEqual(0);
		b.BeginTick();
		b.Commit();
		AssertThat(b.Current.IsFull).IsFalse();
	}

	[TestCase]
	public void EmitsEachEventOncePerTick()
	{
		var b = Populated(50);
		var ticked = 0; var ready = 0; ulong lastTick = 0;
		b.SimulationTicked += t => { ticked++; lastTick = t; };
		b.SnapshotReady += _ => ready++;
		b.BeginTick();
		for (uint i = 0; i < 50; i++) b.Set(Id(i), E(i + 1));
		b.Commit();
		AssertThat(ticked).IsEqual(1);
		AssertThat(ready).IsEqual(1);
		AssertThat(lastTick).IsEqual(2UL);
	}

	[TestCase]
	public void GrowthKeepsDataAndInterpolates()
	{
		var b = Populated(2);
		b.BeginTick();
		b.Set(Id(500), E(10));
		b.Commit();
		b.BeginTick();
		b.Set(Id(500), E(20));
		b.Commit();
		var v = b.Current;
		AssertThat(v.X[0]).IsEqual(0f);
		AssertThat(v.Interpolate(500, 0.5f).X).IsEqual(15f);
		AssertThat(SnapshotBuffer.Alpha(0.05, 0.1)).IsEqual(0.5f);
		AssertThat(SnapshotBuffer.Alpha(1, 0.1)).IsEqual(1f);
	}

	[TestCase]
	public void HeightRoundTripsMarksDirtyAndInterpolates()
	{
		var b = Populated(2);
		AssertThat(SnapshotSchema.Version).IsEqual(2);
		AssertThat(SnapshotSchema.Fields[^2..]).IsEqual(new[] { "height", "prev_height" });
		b.BeginTick();
		b.Set(Id(5), new SnapshotEntity(3, 4, 0.5f, 1, 0.5f, 0, 10f)); // spawn at altitude: no previous height
		b.Commit();
		AssertThat(b.Current.TryGet(Id(5), out var spawned)).IsTrue();
		AssertThat(spawned).IsEqual(new SnapshotEntity(3, 4, 0.5f, 1, 0.5f, 0, 10f));
		AssertThat(b.Current.PrevHeight[5]).IsEqual(10f);
		AssertThat(b.Current.Interpolate(5, 0f).Height).IsEqual(10f);

		b.BeginTick();
		b.Set(Id(5), new SnapshotEntity(3, 4, 0.5f, 1, 0.5f, 0, 14f)); // only the height changes
		b.Commit();
		var v = b.Current;
		AssertThat(v.ChangedIds.ToArray()).IsEqual(new[] { Id(5).Packed });
		AssertThat(v.Height[5]).IsEqual(14f);
		AssertThat(v.PrevHeight[5]).IsEqual(10f);
		AssertThat(v.Interpolate(5, 0.25f)).IsEqual((3f, 4f, 11f));

		b.BeginTick(); // nothing written: the height is kept and interpolates in place
		b.Commit();
		AssertThat(b.Current.Height[5]).IsEqual(14f);
		AssertThat(b.Current.Interpolate(5, 0.5f).Height).IsEqual(14f);

		b.BeginTick();
		b.Remove(Id(5));
		b.Commit();
		AssertThat(b.Current.Height[5]).IsEqual(0f);
		AssertThat(b.Current.PrevHeight[5]).IsEqual(0f);
	}

	[TestCase]
	public void CopyCostIsMeasuredAt1000And5000Units()
	{
		foreach (var n in new[] { 1000, 2000, 5000 })
		{
			var r = SnapshotBenchmark.Run(n, 100);
			AssertThat(r.BeginCopyMs > 0).IsTrue();
			AssertThat(r.AllocatedBytes).IsEqual(0L);
			System.Console.WriteLine($"snapshot-bench units={r.Units} tick_ms={r.TickMs:F4} copy_ms={r.BeginCopyMs:F4} commit_ms={r.CommitMs:F4} alloc={r.AllocatedBytes} buffer_bytes={r.BufferBytes}");
		}
	}
}
