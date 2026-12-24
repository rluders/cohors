namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Navigation.Grid;
using Cohors.Vision;
using static GdUnit4.Assertions;

/// <summary>
/// M5-02: the C++ vision backend against the C# reference (C-15, C-20). Both run the same generated maps,
/// viewers and moves; the visible and explored cells, the E-07 batches, and the tracked entities must be
/// identical (the tolerance is zero: tie cells follow the shared rules of docs/vision.md).
/// </summary>
[TestSuite]
public class NativeVisionBackendTest
{
	private static bool RequireNative() => Environment.GetEnvironmentVariable("COHORS_REQUIRE_NATIVE") == "1";

	private static bool NativeMissing()
	{
		if (NativeVisionBackend.Available)
		{
			return false;
		}
		AssertThat(RequireNative()).OverrideFailureMessage("cohors_native is not loaded (COHORS_REQUIRE_NATIVE=1)").IsFalse();
		return true;
	}

	private static EntityId Id(uint i) => new(i, 1);

	/// <summary>A map with random walls, wall segments and 2×2 pillars (corner cases), at a random cell size and origin.</summary>
	private static NavigationWorld GenerateMap(Random rng, out int width, out int height)
	{
		width = 12 + rng.Next(40);
		height = 12 + rng.Next(40);
		var cellSize = rng.Next(3) switch { 0 => 1f, 1 => 0.5f, _ => 2f };
		var world = new NavigationWorld(width, height, cellSize, 8, rng.Next(-5, 6) * 0.5f, rng.Next(-5, 6) * 0.5f);
		var blockedCells = width * height * (3 + rng.Next(15)) / 100;
		for (var i = 0; i < blockedCells; i++)
		{
			world.SetBlocked(new CellCoord(rng.Next(width), rng.Next(height)), true);
		}
		for (var s = 0; s < 3; s++)
		{
			int x = rng.Next(width), y = rng.Next(height), len = 3 + rng.Next(8);
			var horizontal = rng.Next(2) == 0;
			for (var i = 0; i < len; i++)
			{
				var c = horizontal ? new CellCoord(x + i, y) : new CellCoord(x, y + i);
				if (c.X < width && c.Y < height)
				{
					world.SetBlocked(c, true);
				}
			}
		}
		for (var p = 0; p < 2; p++)
		{
			int x = rng.Next(width - 1), y = rng.Next(height - 1);
			for (var dy = 0; dy < 2; dy++)
			{
				for (var dx = 0; dx < 2; dx++)
				{
					world.SetBlocked(new CellCoord(x + dx, y + dy), true);
				}
			}
		}
		return world;
	}

	private static VisionViewer RandomViewer(Random rng, uint id, NavigationWorld world, int teams)
	{
		// Positions land on cell centres, on cell edges and corners, or anywhere; radii on exact cell distances and in between.
		var pick = rng.Next(3);
		float Along(int cells, float origin) => origin + world.CellSize * (pick switch
		{
			0 => rng.Next(cells) + 0.5f,
			1 => rng.Next(cells),
			_ => (float)(rng.NextDouble() * cells),
		});
		var radius = rng.Next(3) == 0 ? rng.Next(1, 9) * world.CellSize : (float)(rng.NextDouble() * 9 * world.CellSize);
		var cone = rng.Next(4) == 0 ? (float)(rng.NextDouble() * Math.PI * 2) : 0f;
		var angle = rng.NextDouble() * Math.PI * 2;
		var (fx, fy) = rng.Next(5) == 0 ? (1f, 1f) : ((float)Math.Cos(angle), (float)Math.Sin(angle));
		return new VisionViewer(Id(id), (ushort)rng.Next(teams), Along(world.WidthCells, world.OriginX), Along(world.HeightCells, world.OriginY), radius, fx, fy, cone);
	}

	private static void AssertSame(IVisionBackend managed, IVisionBackend native, int teams, ulong tick, string context)
	{
		for (ushort t = 0; t < teams; t++)
		{
			for (var y = 0; y < managed.HeightCells; y++)
			{
				for (var x = 0; x < managed.WidthCells; x++)
				{
					var cell = new CellCoord(x, y);
					AssertThat(native.IsVisible(t, cell)).OverrideFailureMessage($"{context}: visible differs at team {t} {cell} tick {tick}").IsEqual(managed.IsVisible(t, cell));
					AssertThat(native.IsExplored(t, cell)).OverrideFailureMessage($"{context}: explored differs at team {t} {cell} tick {tick}").IsEqual(managed.IsExplored(t, cell));
				}
			}
		}
	}

	private static void AssertSameBatch(VisionBatch a, VisionBatch b, string context)
	{
		AssertThat(b.VisionChanged.Count).OverrideFailureMessage($"{context}: VisionChanged count").IsEqual(a.VisionChanged.Count);
		for (var i = 0; i < a.VisionChanged.Count; i++)
		{
			AssertThat(b.VisionChanged[i].Team).IsEqual(a.VisionChanged[i].Team);
			AssertThat(b.VisionChanged[i].RevealedCells.SequenceEqual(a.VisionChanged[i].RevealedCells)).OverrideFailureMessage($"{context}: revealed cells").IsTrue();
			AssertThat(b.VisionChanged[i].HiddenCells.SequenceEqual(a.VisionChanged[i].HiddenCells)).OverrideFailureMessage($"{context}: hidden cells").IsTrue();
			AssertThat(b.VisionChanged[i].NewlyExploredCount).IsEqual(a.VisionChanged[i].NewlyExploredCount);
		}
		AssertThat(b.EntityRevealed.Count).IsEqual(a.EntityRevealed.Count);
		for (var i = 0; i < a.EntityRevealed.Count; i++)
		{
			AssertThat(b.EntityRevealed[i].Team).IsEqual(a.EntityRevealed[i].Team);
			AssertThat(b.EntityRevealed[i].Entities.SequenceEqual(a.EntityRevealed[i].Entities)).OverrideFailureMessage($"{context}: revealed entities").IsTrue();
		}
		AssertThat(b.EntityHidden.Count).IsEqual(a.EntityHidden.Count);
		for (var i = 0; i < a.EntityHidden.Count; i++)
		{
			AssertThat(b.EntityHidden[i].Team).IsEqual(a.EntityHidden[i].Team);
			AssertThat(b.EntityHidden[i].Entities.SequenceEqual(a.EntityHidden[i].Entities)).OverrideFailureMessage($"{context}: hidden entities").IsTrue();
		}
	}

	[TestCase]
	[RequireGodotRuntime]
	public void NativeMatchesManagedOn120GeneratedMapsOverSeveralTicks()
	{
		if (NativeMissing())
		{
			return;
		}
		for (var seed = 0; seed < 120; seed++)
		{
			var rng = new Random(1000 + seed);
			var world = GenerateMap(rng, out _, out _);
			var teams = 1 + rng.Next(4);
			var managed = new GridVisionBackend();
			var native = NativeVisionBackend.Create()!;
			managed.Configure(world, teams);
			native.Configure(world, teams);
			var viewers = Enumerable.Range(1, 4 + rng.Next(20)).Select(i => RandomViewer(rng, (uint)i, world, teams)).ToArray();
			var targets = Enumerable.Range(100, 30).Select(i => new VisionTarget(Id((uint)i),
				world.OriginX + (float)rng.NextDouble() * world.WidthCells * world.CellSize,
				world.OriginY + (float)rng.NextDouble() * world.HeightCells * world.CellSize)).ToArray();
			AssertThat(native.UpdateViewers(viewers)).IsEqual(managed.UpdateViewers(viewers));
			AssertThat(native.UpdateTargets(targets)).IsEqual(managed.UpdateTargets(targets));
			for (ulong tick = 1; tick <= 4; tick++)
			{
				var context = $"map {seed}";
				AssertSameBatch(managed.Compute(tick), native.Compute(tick), context);
				AssertSame(managed, native, teams, tick, context);
				foreach (var target in targets)
				{
					for (ushort t = 0; t < teams; t++)
					{
						AssertThat(native.IsEntityVisible(t, target.Id)).IsEqual(managed.IsEntityVisible(t, target.Id));
					}
				}
				// Move some viewers, drop one, change a wall, retarget.
				var moved = Enumerable.Range(1, 3).Select(_ => RandomViewer(rng, (uint)rng.Next(1, viewers.Length + 1), world, teams)).ToArray();
				managed.UpdateViewers(moved);
				native.UpdateViewers(moved);
				var drop = Id((uint)rng.Next(1, viewers.Length + 1));
				AssertThat(native.RemoveViewer(drop)).IsEqual(managed.RemoveViewer(drop));
				world.SetBlocked(new CellCoord(rng.Next(world.WidthCells), rng.Next(world.HeightCells)), rng.Next(2) == 0);
				managed.SyncBlockers(world);
				native.SyncBlockers(world);
				var gone = Id((uint)(100 + rng.Next(30)));
				AssertThat(native.RemoveTarget(gone)).IsEqual(managed.RemoveTarget(gone));
			}
		}
	}

	[TestCase]
	[RequireGodotRuntime]
	public void ThousandViewersGiveTheSameVisibleSetInOneBoundaryCallPerUpdate()
	{
		if (NativeMissing())
		{
			return;
		}
		var rng = new Random(77);
		var world = new NavigationWorld(256, 256, 1f, 16);
		for (var i = 0; i < 256 * 256 / 25; i++)
		{
			world.SetBlocked(new CellCoord(rng.Next(256), rng.Next(256)), true);
		}
		var managed = new GridVisionBackend();
		var native = NativeVisionBackend.Create()!;
		managed.Configure(world, 2);
		native.Configure(world, 2);
		var viewers = Enumerable.Range(0, 1000).Select(i => new VisionViewer(Id((uint)i), (ushort)(i & 1),
			(float)rng.NextDouble() * 256, (float)rng.NextDouble() * 256, 8f)).ToArray();
		var calls = native.BoundaryCalls;
		native.UpdateViewers(viewers);
		AssertThat(native.BoundaryCalls - calls).IsEqual(1L);
		managed.UpdateViewers(viewers);
		calls = native.BoundaryCalls;
		var nativeBatch = native.Compute(1);
		AssertThat(native.BoundaryCalls - calls).IsEqual(1L);
		AssertSameBatch(managed.Compute(1), nativeBatch, "1,000 viewers");
		AssertSame(managed, native, 2, 1, "1,000 viewers");
		AssertThat(native.EstimatedBytes()).IsLess(4_000_000L);
	}

	[TestCase]
	[RequireGodotRuntime]
	public void CellBoundariesRoundTowardThePositiveSideInBothBackends()
	{
		if (NativeMissing())
		{
			return;
		}
		var world = new NavigationWorld(8, 8, 2f, 4, -4f, -4f);
		var managed = new GridVisionBackend();
		var native = NativeVisionBackend.Create()!;
		managed.Configure(world, 1);
		native.Configure(world, 1);
		foreach (var x in new[] { 0f, -1e-6f, 1e-6f, -4f, 11.999999f, 12f, -4.0001f })
		{
			var viewer = new[] { new VisionViewer(Id(1), 0, x, 0f, 2f) };
			managed.UpdateViewers(viewer);
			native.UpdateViewers(viewer);
			AssertSameBatch(managed.Compute(1), native.Compute(1), $"x={x}");
			AssertSame(managed, native, 1, 1, $"x={x}");
		}
		// Exactly on the boundary 0: (0 - -4) / 2 = 2.0, so cell 2.
		native.UpdateViewers(new[] { new VisionViewer(Id(1), 0, 0f, 0f, 0f) });
		native.Compute(2);
		AssertThat(native.IsVisible(0, new CellCoord(2, 2))).IsTrue();
		AssertThat(native.IsVisible(0, new CellCoord(1, 1))).IsFalse();
	}

	[TestCase]
	[RequireGodotRuntime]
	public void TheSwitchSelectsEitherBackend()
	{
		AssertThat(VisionBackends.Create(VisionImplementation.Managed)).IsInstanceOf<GridVisionBackend>();
		if (NativeMissing())
		{
			AssertThat(VisionBackends.Create(VisionImplementation.Auto)).IsInstanceOf<GridVisionBackend>();
			return;
		}
		AssertThat(VisionBackends.Create(VisionImplementation.Native)).IsInstanceOf<NativeVisionBackend>();
		AssertThat(VisionBackends.Create(VisionImplementation.Auto)).IsInstanceOf<NativeVisionBackend>();
	}
}
