namespace RTSFramework.Tests;

using System.Linq;
using GdUnit4;
using RTSFramework.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>M2-05: runtime per-chunk obstacle updates over a baked grid.</summary>
[TestSuite]
public class NavigationObstacleMapTest
{
	// 32x32 cells of 1 unit, chunks of 8 (4x4 chunks), origin (0, 0). Cell (20, 5) is baked with cost 300.
	private static NavigationWorld Baked()
	{
		var world = new NavigationWorld(32, 32, 1f, 8);
		world.SetCost(new CellCoord(20, 5), 300);
		return world;
	}

	private static uint[] ChunkRevisions(NavigationWorld world)
	{
		var revisions = new uint[world.ChunksX * world.ChunksY];
		for (var y = 0; y < world.ChunksY; y++)
		{
			for (var x = 0; x < world.ChunksX; x++)
			{
				revisions[y * world.ChunksX + x] = world.ChunkRevision(new ChunkCoord(x, y));
			}
		}
		return revisions;
	}

	[TestCase]
	public void OneCellUpdateBumpsOnlyThatChunk()
	{
		var map = new NavigationObstacleMap(Baked());
		var before = ChunkRevisions(map.World);
		map.Begin();
		map.FillCircle(9.5f, 9.5f, 0f, ObstacleOp.Block);
		AssertThat(map.Commit()).IsEqual(1);
		AssertThat(map.ChangedChunks.Single()).IsEqual(new ChunkCoord(1, 1));
		AssertThat(map.World.GetCell(new CellCoord(9, 9)).Blocked).IsTrue();
		var after = ChunkRevisions(map.World);
		for (var i = 0; i < after.Length; i++)
		{
			AssertThat(after[i]).IsEqual(i == 1 * 4 + 1 ? before[i] + 1 : before[i]);
		}
	}

	[TestCase]
	public void CircleBumpsEveryOverlappedChunkOnce()
	{
		var map = new NavigationObstacleMap(Baked());
		var before = ChunkRevisions(map.World);
		map.Begin();
		// Centred on the corner shared by chunks (0,0), (1,0), (0,1), (1,1).
		map.FillCircle(8f, 8f, 2.5f, ObstacleOp.Block);
		AssertThat(map.Commit()).IsEqual(4);
		AssertThat(map.ChangedChunks.ToArray()).ContainsExactlyInAnyOrder(
			new ChunkCoord(0, 0), new ChunkCoord(1, 0), new ChunkCoord(0, 1), new ChunkCoord(1, 1));
		var after = ChunkRevisions(map.World);
		foreach (var index in new[] { 0, 1, 4, 5 })
		{
			AssertThat(after[index]).IsEqual(before[index] + 1);
		}
		AssertThat(after.Where((_, i) => i is not (0 or 1 or 4 or 5)).SequenceEqual(before.Where((_, i) => i is not (0 or 1 or 4 or 5)))).IsTrue();
		// Cells whose square comes within 2.5 of (8, 8): (7, 7) and (5, 7) yes; (5, 5) no (corner 3,3 away).
		AssertThat(map.World.GetCell(new CellCoord(7, 7)).Blocked).IsTrue();
		AssertThat(map.World.GetCell(new CellCoord(5, 7)).Blocked).IsTrue();
		AssertThat(map.World.GetCell(new CellCoord(5, 5)).Blocked).IsFalse();
		AssertThat(map.World.GetCell(new CellCoord(10, 8)).Blocked).IsTrue();
		AssertThat(map.World.GetCell(new CellCoord(11, 8)).Blocked).IsFalse();
	}

	[TestCase]
	public void ClearingRestoresTheBakedValues()
	{
		var baked = Baked();
		var map = new NavigationObstacleMap(baked);
		map.Begin();
		map.FillRect(18f, 3f, 5f, 5f, ObstacleOp.Block);
		map.Commit();
		AssertThat(map.World.GetCell(new CellCoord(20, 5)).Blocked).IsTrue();
		map.Begin();
		map.FillRect(18f, 3f, 5f, 5f, ObstacleOp.Clear);
		map.Commit();
		for (var y = 0; y < 32; y++)
		{
			for (var x = 0; x < 32; x++)
			{
				AssertThat(map.World.GetCell(new CellCoord(x, y))).IsEqual(baked.GetCell(new CellCoord(x, y)));
			}
		}
		AssertThat(map.World.GetCell(new CellCoord(20, 5)).Cost).IsEqual((ushort)300);
		// The baked grid itself was never touched.
		AssertThat(baked.Revision).IsEqual(1UL);
	}

	[TestCase]
	public void RepeatedIdenticalUpdatesDoNotBumpRevisions()
	{
		var map = new NavigationObstacleMap(Baked());
		map.Begin();
		map.FillRect(2f, 2f, 3f, 3f, ObstacleOp.Block);
		map.Commit();
		var revision = map.Revision;
		var chunks = ChunkRevisions(map.World);
		for (var i = 0; i < 3; i++)
		{
			map.Begin();
			map.FillRect(2f, 2f, 3f, 3f, ObstacleOp.Block);
			AssertThat(map.Commit()).IsEqual(0);
		}
		AssertThat(map.Revision).IsEqual(revision);
		AssertThat(ChunkRevisions(map.World).SequenceEqual(chunks)).IsTrue();
		// Clearing an area with no obstacles changes nothing either.
		map.Begin();
		map.FillCircle(28f, 28f, 3f, ObstacleOp.Clear);
		AssertThat(map.Commit()).IsEqual(0);
	}

	[TestCase]
	public void BatchMatchesRepeatedSingleUpdates()
	{
		var single = new NavigationObstacleMap(Baked());
		var batch = new NavigationObstacleMap(Baked());
		void Fill(NavigationObstacleMap map, int step)
		{
			switch (step)
			{
				case 0: map.FillRect(1f, 1f, 10f, 2f, ObstacleOp.Block); break;
				case 1: map.FillCircle(20f, 20f, 4f, ObstacleOp.Block); break;
				case 2: map.FillCells(4, 0, 6, 32, ObstacleOp.Block); break;
				case 3: map.FillRect(4f, 10f, 2f, 4f, ObstacleOp.Clear); break;
				default: map.FillCircle(21f, 21f, 1f, ObstacleOp.Unblock); break;
			}
		}
		for (var step = 0; step < 5; step++)
		{
			single.Begin();
			Fill(single, step);
			single.Commit();
		}
		batch.Begin();
		for (var step = 0; step < 5; step++)
		{
			Fill(batch, step);
		}
		var changed = batch.Commit();
		for (var y = 0; y < 32; y++)
		{
			for (var x = 0; x < 32; x++)
			{
				AssertThat(batch.World.GetCell(new CellCoord(x, y))).IsEqual(single.World.GetCell(new CellCoord(x, y)));
			}
		}
		// The batch bumps each chunk once; the singles bump more.
		AssertThat(changed).IsEqual(batch.ChangedChunks.Distinct().Count());
		AssertThat(batch.Revision).IsLess(single.Revision);
	}

	[TestCase]
	public void UpdatesOutsideTheGridAreIgnored()
	{
		var map = new NavigationObstacleMap(Baked());
		map.Begin();
		map.FillRect(-50f, -50f, 10f, 10f, ObstacleOp.Block);
		map.FillCircle(100f, 100f, 2f, ObstacleOp.Block);
		map.FillCells(-5, -5, 0, 0, ObstacleOp.Block);
		AssertThat(map.Commit()).IsEqual(0);
		map.Begin();
		// Partly outside: only the in-grid part changes.
		map.FillRect(-2f, -2f, 3f, 3f, ObstacleOp.Block);
		AssertThat(map.Commit()).IsEqual(1);
		AssertThat(map.World.GetCell(new CellCoord(0, 0)).Blocked).IsTrue();
		AssertThat(map.World.GetCell(new CellCoord(1, 0)).Blocked).IsFalse();
	}
}
