namespace Cohors.Tests;

using System;
using System.Text;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Environment;
using Cohors.Navigation.Grid;
using Cohors.Vision;
using static GdUnit4.Assertions;

/// <summary>M8-10: the shared environment geometry snapshot (companion data, publisher, snapshot reads). Pure C#.</summary>
[TestSuite]
public class EnvironmentGeometryTest
{
	// 20x12 cells of 2 units, chunks of 8 (3x2 chunks, the last column and row are partial), origin (-10, -6).
	private static NavigationWorld Grid() => new(20, 12, 2f, 8, -10f, -6f);

	private static uint[] ChunkRevisions(EnvironmentGeometrySnapshot s)
	{
		var revisions = new uint[s.ChunksX * s.ChunksY];
		for (var i = 0; i < revisions.Length; i++)
		{
			revisions[i] = s.ChunkSourceRevision(new ChunkCoord(i % s.ChunksX, i / s.ChunksX));
		}
		return revisions;
	}

	// --- Companion data ---------------------------------------------------------------------------

	[TestCase]
	public void DataRoundTripsWithEveryFieldAndIsDeterministic()
	{
		var data = new EnvironmentGeometryData(20, 12, 8);
		data.SetOcclusion(new CellCoord(3, 4), OcclusionState.Occluder, 2.5f);
		data.SetOcclusion(new CellCoord(19, 11), OcclusionState.Occluder);
		data.SetOcclusion(new CellCoord(0, 0), OcclusionState.Open);
		data.SetTerrainTag(new CellCoord(7, 8), 4242);
		var bytes = data.Serialize();
		var copy = EnvironmentGeometryData.Deserialize(bytes);
		AssertThat(copy.Serialize().SequenceEqual(bytes)).IsTrue();
		AssertThat(copy.GetOcclusion(new CellCoord(3, 4), out var top)).IsEqual(OcclusionState.Occluder);
		AssertThat(top).IsEqual(2.5f);
		AssertThat(copy.GetOcclusion(new CellCoord(19, 11), out top)).IsEqual(OcclusionState.Occluder);
		AssertThat(float.IsNaN(top)).IsTrue();
		AssertThat(copy.GetOcclusion(new CellCoord(0, 0), out _)).IsEqual(OcclusionState.Open);
		AssertThat(copy.GetOcclusion(new CellCoord(1, 1), out _)).IsEqual(OcclusionState.Unknown);
		AssertThat((int)copy.GetTerrainTag(new CellCoord(7, 8))).IsEqual(4242);
	}

	[TestCase]
	public void MalformedAndTruncatedDataIsRejected()
	{
		var good = new EnvironmentGeometryData(20, 12, 8).Serialize();
		AssertThrown(() => EnvironmentGeometryData.Deserialize(Array.Empty<byte>())).IsInstanceOf<EnvironmentGeometryFormatException>();
		AssertThrown(() => EnvironmentGeometryData.Deserialize(good[..^1])).IsInstanceOf<EnvironmentGeometryFormatException>();
		AssertThrown(() => EnvironmentGeometryData.Deserialize(good.Concat(new byte[] { 0 }).ToArray())).IsInstanceOf<EnvironmentGeometryFormatException>();
		AssertThrown(() => EnvironmentGeometryData.Deserialize(good[..10])).IsInstanceOf<EnvironmentGeometryFormatException>();

		var badMagic = (byte[])good.Clone();
		badMagic[0] = (byte)'X';
		AssertThrown(() => EnvironmentGeometryData.Deserialize(badMagic)).IsInstanceOf<EnvironmentGeometryFormatException>();

		var future = (byte[])good.Clone();
		future[4] = 2;
		AssertThrown(() => EnvironmentGeometryData.Deserialize(future)).IsInstanceOf<EnvironmentGeometryFormatException>();

		var badState = (byte[])good.Clone();
		badState[18] = 3; // first chunk, first cell occlusion byte
		AssertThrown(() => EnvironmentGeometryData.Deserialize(badState)).IsInstanceOf<EnvironmentGeometryFormatException>();

		var badWidth = (byte[])good.Clone();
		badWidth[6] = 0;
		badWidth[7] = 0;
		badWidth[8] = 0;
		badWidth[9] = 0;
		AssertThrown(() => EnvironmentGeometryData.Deserialize(badWidth)).IsInstanceOf<EnvironmentGeometryFormatException>();
	}

	[TestCase]
	public void InvalidHeightsAreRejectedOnWrite()
	{
		var data = new EnvironmentGeometryData(4, 4, 4);
		AssertThrown(() => data.SetOcclusion(new CellCoord(0, 0), OcclusionState.Occluder, -1f)).IsInstanceOf<ArgumentOutOfRangeException>();
		AssertThrown(() => data.SetOcclusion(new CellCoord(0, 0), OcclusionState.Occluder, float.PositiveInfinity)).IsInstanceOf<ArgumentOutOfRangeException>();
		AssertThat(data.SetOcclusion(new CellCoord(9, 9), OcclusionState.Open)).IsFalse();
	}

	[TestCase]
	public void CompanionDataDoesNotChangeTheNavigationFormat()
	{
		var world = Grid();
		world.SetBlocked(new CellCoord(2, 2), true);
		var before = world.Serialize();
		var publisher = new EnvironmentGeometryPublisher(world, new EnvironmentGeometryData(20, 12, 8));
		publisher.StageOcclusion(new CellCoord(1, 1), OcclusionState.Occluder, 3f);
		publisher.Commit();
		AssertThat(world.Serialize().SequenceEqual(before)).IsTrue();
		AssertThat(Encoding.ASCII.GetString(before, 0, 4)).IsEqual("CNWG");
		AssertThat((int)BitConverter.ToUInt16(before, 4)).IsEqual(1);
	}

	// --- Cell semantics ---------------------------------------------------------------------------

	[TestCase]
	public void MissingHeightIsDistinctFromAZeroHeightOccluder()
	{
		var publisher = new EnvironmentGeometryPublisher(Grid());
		publisher.StageOcclusion(new CellCoord(1, 1), OcclusionState.Occluder, 0f);
		publisher.StageOcclusion(new CellCoord(2, 1), OcclusionState.Occluder);
		publisher.StageOcclusion(new CellCoord(3, 1), OcclusionState.Open);
		var snapshot = publisher.Commit();
		var zero = snapshot.GetCell(new CellCoord(1, 1));
		var missing = snapshot.GetCell(new CellCoord(2, 1));
		var open = snapshot.GetCell(new CellCoord(3, 1));
		var unknown = snapshot.GetCell(new CellCoord(4, 1));
		AssertThat(zero.IsOccluder).IsTrue();
		AssertThat(zero.HasTopHeight).IsTrue();
		AssertThat(zero.OccluderTopHeight).IsEqual(0f);
		AssertThat(missing.IsOccluder).IsTrue();
		AssertThat(missing.HasTopHeight).IsFalse();
		AssertThat(open.Occlusion).IsEqual(OcclusionState.Open);
		AssertThat(open.HasTopHeight).IsFalse();
		AssertThat(unknown.Occlusion).IsEqual(OcclusionState.Unknown);
		AssertThat(unknown.IsOccluder).IsFalse();
	}

	[TestCase]
	public void NavigationBlockedCellsOccludeWithUnknownHeightAndNoInventedSource()
	{
		var world = Grid();
		world.SetBlocked(new CellCoord(5, 5), true);
		world.SetBlocked(new CellCoord(6, 5), true);
		var publisher = new EnvironmentGeometryPublisher(world);
		publisher.StageOcclusion(new CellCoord(6, 5), OcclusionState.Occluder, 4f);
		var snapshot = publisher.Commit();
		var derived = snapshot.GetCell(new CellCoord(5, 5));
		AssertThat(derived.IsOccluder).IsTrue();
		AssertThat(derived.HasTopHeight).IsFalse();
		AssertThat(derived.Source).IsEqual(OcclusionSource.NavigationBlocked);
		var authored = snapshot.GetCell(new CellCoord(6, 5));
		AssertThat(authored.OccluderTopHeight).IsEqual(4f);
		AssertThat(authored.Source).IsEqual(OcclusionSource.Authored);
		AssertThat(snapshot.GetCell(new CellCoord(7, 5)).Source).IsEqual(OcclusionSource.None);
	}

	[TestCase]
	public void TerrainTagsAreIndependentOfMovementCost()
	{
		var world = Grid();
		world.SetCost(new CellCoord(2, 2), 400);
		var publisher = new EnvironmentGeometryPublisher(world);
		publisher.StageTerrainTag(new CellCoord(2, 2), 7);
		publisher.StageTerrainTag(new CellCoord(3, 2), 7);
		var snapshot = publisher.Commit();
		AssertThat((int)snapshot.GetCell(new CellCoord(2, 2)).TerrainTag).IsEqual(7);
		AssertThat((int)snapshot.GetCell(new CellCoord(3, 2)).TerrainTag).IsEqual(7);
		AssertThat((int)snapshot.GetCell(new CellCoord(4, 2)).TerrainTag).IsEqual(0);
		AssertThat((int)world.GetCell(new CellCoord(2, 2)).Cost).IsEqual(400);
		AssertThat((int)world.GetCell(new CellCoord(3, 2)).Cost).IsEqual(GridCell.NormalCost);
		// Changing the cost bumps the chunk (rebuild) but never the tag; changing the tag never touches cost.
		world.SetCost(new CellCoord(2, 2), 150);
		publisher.StageTerrainTag(new CellCoord(3, 2), 9);
		snapshot = publisher.Commit();
		AssertThat((int)snapshot.GetCell(new CellCoord(2, 2)).TerrainTag).IsEqual(7);
		AssertThat((int)snapshot.GetCell(new CellCoord(3, 2)).TerrainTag).IsEqual(9);
		AssertThat((int)world.GetCell(new CellCoord(3, 2)).Cost).IsEqual(GridCell.NormalCost);
	}

	[TestCase]
	public void GroundElevationComesFromTheNavigationGrid()
	{
		var world = Grid();
		world.SetElevation(new CellCoord(8, 3), 1.5f);
		var snapshot = new EnvironmentGeometryPublisher(world).Current;
		AssertThat(snapshot.GetCell(new CellCoord(8, 3)).GroundElevation).IsEqual(1.5f);
	}

	// --- Coordinates ------------------------------------------------------------------------------

	[TestCase]
	public void MappingMatchesNavigationWorldIncludingNegativesAndBoundaries()
	{
		var world = Grid();
		var snapshot = new EnvironmentGeometryPublisher(world).Current;
		// Exact boundary: x = -10 is the origin edge (cell 0); x = -8 starts cell 1; x = -10.0001 is cell -1.
		AssertThat(snapshot.WorldToCell(-10f, -6f)).IsEqual(new CellCoord(0, 0));
		AssertThat(snapshot.WorldToCell(-8f, -4f)).IsEqual(new CellCoord(1, 1));
		AssertThat(snapshot.WorldToCell(-10.0001f, -6f)).IsEqual(new CellCoord(-1, 0));
		AssertThat(snapshot.WorldToCell(29.999f, 17.999f)).IsEqual(new CellCoord(19, 11));
		AssertThat(snapshot.WorldToCell(30f, 18f)).IsEqual(new CellCoord(20, 12));
		var rng = new Random(223);
		for (var i = 0; i < 200; i++)
		{
			var x = (float)(rng.NextDouble() * 80 - 30);
			var y = (float)(rng.NextDouble() * 60 - 25);
			AssertThat(snapshot.WorldToCell(x, y)).IsEqual(world.WorldToCell(x, y));
			AssertThat(snapshot.WorldToCellXY(x, y)).IsEqual(world.WorldToCell(x, y));
			AssertThat(snapshot.WorldToCellXZ(x, y)).IsEqual(world.WorldToCell(x, y));
		}
		AssertThat(snapshot.CellToWorld(new CellCoord(0, 0))).IsEqual((-9f, -5f));
	}

	[TestCase]
	public void XyAndXzMapToTheSamePlaneCellAndHeightPlaysNoPart()
	{
		var publisher = new EnvironmentGeometryPublisher(Grid());
		publisher.StageOcclusion(new CellCoord(4, 2), OcclusionState.Occluder, 3f);
		var snapshot = publisher.Commit();
		// 2D point (x = -1, y = -1) and 3D point (x = -1, y = 99 height, z = -1) are the same cell.
		var cell2D = snapshot.WorldToCellXY(-1f, -1f);
		var cell3D = snapshot.WorldToCellXZ(-1f, -1f);
		AssertThat(cell3D).IsEqual(cell2D);
		AssertThat(cell2D).IsEqual(new CellCoord(4, 2));
		AssertThat(snapshot.GetCellAtPlane(-1f, -1f).OccluderTopHeight).IsEqual(3f);
	}

	[TestCase]
	public void OutOfBoundsReadsReturnExplicitNoDataWithoutThrowing()
	{
		var snapshot = new EnvironmentGeometryPublisher(Grid()).Current;
		foreach (var cell in new[] { new CellCoord(-1, 0), new CellCoord(0, -1), new CellCoord(20, 0), new CellCoord(0, 12), new CellCoord(int.MinValue, int.MaxValue) })
		{
			var read = snapshot.GetCell(cell);
			AssertThat(read.InBounds).IsFalse();
			AssertThat(read.Occlusion).IsEqual(OcclusionState.Unknown);
			AssertThat(read.HasTopHeight).IsFalse();
		}
		AssertThat(snapshot.GetCell(new CellCoord(19, 11)).InBounds).IsTrue();
		AssertThat(snapshot.ChunkSourceRevision(new ChunkCoord(9, 9))).IsEqual(0u);
	}

	[TestCase]
	public void BatchReadsPreserveInputOrderOneResultPerInput()
	{
		var publisher = new EnvironmentGeometryPublisher(Grid());
		publisher.StageTerrainTag(new CellCoord(1, 1), 11);
		publisher.StageTerrainTag(new CellCoord(2, 1), 22);
		var snapshot = publisher.Commit();
		var cells = new[] { new CellCoord(2, 1), new CellCoord(-5, 0), new CellCoord(1, 1) };
		var results = new EnvironmentCell[3];
		snapshot.ReadCells(cells, results);
		AssertThat((int)results[0].TerrainTag).IsEqual(22);
		AssertThat(results[1].InBounds).IsFalse();
		AssertThat((int)results[2].TerrainTag).IsEqual(11);

		var planeResults = new EnvironmentCell[3];
		snapshot.ReadPlanePoints(new[] { -7f, -5f, 0f }, new[] { -3f, -3f, 100f }, planeResults);
		AssertThat((int)planeResults[0].TerrainTag).IsEqual(11);
		AssertThat((int)planeResults[1].TerrainTag).IsEqual(22);
		AssertThat(planeResults[2].InBounds).IsFalse();
		var rect = new EnvironmentCell[6];
		snapshot.ReadRect(new CellCoord(0, 0), 3, 2, rect);
		AssertThat((int)rect[1 * 3 + 1].TerrainTag).IsEqual(11);
		AssertThat((int)rect[1 * 3 + 2].TerrainTag).IsEqual(22);
		AssertThrown(() => snapshot.ReadCells(cells, new EnvironmentCell[2])).IsInstanceOf<ArgumentException>();
	}

	// --- Synchronization and commit boundary ------------------------------------------------------

	[TestCase]
	public void RuntimeEditsRebuildOnlyAffectedChunksAndShareTheRest()
	{
		var world = Grid();
		var publisher = new EnvironmentGeometryPublisher(world);
		var first = publisher.Current;
		var before = ChunkRevisions(first);
		// A batched edit the way NavigationObstacleMap does it: untracked cell write, one touch per chunk.
		world.SetCellUntracked(new CellCoord(9, 2), world.GetCell(new CellCoord(9, 2)) with { Blocked = true });
		world.TouchChunk(new ChunkCoord(1, 0));
		var second = publisher.Commit();
		var after = ChunkRevisions(second);
		for (var i = 0; i < after.Length; i++)
		{
			AssertThat(after[i] == before[i]).IsEqual(i != 1);
		}
		AssertThat(second.Generation).IsNotEqual(first.Generation);
		AssertThat(second.GetCell(new CellCoord(9, 2)).IsOccluder).IsTrue();
		AssertThat(second.SourceRevision).IsEqual(world.Revision);
	}

	[TestCase]
	public void ChangesAreInvisibleUntilCommitThenAppearTogether()
	{
		var world = Grid();
		var publisher = new EnvironmentGeometryPublisher(world);
		var pinned = publisher.Current;
		world.SetBlocked(new CellCoord(1, 1), true);
		world.SetBlocked(new CellCoord(17, 10), true);
		publisher.StageOcclusion(new CellCoord(9, 9), OcclusionState.Occluder, 2f);
		AssertThat(publisher.Current).IsSame(pinned);
		AssertThat(publisher.Current.GetCell(new CellCoord(1, 1)).IsOccluder).IsFalse();
		AssertThat(publisher.Current.GetCell(new CellCoord(9, 9)).IsOccluder).IsFalse();
		var committed = publisher.Commit();
		AssertThat(committed).IsNotSame(pinned);
		AssertThat(committed.GetCell(new CellCoord(1, 1)).IsOccluder).IsTrue();
		AssertThat(committed.GetCell(new CellCoord(17, 10)).IsOccluder).IsTrue();
		AssertThat(committed.GetCell(new CellCoord(9, 9)).OccluderTopHeight).IsEqual(2f);
		AssertThat(committed.Generation).IsEqual(pinned.Generation + 1);
		// The earlier snapshot is immutable.
		AssertThat(pinned.GetCell(new CellCoord(1, 1)).IsOccluder).IsFalse();
		AssertThat(pinned.GetCell(new CellCoord(17, 10)).IsOccluder).IsFalse();
	}

	[TestCase]
	public void RepeatedNoOpUpdatesKeepTheGeneration()
	{
		var world = Grid();
		var publisher = new EnvironmentGeometryPublisher(world);
		publisher.StageOcclusion(new CellCoord(2, 2), OcclusionState.Occluder, 1f);
		publisher.StageTerrainTag(new CellCoord(2, 2), 5);
		var first = publisher.Commit();
		AssertThat(publisher.Commit()).IsSame(first);
		// Re-staging identical values and re-setting an identical world cell change nothing.
		publisher.StageOcclusion(new CellCoord(2, 2), OcclusionState.Occluder, 1f);
		publisher.StageTerrainTag(new CellCoord(2, 2), 5);
		world.SetBlocked(new CellCoord(3, 3), false);
		world.SetCost(new CellCoord(3, 3), GridCell.NormalCost);
		var again = publisher.Commit();
		AssertThat(again).IsSame(first);
		AssertThat(again.Generation).IsEqual(first.Generation);
	}

	[TestCase]
	public void ABatchSeesOneRevisionEvenWhenACommitLandsMidBatch()
	{
		var world = Grid();
		var publisher = new EnvironmentGeometryPublisher(world);
		var snapshot = publisher.Current;
		var cells = Enumerable.Range(0, 20).Select(x => new CellCoord(x, 5)).ToArray();
		var results = new EnvironmentCell[cells.Length];
		snapshot.ReadCells(cells.AsSpan(0, 10), results);
		for (var x = 0; x < 20; x++)
		{
			world.SetBlocked(new CellCoord(x, 5), true);
		}
		publisher.Commit();
		snapshot.ReadCells(cells.AsSpan(10), results.AsSpan(10));
		AssertThat(results.Count(c => c.IsOccluder)).IsEqual(0);
		AssertThat(publisher.Current.GetCell(new CellCoord(0, 5)).IsOccluder).IsTrue();
	}

	[TestCase]
	public void BindingToAGridOfAnotherLayoutIsRejected()
	{
		AssertThrown(() => new EnvironmentGeometryPublisher(Grid(), new EnvironmentGeometryData(20, 12, 4))).IsInstanceOf<EnvironmentGeometryFormatException>();
		AssertThrown(() => new EnvironmentGeometryPublisher(Grid(), new EnvironmentGeometryData(21, 12, 8))).IsInstanceOf<EnvironmentGeometryFormatException>();
	}

	[TestCase]
	public void RebindingContinuesTheGenerationSequence()
	{
		var first = new EnvironmentGeometryPublisher(Grid());
		first.StageTerrainTag(new CellCoord(0, 0), 1);
		var last = first.Commit().Generation;
		var rebound = new EnvironmentGeometryPublisher(Grid(), null, last);
		AssertThat(rebound.Current.Generation).IsEqual(last + 1);
	}

	// --- Isolation ----------------------------------------------------------------------------------

	[TestCase]
	public void PublishingMutatesNeitherNavigationNorVisionState()
	{
		var world = Grid();
		world.SetBlocked(new CellCoord(8, 5), true);
		var vision = new GridVisionBackend();
		vision.Configure(world, 2);
		vision.UpdateViewers(new[] { new VisionViewer(new EntityId(1, 1), 0, -1f, -1f, 6f, 0f, 0f, 0f) });
		vision.Compute(1);

		var visible = Enumerable.Range(0, 20 * 12).Select(i => vision.IsVisible(0, new CellCoord(i % 20, i / 20))).ToArray();
		var explored = Enumerable.Range(0, 20 * 12).Select(i => vision.IsExplored(0, new CellCoord(i % 20, i / 20))).ToArray();
		var hash = world.ContentHash();
		var revision = world.Revision;
		var chunkRevisions = Enumerable.Range(0, 6).Select(i => world.ChunkRevision(new ChunkCoord(i % 3, i / 3))).ToArray();

		var publisher = new EnvironmentGeometryPublisher(world);
		publisher.StageOcclusion(new CellCoord(2, 2), OcclusionState.Occluder, 3f);
		publisher.StageTerrainTag(new CellCoord(9, 9), 3);
		publisher.Commit();
		publisher.Commit();

		AssertThat(world.ContentHash()).IsEqual(hash);
		AssertThat(world.Revision).IsEqual(revision);
		AssertThat(Enumerable.Range(0, 6).Select(i => world.ChunkRevision(new ChunkCoord(i % 3, i / 3))).SequenceEqual(chunkRevisions)).IsTrue();
		AssertThat(Enumerable.Range(0, 20 * 12).Select(i => vision.IsVisible(0, new CellCoord(i % 20, i / 20))).SequenceEqual(visible)).IsTrue();
		AssertThat(Enumerable.Range(0, 20 * 12).Select(i => vision.IsExplored(0, new CellCoord(i % 20, i / 20))).SequenceEqual(explored)).IsTrue();
		AssertThat(visible.Count(v => v)).IsGreater(0);
	}

	[TestCase]
	public void OversizedLayoutsAreRejectedInsteadOfWrapping()
	{
		// 65536 x 65536 with chunk 65536: width * height and chunk * chunk both wrap to 0 in 32-bit math.
		AssertThrown(() => new EnvironmentGeometryData(65536, 65536, 65536)).IsInstanceOf<ArgumentOutOfRangeException>();
		AssertThrown(() => new EnvironmentGeometryData(int.MaxValue, 1, int.MaxValue)).IsInstanceOf<ArgumentOutOfRangeException>();

		// A header claiming such a layout with no payload is a format error, not an empty object.
		var header = new byte[18];
		Encoding.ASCII.GetBytes("CEGM").CopyTo(header, 0);
		header[4] = 1;
		BitConverter.GetBytes(int.MaxValue).CopyTo(header, 6);
		BitConverter.GetBytes(1).CopyTo(header, 10);
		BitConverter.GetBytes(int.MaxValue).CopyTo(header, 14);
		AssertThrown(() => EnvironmentGeometryData.Deserialize(header)).IsInstanceOf<EnvironmentGeometryFormatException>();
	}
}
