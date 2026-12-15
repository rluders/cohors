namespace RTSFramework.Tests;

using System;
using System.Linq;
using GdUnit4;
using RTSFramework.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>M2-03: the chunked NavigationWorld grid model (C-08). Pure C#, no Godot types.</summary>
[TestSuite]
public class NavigationWorldTest
{
	private static NavigationWorld World() => new(widthCells: 20, heightCells: 12, cellSize: 2f, chunkSize: 8, originX: -10f, originY: -6f);

	[TestCase]
	public void NegativeWorldCoordinatesMapToTheRightCell()
	{
		var world = World();
		AssertThat(world.WorldToCell(-10f, -6f)).IsEqual(new CellCoord(0, 0));
		AssertThat(world.WorldToCell(-8.01f, -4.01f)).IsEqual(new CellCoord(0, 0));
		AssertThat(world.WorldToCell(-8f, -4f)).IsEqual(new CellCoord(1, 1));
		AssertThat(world.WorldToCell(-10.5f, -6.5f)).IsEqual(new CellCoord(-1, -1));
		AssertThat(world.WorldToCell(0f, 0f)).IsEqual(new CellCoord(5, 3));
		var (x, y) = world.CellToWorld(new CellCoord(0, 0));
		AssertThat(x).IsEqual(-9f);
		AssertThat(y).IsEqual(-5f);
		AssertThat(world.WorldToCell(x, y)).IsEqual(new CellCoord(0, 0));
	}

	[TestCase]
	public void ChunkBoundariesAndLayout()
	{
		var world = World();
		AssertThat(world.ChunksX).IsEqual(3);
		AssertThat(world.ChunksY).IsEqual(2);
		AssertThat(world.ChunkOf(new CellCoord(7, 7))).IsEqual(new ChunkCoord(0, 0));
		AssertThat(world.ChunkOf(new CellCoord(8, 7))).IsEqual(new ChunkCoord(1, 0));
		AssertThat(world.ChunkOf(new CellCoord(19, 11))).IsEqual(new ChunkCoord(2, 1));
		AssertThat(world.ChunkOf(new CellCoord(-1, 0))).IsEqual(new ChunkCoord(-1, 0));
		AssertThat(world.ChunkInBounds(new ChunkCoord(-1, 0))).IsFalse();
		// The cells either side of a chunk edge are independent.
		world.SetCost(new CellCoord(7, 0), 300);
		AssertThat(world.GetCell(new CellCoord(8, 0)).Cost).IsEqual(GridCell.NormalCost);
		AssertThat(world.GetCell(new CellCoord(7, 0)).Cost).IsEqual((ushort)300);
	}

	[TestCase]
	public void EditingOneChunkLeavesOtherRevisionsAlone()
	{
		var world = World();
		world.SetBlocked(new CellCoord(9, 2), true);
		AssertThat(world.ChunkRevision(new ChunkCoord(1, 0))).IsEqual(1u);
		AssertThat(world.ChunkRevision(new ChunkCoord(0, 0))).IsEqual(0u);
		AssertThat(world.ChunkRevision(new ChunkCoord(2, 1))).IsEqual(0u);
		// Writing the same value is not a change.
		world.SetBlocked(new CellCoord(9, 2), true);
		AssertThat(world.ChunkRevision(new ChunkCoord(1, 0))).IsEqual(1u);
		world.SetElevation(new CellCoord(0, 11), 3.5f);
		AssertThat(world.ChunkRevision(new ChunkCoord(0, 1))).IsEqual(1u);
		AssertThat(world.ChunkRevision(new ChunkCoord(1, 0))).IsEqual(1u);
		AssertThat(world.Revision).IsEqual(2UL);
	}

	[TestCase]
	public void OutOfBoundsReadsAreBlockedNotExceptions()
	{
		var world = World();
		foreach (var cell in new[] { new CellCoord(-1, 0), new CellCoord(0, -1), new CellCoord(20, 0), new CellCoord(0, 12), new CellCoord(int.MinValue, int.MaxValue) })
		{
			AssertThat(world.GetCell(cell)).IsEqual(GridCell.OutOfBounds);
			AssertThat(world.IsWalkable(cell)).IsFalse();
			AssertThat(world.SetBlocked(cell, false)).IsFalse();
		}
		AssertThat(world.Revision).IsEqual(0UL);
	}

	[TestCase]
	public void NeighborsFollowTheDiagonalPolicy()
	{
		var world = World();
		var corner = new CellCoord(0, 0);
		AssertThat(world.Neighbors(corner, DiagonalPolicy.Never).Count()).IsEqual(2);
		AssertThat(world.Neighbors(corner, DiagonalPolicy.Always).Count()).IsEqual(3);
		var middle = new CellCoord(5, 5);
		AssertThat(world.Neighbors(middle, DiagonalPolicy.Always).Count()).IsEqual(8);
		world.SetBlocked(new CellCoord(6, 5), true);
		// Without corner cutting, the two diagonals next to the blocked east cell disappear.
		var neighbors = world.Neighbors(middle, DiagonalPolicy.NoCornerCutting).ToList();
		AssertThat(neighbors.Count).IsEqual(6);
		AssertThat(neighbors.Contains(new CellCoord(6, 6))).IsFalse();
		AssertThat(neighbors.Contains(new CellCoord(6, 4))).IsFalse();
		AssertThat(neighbors[0]).IsEqual(new CellCoord(6, 5));
	}

	[TestCase]
	public void RoundTripPreservesEveryCellAndRevision()
	{
		var world = World();
		var random = new Random(7);
		for (var i = 0; i < 200; i++)
		{
			var cell = new CellCoord(random.Next(20), random.Next(12));
			world.SetCell(cell, new GridCell((ushort)random.Next(1, 1000), (float)random.NextDouble() * 10f, random.Next(4) == 0));
		}
		var loaded = NavigationWorld.Deserialize(world.Serialize());
		AssertThat(loaded.WidthCells).IsEqual(20);
		AssertThat(loaded.OriginX).IsEqual(-10f);
		AssertThat(loaded.Revision).IsEqual(world.Revision);
		for (var y = 0; y < 12; y++)
		{
			for (var x = 0; x < 20; x++)
			{
				AssertThat(loaded.GetCell(new CellCoord(x, y))).IsEqual(world.GetCell(new CellCoord(x, y)));
			}
		}
		for (var cy = 0; cy < 2; cy++)
		{
			for (var cx = 0; cx < 3; cx++)
			{
				AssertThat(loaded.ChunkRevision(new ChunkCoord(cx, cy))).IsEqual(world.ChunkRevision(new ChunkCoord(cx, cy)));
			}
		}
		AssertThat(loaded.ContentHash()).IsEqual(world.ContentHash());
	}

	[TestCase]
	public void IdenticalGridsHashEquallyAndChangesDoNot()
	{
		var a = World();
		var b = World();
		AssertThat(a.ContentHash()).IsEqual(b.ContentHash());
		a.SetCost(new CellCoord(3, 3), 250);
		AssertThat(a.ContentHash()).IsNotEqual(b.ContentHash());
		b.SetCost(new CellCoord(3, 3), 250);
		AssertThat(a.ContentHash()).IsEqual(b.ContentHash());
	}

	[TestCase]
	public void MalformedDataIsRejectedWithAClearError()
	{
		var bytes = World().Serialize();
		var wrongVersion = (byte[])bytes.Clone();
		wrongVersion[4] = 9;
		AssertThrown(() => NavigationWorld.Deserialize(wrongVersion))
			.IsInstanceOf<NavigationWorldFormatException>()
			.HasMessage("unsupported navigation grid version 9; this build reads version 1");
		var wrongMagic = (byte[])bytes.Clone();
		wrongMagic[0] = (byte)'X';
		AssertThrown(() => NavigationWorld.Deserialize(wrongMagic)).IsInstanceOf<NavigationWorldFormatException>();
		AssertThrown(() => NavigationWorld.Deserialize(bytes[..^3])).IsInstanceOf<NavigationWorldFormatException>();
		AssertThrown(() => NavigationWorld.Deserialize(bytes[..10])).IsInstanceOf<NavigationWorldFormatException>();
	}

	[TestCase]
	public void FromCellsLoadsRowMajorArraysWithZeroRevisions()
	{
		const int width = 10, height = 3;
		var cost = Enumerable.Repeat(GridCell.NormalCost, width * height).ToArray();
		var elevation = new float[width * height];
		var blocked = new byte[width * height];
		cost[2 * width + 9] = 400;
		blocked[1 * width + 8] = 1;
		var world = NavigationWorld.FromCells(width, height, 1f, 4, 0f, 0f, cost, elevation, blocked);
		AssertThat(world.GetCell(new CellCoord(9, 2)).Cost).IsEqual((ushort)400);
		AssertThat(world.IsWalkable(new CellCoord(8, 1))).IsFalse();
		AssertThat(world.Revision).IsEqual(0UL);
		AssertThat(world.ChunkRevision(new ChunkCoord(2, 0))).IsEqual(0u);
		var again = NavigationWorld.FromCells(width, height, 1f, 4, 0f, 0f, cost, elevation, blocked);
		AssertThat(again.ContentHash()).IsEqual(world.ContentHash());
		AssertThrown(() => NavigationWorld.FromCells(width, height, 1f, 4, 0f, 0f, cost[..5], elevation, blocked))
			.IsInstanceOf<ArgumentException>();
	}
}
