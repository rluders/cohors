namespace RTSFramework.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using RTSFramework.Core;
using RTSFramework.Simulation;
using static GdUnit4.Assertions;

/// <summary>M4-02: EntityIdAllocator (C-01) and the SoA EntityStorage.</summary>
[TestSuite]
public class EntityStorageTest
{
	private static EntityId Spawn(EntityStorage s, float x = 0) => s.Create(x, 0, 0, 1, 0.5f, 3f);

	[TestCase]
	public void IndicesAreStableForTheLifetimeOfAnEntity()
	{
		var s = new EntityStorage(4);
		var ids = new List<EntityId>();
		for (var n = 0; n < 100; n++) { ids.Add(Spawn(s, n)); }
		for (var n = 0; n < 100; n += 2) { s.Destroy(ids[n]); }
		for (var n = 0; n < 50; n++) { Spawn(s, 1000 + n); }
		for (var n = 1; n < 100; n += 2)
		{
			AssertThat(ids[n].Index).IsEqual((uint)n);
			AssertThat(s.TryGetPosition(ids[n], out var x, out _, out _)).IsTrue();
			AssertThat(x).IsEqual((float)n);
		}
	}

	[TestCase]
	public void FreedIndexIsReusedWithANewGeneration()
	{
		var a = new EntityIdAllocator();
		var first = a.Allocate();
		AssertThat(first.Generation).IsEqual(EntityId.FirstGeneration);
		AssertThat(a.Free(first)).IsTrue();
		var second = a.Allocate();
		AssertThat(second.Index).IsEqual(first.Index);
		AssertThat(second.Generation).IsEqual(first.Generation + 1);
	}

	[TestCase]
	public void FreeListReusesLastFreedFirst()
	{
		var a = new EntityIdAllocator();
		var ids = new[] { a.Allocate(), a.Allocate(), a.Allocate() };
		a.Free(ids[0]);
		a.Free(ids[2]);
		AssertThat(a.Allocate().Index).IsEqual(ids[2].Index);
		AssertThat(a.Allocate().Index).IsEqual(ids[0].Index);
		AssertThat(a.Allocate().Index).IsEqual(3u);
	}

	[TestCase]
	public void StaleIdCannotAccessTheNewOccupant()
	{
		var s = new EntityStorage();
		var old = Spawn(s, 1);
		s.Destroy(old);
		var fresh = Spawn(s, 2);
		AssertThat(fresh.Index).IsEqual(old.Index);
		AssertThat(s.IsAlive(old)).IsFalse();
		AssertThat(s.TryGetPosition(old, out _, out _, out _)).IsFalse();
		AssertThat(s.SetPosition(old, 9, 9, 9)).IsFalse();
		AssertThat(s.SetTeam(old, 7)).IsFalse();
		AssertThat(s.Destroy(old)).IsFalse();
		AssertThat(s.GetMask(old)).IsEqual(0UL);
		s.TryGetPosition(fresh, out var x, out _, out _);
		AssertThat(x).IsEqual(2f);
	}

	[TestCase]
	public void InvalidAndDoubleFreeAreRejected()
	{
		var a = new EntityIdAllocator();
		AssertThat(a.Free(EntityId.Invalid)).IsFalse();
		AssertThat(a.Free(default)).IsFalse();
		var id = a.Allocate();
		AssertThat(a.Free(id)).IsTrue();
		AssertThat(a.Free(id)).IsFalse();
		AssertThat(a.Count).IsEqual(0);
	}

	[TestCase]
	public void CapacityGrowthPreservesIndicesAndData()
	{
		var s = new EntityStorage(2);
		var ids = new List<EntityId>();
		for (var n = 0; n < 5000; n++) { ids.Add(Spawn(s, n)); }
		AssertThat(s.Capacity >= 5000).IsTrue();
		for (var n = 0; n < 5000; n++)
		{
			AssertThat(ids[n].Index).IsEqual((uint)n);
			s.TryGetPosition(ids[n], out var x, out _, out _);
			AssertThat(x).IsEqual((float)n);
		}
		s.EnsureCapacity(20000);
		AssertThat(s.Capacity).IsEqual(20000);
		AssertThat(s.TryGetPosition(ids[4999], out var last, out _, out _)).IsTrue();
		AssertThat(last).IsEqual(4999f);
	}

	[TestCase]
	public void RemovalDuringIterationIsSafe()
	{
		var s = new EntityStorage();
		var ids = new List<EntityId>();
		for (var n = 0; n < 10; n++) { ids.Add(Spawn(s, n)); }
		var visited = new List<int>();
		foreach (var i in s.Live(EntityStorage.UnitMask))
		{
			visited.Add(i);
			s.Destroy(ids[i]);          // the current one
			if (i + 1 < ids.Count && i % 3 == 0) { s.Destroy(ids[i + 1]); } // a later one: skipped
		}
		AssertThat(visited.Count).IsEqual(7);
		AssertThat(visited.Contains(1)).IsFalse();
		AssertThat(s.Count).IsEqual(0);
	}

	[TestCase]
	public void EntitiesCreatedDuringIterationAreNotVisited()
	{
		var s = new EntityStorage(2);
		for (var n = 0; n < 4; n++) { Spawn(s); }
		var visited = 0;
		foreach (var _ in s.Live()) { visited++; Spawn(s); }
		AssertThat(visited).IsEqual(4);
		AssertThat(s.Count).IsEqual(8);
	}

	[TestCase]
	public void SlotFreedAndReusedAheadOfTheCursorIsNotVisited()
	{
		var s = new EntityStorage();
		var ids = new List<EntityId>();
		for (var n = 0; n < 4; n++) { ids.Add(Spawn(s, n)); }
		var visited = new List<int>();
		foreach (var i in s.Live())
		{
			visited.Add(i);
			if (i == 0)
			{
				s.Destroy(ids[3]);
				Spawn(s, 99); // reuses slot 3, ahead of the cursor
			}
		}
		AssertThat(visited.Count).IsEqual(3); // 0, 1, 2; slot 3 now holds a new entity
		AssertThat(visited.Contains(3)).IsFalse();
	}

	[TestCase]
	public void StorageDoesNotExposeItsAllocator()
	{
		// Allocating IDs behind the storage's back would leave the component arrays too short.
		AssertThat(typeof(EntityStorage).GetProperty("Ids")).IsNull();
		AssertThat(typeof(EntityStorage).GetProperty("Allocator")).IsNull();
	}

	[TestCase]
	public void ZeroCapacityStorageStaysConsistent()
	{
		var s = new EntityStorage(0);
		var id = Spawn(s, 5);
		AssertThat(s.TryGetPosition(id, out var x, out _, out _)).IsTrue();
		AssertThat(x).IsEqual(5f);
	}

	[TestCase]
	public void IterationFiltersByMask()
	{
		var s = new EntityStorage();
		var a = Spawn(s);
		Spawn(s);
		s.SetMask(a, EntityStorage.TransformBit);
		var n = 0;
		foreach (var _ in s.Live(EntityStorage.UnitMask)) { n++; }
		AssertThat(n).IsEqual(1);
		AssertThat(s.HasComponents(a, EntityStorage.VelocityBit)).IsFalse();
	}

	[TestCase]
	public void IterationDoesNotAllocate()
	{
		var s = new EntityStorage();
		for (var n = 0; n < 10000; n++) { Spawn(s, n); }
		long sum = 0;
		Iterate(s, ref sum); // warm up the JIT
		var before = GC.GetAllocatedBytesForCurrentThread();
		Iterate(s, ref sum);
		var allocated = GC.GetAllocatedBytesForCurrentThread() - before;
		AssertThat(allocated).IsEqual(0L);
		AssertThat(sum).IsEqual(4L * 10000);
	}

	private static void Iterate(EntityStorage s, ref long sum)
	{
		var x = s.PositionX;
		foreach (var i in s.Live(EntityStorage.UnitMask))
		{
			x[i] += 1;
			sum++;
		}
		foreach (var i in s.Live(EntityStorage.TransformBit)) { sum++; }
	}

	[TestCase]
	public void MemoryEstimateAtTenThousandUnitsIsWithinBudget()
	{
		var s = new EntityStorage(16);
		for (var n = 0; n < 10000; n++) { Spawn(s); }
		const long budget = 2L * 1024 * 1024 * 1024 / 4; // 25 % of the 2 GB 10k budget (plan/10)
		AssertThat(s.EstimatedBytes <= budget).IsTrue();
		AssertThat(s.EstimatedBytes).IsEqual(EntityStorage.EstimateBytes(s.Capacity));
		AssertThat(s.EstimatedBytes < 2 * 1024 * 1024).IsTrue(); // about 1 MB: 16384 slots of 64 bytes
	}
}
