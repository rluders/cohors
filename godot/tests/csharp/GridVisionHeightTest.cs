namespace Cohors.Tests;

using System;
using System.Linq;
using System.Runtime.CompilerServices;
using GdUnit4;
using Cohors.Core;
using Cohors.Environment;
using Cohors.Navigation.Grid;
using Cohors.Vision;
using static GdUnit4.Assertions;

/// <summary>M8-07: the opt-in height-aware 2.5D policy of the grid vision backend, reading the shared M8-10 environment snapshot. Pure C#, no Godot types.</summary>
[TestSuite]
public class GridVisionHeightTest
{
	private static EntityId Id(uint i) => new(i, 1);
	private static CellCoord C(int x, int y) => new(x, y);

	private static readonly ConditionalWeakTable<NavigationWorld, EnvironmentGeometryPublisher> Publishers = new();

	private static EnvironmentGeometryPublisher PublisherOf(NavigationWorld world) =>
		Publishers.GetValue(world, w => new EnvironmentGeometryPublisher(w));

	/// <summary>The host's tick boundary: flat blockers sync, the environment commits, vision gets the new snapshot.</summary>
	private static void Sync(NavigationWorld world, GridVisionBackend vision)
	{
		vision.SyncBlockers(world);
		vision.SetEnvironment(PublisherOf(world).Commit());
	}

	/// <summary>Stages an occluder top (NaN clears it back to unknown data) and commits.</summary>
	private static void Top(NavigationWorld world, GridVisionBackend vision, CellCoord cell, float top)
	{
		if (float.IsNaN(top))
		{
			PublisherOf(world).StageOcclusion(cell, OcclusionState.Unknown);
		}
		else
		{
			PublisherOf(world).StageOcclusion(cell, OcclusionState.Occluder, top);
		}
		Sync(world, vision);
	}

	private static (NavigationWorld World, GridVisionBackend Vision) Setup(bool heightAware = true, HeightAwareOptions? options = null)
	{
		var world = new NavigationWorld(24, 24, 1f, 8);
		var vision = new GridVisionBackend();
		vision.Configure(world, 2);
		if (heightAware)
		{
			vision.EnableHeightAware(options);
		}
		Sync(world, vision);
		return (world, vision);
	}

	private static VisionViewer Viewer(uint id, int cx, int cy, float eye, float radius = 20f, ushort team = 0) =>
		new(Id(id), team, cx + 0.5f, cy + 0.5f, radius, EyeHeight: eye);

	private static void Raise(NavigationWorld world, GridVisionBackend vision, int x, int y, float elevation)
	{
		world.SetElevation(C(x, y), elevation);
		Sync(world, vision);
	}

	private static bool Sees(GridVisionBackend vision, VisionViewer viewer, int tx, int ty)
	{
		vision.UpdateViewers(new[] { viewer });
		vision.Compute(1);
		return vision.IsVisible(viewer.Team, C(tx, ty));
	}

	[TestCase]
	public void FlatPolicyIgnoresElevationAndHeights()
	{
		var (world, vision) = Setup(heightAware: false);
		Raise(world, vision, 8, 12, 50f);
		Top(world, vision, C(9, 12), 99f);
		AssertThat(vision.Policy).IsEqual(VisionPolicy.Flat);
		AssertThat(Sees(vision, Viewer(1, 2, 12, 1.6f), 14, 12)).IsTrue();
	}

	[TestCase]
	public void RidgeBlocksLowViewerButNotElevatedViewer()
	{
		var (world, vision) = Setup();
		for (var y = 0; y < 24; y++)
		{
			world.SetElevation(C(8, y), 5f);
		}
		Sync(world, vision);
		AssertThat(Sees(vision, Viewer(1, 2, 12, 1.6f), 14, 12)).IsFalse();
		AssertThat(Sees(vision, Viewer(1, 2, 12, 1.6f), 7, 12)).IsTrue();
		AssertThat(Sees(vision, Viewer(1, 2, 12, 1.6f), 8, 12)).IsTrue(); // the ridge's own cell is seen
		// Elevated viewer: standing on a 20-unit hill sees over the 5-unit ridge.
		var (world2, vision2) = Setup();
		for (var y = 0; y < 24; y++)
		{
			world2.SetElevation(C(8, y), 5f);
		}
		world2.SetElevation(C(2, 12), 20f);
		Sync(world2, vision2);
		AssertThat(Sees(vision2, Viewer(1, 2, 12, 1.6f), 14, 12)).IsTrue();
	}

	[TestCase]
	public void ElevatedTargetBehindLowGroundIsSeenAndDeepTargetIsNot()
	{
		var (world, vision) = Setup();
		world.SetElevation(C(8, 12), 3f); // low rise between
		world.SetElevation(C(14, 12), 6f); // target on a platform above the rise
		Sync(world, vision);
		AssertThat(Sees(vision, Viewer(1, 2, 12, 1.6f), 14, 12)).IsTrue();
		AssertThat(Sees(vision, Viewer(1, 2, 12, 1.6f), 12, 12)).IsFalse(); // ground-level cell behind the rise
	}

	[TestCase]
	public void StraightRampDoesNotOccludeItself()
	{
		var (world, vision) = Setup();
		for (var x = 0; x < 24; x++)
		{
			for (var y = 0; y < 24; y++)
			{
				world.SetElevation(C(x, y), x * 0.5f);
			}
		}
		Sync(world, vision);
		AssertThat(Sees(vision, Viewer(1, 2, 12, 1.6f), 20, 12)).IsTrue();
		AssertThat(vision.IsVisible(0, C(20, 12))).IsTrue();
	}

	[TestCase]
	public void ObstacleHeightDecidesAndRayExactlyAtTheTopPasses()
	{
		var wall = C(4, 12);
		// Blocked wall of top 2 between viewer (x=0) and target (x=8): the ray is at t=0.5 over the wall.
		var (world, v2) = Setup();
		world.SetBlocked(wall, true);
		Top(world, v2, wall, 2f);
		Sync(world, v2);
		AssertThat(Sees(v2, Viewer(1, 0, 12, 1f), 8, 12)).IsFalse(); // ray 0.5 < 2
		AssertThat(Sees(v2, Viewer(1, 0, 12, 4f), 8, 12)).IsTrue(); // ray exactly 2.0: inclusive, passes
		AssertThat(Sees(v2, Viewer(1, 0, 12, 3.999f), 8, 12)).IsFalse(); // just under
		AssertThat(Sees(v2, Viewer(1, 0, 12, 1f), 4, 12)).IsTrue(); // the wall itself is seen
	}

	[TestCase]
	public void BlockedCellWithoutHeightDataUsesFiniteDefaultNotInfiniteWall()
	{
		var (world, vision) = Setup(options: new HeightAwareOptions(DefaultBlockerHeight: 2f));
		world.SetBlocked(C(4, 12), true);
		Sync(world, vision);
		AssertThat(Sees(vision, Viewer(1, 0, 12, 0.5f), 8, 12)).IsFalse();
		AssertThat(Sees(vision, Viewer(1, 0, 12, 10f), 8, 12)).IsTrue();
	}

	[TestCase]
	public void SameCellOutOfBoundsAndCornerRules()
	{
		var (world, vision) = Setup();
		AssertThat(Sees(vision, Viewer(1, 5, 5, 0f), 5, 5)).IsTrue();
		vision.UpdateViewers(new[] { new VisionViewer(Id(2), 1, -40f, -40f, 10f, EyeHeight: 5f) });
		vision.Compute(2);
		AssertThat(vision.IsVisible(1, C(0, 0))).IsFalse();
		// Two touching low occluders on a diagonal: no leak through the shared corner; one alone lets it pass.
		world.SetBlocked(C(13, 12), true);
		world.SetBlocked(C(12, 13), true);
		Sync(world, vision);
		AssertThat(Sees(vision, Viewer(3, 12, 12, 0.5f), 13, 13)).IsFalse();
		AssertThat(Sees(vision, Viewer(3, 12, 12, 0.5f), 14, 14)).IsFalse();
		world.SetBlocked(C(12, 13), false);
		Sync(world, vision);
		AssertThat(Sees(vision, Viewer(3, 12, 12, 0.5f), 13, 13)).IsTrue();
	}

	[TestCase]
	public void StagedGeometryEditsApplyAtNextComputeAsOneBatch()
	{
		var (world, vision) = Setup();
		vision.UpdateTargets(new[] { new VisionTarget(Id(50), 12.5f, 12.5f) });
		vision.UpdateViewers(new[] { Viewer(1, 4, 12, 1.6f) });
		AssertThat(vision.Compute(1).EntityRevealed.Single().Entities).IsEqual(new[] { Id(50) });
		PublisherOf(world).StageOcclusion(C(8, 12), OcclusionState.Occluder, 6f);
		vision.SetEnvironment(PublisherOf(world).Current);
		AssertThat(vision.Compute(2).VisionChanged.Count).IsEqual(0); // staged, not committed: invisible to vision
		Sync(world, vision); // the tick boundary commits
		var batch = vision.Compute(3);
		var change = batch.VisionChanged.Single();
		AssertThat(change.Team).IsEqual((ushort)0);
		AssertThat(change.HiddenCells).Contains(12 * 24 + 12);
		AssertThat(change.RevealedCells.Length).IsEqual(0);
		AssertThat(batch.EntityHidden.Single().Entities).IsEqual(new[] { Id(50) });
		Top(world, vision, C(8, 12), float.NaN); // cleared: visible again, explored kept
		var back = vision.Compute(4);
		AssertThat(back.EntityRevealed.Single().Entities).IsEqual(new[] { Id(50) });
		AssertThat(back.VisionChanged.Single().NewlyExploredCount).IsEqual(0);
	}

	[TestCase]
	public void ElevationChangeAfterSyncInvalidatesVisibility()
	{
		var (world, vision) = Setup();
		vision.UpdateViewers(new[] { Viewer(1, 2, 12, 1.6f) });
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, C(14, 12))).IsTrue();
		Raise(world, vision, 8, 12, 9f);
		vision.Compute(2);
		AssertThat(vision.IsVisible(0, C(14, 12))).IsFalse();
	}

	[TestCase]
	public void ConeAndTeamsStillApplyAndResultIsDeterministic()
	{
		var (world, vision) = Setup();
		Raise(world, vision, 8, 12, 9f);
		vision.UpdateViewers(new[]
		{
			new VisionViewer(Id(1), 0, 2.5f, 12.5f, 20f, 1f, 0f, MathF.PI / 2f, 1.6f),
			Viewer(2, 2, 12, 1.6f, team: 1),
		});
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, C(1, 12))).IsFalse(); // behind the cone
		AssertThat(vision.IsVisible(1, C(1, 12))).IsTrue(); // team 1 has no cone
		AssertThat(vision.IsVisible(0, C(14, 12))).IsFalse(); // ridge
		var again = new GridVisionBackend();
		again.Configure(world, 2);
		again.EnableHeightAware();
		again.SetEnvironment(PublisherOf(world).Current);
		again.UpdateViewers(new[]
		{
			Viewer(2, 2, 12, 1.6f, team: 1),
			new VisionViewer(Id(1), 0, 2.5f, 12.5f, 20f, 1f, 0f, MathF.PI / 2f, 1.6f),
		});
		again.Compute(1);
		for (var i = 0; i < 24 * 24; i++)
		{
			var cell = C(i % 24, i / 24);
			AssertThat(again.IsVisible(0, cell)).IsEqual(vision.IsVisible(0, cell));
			AssertThat(again.IsVisible(1, cell)).IsEqual(vision.IsVisible(1, cell));
		}
	}

	[TestCase]
	public void TraceRayExplainsTheBlockingCell()
	{
		var (world, vision) = Setup();
		Raise(world, vision, 8, 12, 5f);
		var trace = vision.TraceRay(C(2, 12), 1.6f, C(14, 12));
		AssertThat(trace.Visible).IsFalse();
		var blocker = trace.FirstBlocker;
		AssertThat(blocker.HasValue).IsTrue();
		AssertThat(blocker!.Value.Cell).IsEqual(C(8, 12));
		AssertThat(blocker.Value.OccluderTop).IsEqual(5d);
		AssertThat(blocker.Value.RayHeight < 5d).IsTrue();
		AssertThat(trace.Samples.Count).IsEqual(11);
		AssertThat(vision.TraceRay(C(2, 12), 12f, C(14, 12)).Visible).IsTrue();
		AssertThat(vision.TraceRay(C(-1, 0), 1f, C(3, 3)).InBounds).IsFalse();
	}

	[TestCase]
	public void OffAxisPlanarRampDoesNotOccludeItself()
	{
		var world = new NavigationWorld(5, 3, 1f, 8);
		var vision = new GridVisionBackend();
		vision.Configure(world, 2);
		vision.EnableHeightAware();
		for (var x = 0; x < 5; x++)
		{
			for (var y = 0; y < 3; y++)
			{
				world.SetElevation(C(x, y), 2f + 0.5f * x - y);
			}
		}
		Sync(world, vision);
		// Terrain along the segment (0,0)->(4,2) stays at height 2, the ray starts 1.6 above it.
		AssertThat(Sees(vision, Viewer(1, 0, 0, 1.6f, 5f), 4, 2)).IsTrue();
		AssertThat(vision.TraceRay(C(0, 0), 1.6f, C(4, 2)).FirstBlocker.HasValue).IsFalse();
	}

	[TestCase]
	public void FirstBlockerIgnoresOccluderTheCornerRuleLetsPass()
	{
		var (world, vision) = Setup();
		Top(world, vision, C(1, 0), 5f);
		var trace = vision.TraceRay(C(0, 0), 1.6f, C(1, 1));
		AssertThat(trace.Visible).IsTrue();
		AssertThat(trace.Samples.Any(s => s.Occludes)).IsTrue();
		AssertThat(trace.FirstBlocker.HasValue).IsFalse();
	}

	[TestCase]
	public void NonFiniteEyeHeightIsRejected()
	{
		var (_, vision) = Setup();
		AssertThat(vision.UpdateViewers(new[] { Viewer(1, 2, 12, float.NaN) })).IsEqual(0);
		AssertThat(vision.TraceRay(C(2, 12), float.NaN, C(14, 12)).InBounds).IsFalse();
	}

	[TestCase]
	public void WithoutAnEnvironmentSnapshotThePolicyStaysFlat()
	{
		var (_, vision) = Setup(heightAware: false);
		vision.SetEnvironment(null);
		vision.EnableHeightAware();
		AssertThat(vision.Policy).IsEqual(VisionPolicy.Flat);
		AssertThat(Sees(vision, Viewer(1, 2, 12, 1.6f), 14, 12)).IsTrue();
	}

	[TestCase]
	public void SnapshotWithAnotherLayoutIsRejected()
	{
		var (_, vision) = Setup();
		var other = new EnvironmentGeometryPublisher(new NavigationWorld(10, 10, 1f, 8));
		AssertThrown(() => vision.SetEnvironment(other.Current)).IsInstanceOf<ArgumentException>();
	}

	[TestCase]
	public void UnknownAndOpenCellsOccludeAsTerrainOnly()
	{
		var (world, vision) = Setup();
		PublisherOf(world).StageOcclusion(C(8, 12), OcclusionState.Open);
		Sync(world, vision);
		AssertThat(Sees(vision, Viewer(1, 2, 12, 1.6f), 14, 12)).IsTrue();
	}

	// --- #352: per-viewer height and target height ------------------------------------------------------------

	/// <summary>A wall of 5-unit occluders at x = 8 across the whole map.</summary>
	private static void Ridge(NavigationWorld world, GridVisionBackend vision, float top = 5f)
	{
		for (var y = 0; y < 24; y++)
		{
			PublisherOf(world).StageOcclusion(C(8, y), OcclusionState.Occluder, top);
		}
		Sync(world, vision);
	}

	private static VisionViewer Flyer(uint id, int cx, int cy, float height, float eye = 0f, ushort team = 0) =>
		new(Id(id), team, cx + 0.5f, cy + 0.5f, 20f, EyeHeight: eye, Height: height);

	[TestCase]
	public void ViewerHeightLiftsTheEyeOverTheRidge()
	{
		var (world, vision) = Setup();
		Ridge(world, vision);
		vision.UpdateViewers(new[] { Flyer(1, 2, 12, float.NaN, 1.6f), Flyer(2, 2, 12, 12f, team: 1) });
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, C(14, 12))).IsFalse(); // the tank: eye 1.6 on the ground
		AssertThat(vision.IsVisible(1, C(14, 12))).IsTrue(); // the aircraft at 12 sees over the 5-unit ridge
		AssertThat(vision.IsVisible(1, C(9, 12))).IsFalse(); // the ground right behind the ridge stays in its shadow
	}

	[TestCase]
	public void ViewerHeightIsNeverBelowItsCellsGround()
	{
		var (world, vision) = Setup();
		Ridge(world, vision);
		world.SetElevation(C(2, 12), 20f);
		Sync(world, vision);
		// A unit whose y is under its hill still has its eye on the hill.
		AssertThat(Sees(vision, Flyer(1, 2, 12, 0f, 1.6f), 14, 12)).IsTrue();
	}

	[TestCase]
	public void TargetAtAltitudeBehindTheRidgeIsSeenAndItsCellIsNot()
	{
		var (world, vision) = Setup();
		Ridge(world, vision);
		vision.UpdateViewers(new[] { Flyer(1, 2, 12, float.NaN, 1.6f) });
		vision.UpdateTargets(new[]
		{
			new VisionTarget(Id(50), 14.5f, 12.5f, 12f), // an aircraft behind the ridge
			new VisionTarget(Id(51), 15.5f, 12.5f), // a boat on the ground behind it
			new VisionTarget(Id(52), 16.5f, 12.5f, 2f), // low flyer, still in the ridge's shadow
		});
		var batch = vision.Compute(1);
		AssertThat(batch.EntityRevealed.Single().Entities).IsEqual(new[] { Id(50) });
		AssertThat(vision.IsVisible(0, C(14, 12))).IsFalse(); // the target is seen, not the ground under it
		AssertThat(vision.IsEntityVisible(0, Id(51))).IsFalse();
		AssertThat(vision.IsEntityVisible(0, Id(52))).IsFalse();
		// Out of range or outside the cone, altitude does not help.
		vision.UpdateViewers(new[] { new VisionViewer(Id(1), 0, 2.5f, 12.5f, 20f, -1f, 0f, MathF.PI / 2f, 1.6f) });
		AssertThat(vision.Compute(2).EntityHidden.Single().Entities).IsEqual(new[] { Id(50) });
		vision.UpdateViewers(new[] { new VisionViewer(Id(1), 0, 2.5f, 12.5f, 8f, EyeHeight: 1.6f) });
		vision.Compute(3);
		AssertThat(vision.IsEntityVisible(0, Id(50))).IsFalse();
	}

	[TestCase]
	public void FlatPolicyIgnoresViewerAndTargetHeights()
	{
		var (world, vision) = Setup(heightAware: false);
		world.SetBlocked(C(8, 12), true);
		vision.SyncBlockers(world);
		vision.UpdateViewers(new[] { Flyer(1, 2, 12, 50f, 1.6f) });
		vision.UpdateTargets(new[] { new VisionTarget(Id(50), 14.5f, 12.5f, 50f), new VisionTarget(Id(51), 14.5f, 16.5f, 50f) });
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, C(14, 12))).IsFalse(); // the wall hides it whatever the heights
		AssertThat(vision.IsEntityVisible(0, Id(50))).IsFalse();
		AssertThat(vision.IsEntityVisible(0, Id(51))).IsTrue();
	}

	[TestCase]
	public void UnchangedCellsAndHeightBandsDoNotRecompute()
	{
		var (world, vision) = Setup(options: new HeightAwareOptions(HeightBand: 0.5f));
		Ridge(world, vision);
		vision.UpdateViewers(new[] { Flyer(1, 2, 12, 3.4f) });
		vision.UpdateTargets(new[] { new VisionTarget(Id(50), 14.5f, 12.5f, 1f) });
		AssertThat(vision.Compute(1).IsEmpty).IsFalse();
		// Moving inside the same cell and drifting under one band changes nothing and costs no recompute.
		AssertThat(vision.UpdateViewers(new[] { new VisionViewer(Id(1), 0, 2.9f, 12.1f, 20f, Height: 3.7f) })).IsEqual(1);
		AssertThat(vision.UpdateTargets(new[] { new VisionTarget(Id(50), 14.1f, 12.9f, 1.4f) })).IsEqual(1);
		AssertThat(vision.Compute(2).IsEmpty).IsTrue();
		AssertThat(vision.IsVisible(0, C(14, 12))).IsFalse(); // still computed with the height of 3.4
		// More than a band up: recompute, now over the ridge.
		vision.UpdateViewers(new[] { Flyer(1, 2, 12, 12f) });
		AssertThat(vision.Compute(3).VisionChanged.Single().RevealedCells).Contains(12 * 24 + 14);
		AssertThat(vision.IsEntityVisible(0, Id(50))).IsTrue();
		// A new cell always recomputes.
		vision.UpdateViewers(new[] { Flyer(1, 3, 12, 12f) });
		AssertThat(vision.Compute(4).IsEmpty).IsFalse();
	}

	[TestCase]
	public void TargetAtAltitudeIsJudgedPerTeam()
	{
		var (world, vision) = Setup();
		Ridge(world, vision);
		// Team 1's viewers come first and neither reaches the aircraft; team 0's second viewer does.
		vision.UpdateViewers(new[]
		{
			new VisionViewer(Id(1), 1, 2.5f, 2.5f, 4f, EyeHeight: 1.6f),
			new VisionViewer(Id(2), 0, 2.5f, 20.5f, 4f, EyeHeight: 1.6f),
			new VisionViewer(Id(3), 1, 2.5f, 12.5f, 20f, 0f, 1f, MathF.PI / 4f, 1.6f), // faces away (+y)
			new VisionViewer(Id(4), 0, 2.5f, 12.5f, 20f, EyeHeight: 1.6f),
		});
		vision.UpdateTargets(new[] { new VisionTarget(Id(50), 14.5f, 12.5f, 12f) });
		var batch = vision.Compute(1);
		AssertThat(batch.EntityRevealed.Single().Team).IsEqual((ushort)0);
		AssertThat(vision.IsEntityVisible(0, Id(50))).IsTrue();
		AssertThat(vision.IsEntityVisible(1, Id(50))).IsFalse();
		// Team 1's viewer turns towards it: now both teams see it.
		vision.UpdateViewers(new[] { new VisionViewer(Id(3), 1, 2.5f, 12.5f, 20f, 1f, 0f, MathF.PI / 4f, 1.6f) });
		vision.Compute(2);
		AssertThat(vision.IsEntityVisible(1, Id(50))).IsTrue();
		AssertThat(vision.IsVisible(1, C(14, 12))).IsFalse();
	}
}
