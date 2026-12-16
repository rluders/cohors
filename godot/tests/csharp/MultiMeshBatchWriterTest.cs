namespace RTSFramework.Tests;

using GdUnit4;
using RTSFramework.Core;
using RTSFramework.Presentation;
using RTSFramework.Simulation;
using static GdUnit4.Assertions;

/// <summary>M4-05: the MultiMesh batch writer packs a committed snapshot into the raw buffer layout.</summary>
[TestSuite]
public class MultiMeshBatchWriterTest
{
	private static EntityId Id(uint i) => new(i, 1);
	private static readonly float[] Palette = { 1, 0, 0, 1, 0, 0, 1, 1 };

	private static SnapshotBuffer Buffer(int n, byte state = 0)
	{
		var b = new SnapshotBuffer(4);
		b.BeginTick();
		for (uint i = 0; i < n; i++) b.Set(Id(i), new SnapshotEntity(i, 2 * i, 0, (ushort)(i & 1), 1f, state));
		b.Commit();
		return b;
	}

	[TestCase]
	public void WritesOneInstancePerLiveEntity()
	{
		var b = Buffer(5);
		var dst = new float[16 * 8];
		var n = MultiMeshBatchWriter.Write3D(b.Current, 1f, Palette, dst, out var dropped);
		AssertThat(n).IsEqual(5);
		AssertThat(dropped).IsEqual(0);
	}

	[TestCase]
	public void Transform3DMatchesSnapshotAndColorFollowsTeam()
	{
		var b = Buffer(3);
		var dst = new float[16 * 4];
		MultiMeshBatchWriter.Write3D(b.Current, 1f, Palette, dst, out _);
		// entity 2: origin (2, 0, 4), identity basis, team 0 -> red
		AssertThat(dst[2 * 16 + 3]).IsEqual(2f);
		AssertThat(dst[2 * 16 + 11]).IsEqual(4f);
		AssertThat(dst[2 * 16 + 0]).IsEqual(1f);
		AssertThat(dst[2 * 16 + 12]).IsEqual(1f);
		AssertThat(dst[1 * 16 + 14]).IsEqual(1f); // entity 1: team 1 -> blue
	}

	[TestCase]
	public void InterpolatesBetweenPreviousAndCurrent()
	{
		var b = new SnapshotBuffer(2);
		b.BeginTick(); b.Set(Id(0), new SnapshotEntity(0, 0, 0, 0, 1, 0)); b.Commit();
		b.BeginTick(); b.Set(Id(0), new SnapshotEntity(10, 20, 0, 0, 1, 0)); b.Commit();
		var dst = new float[12 * 2];
		MultiMeshBatchWriter.Write2D(b.Current, 0.25f, Palette, dst, out _);
		AssertThat(dst[3]).IsEqual(2.5f);
		AssertThat(dst[7]).IsEqual(5f);
	}

	[TestCase]
	public void DespawnCompactsWithoutGhosts()
	{
		var b = Buffer(4);
		b.BeginTick(); b.Remove(Id(1)); b.Commit();
		var dst = new float[16 * 8];
		var n = MultiMeshBatchWriter.Write3D(b.Current, 1f, Palette, dst, out _);
		AssertThat(n).IsEqual(3);
		AssertThat(dst[1 * 16 + 3]).IsEqual(2f); // instance 1 is now entity 2
	}

	[TestCase]
	public void HiddenStateScalesToZero()
	{
		var b = Buffer(1, MultiMeshBatchWriter.HiddenBit);
		var dst = new float[16];
		MultiMeshBatchWriter.Write3D(b.Current, 1f, Palette, dst, out _);
		AssertThat(dst[0]).IsEqual(0f);
		AssertThat(dst[5]).IsEqual(0f);
	}

	[TestCase]
	public void DropsEntitiesBeyondCapacity()
	{
		var b = Buffer(4);
		var dst = new float[12 * 3];
		var n = MultiMeshBatchWriter.Write2D(b.Current, 1f, Palette, dst, out var dropped);
		AssertThat(n).IsEqual(3);
		AssertThat(dropped).IsEqual(1);
	}
}
