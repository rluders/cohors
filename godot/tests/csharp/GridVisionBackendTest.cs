namespace Cohors.Tests;

using System;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Navigation.Grid;
using Cohors.Vision;
using static GdUnit4.Assertions;

/// <summary>M5-01: the C# grid vision backend (C-15, E-07). Pure C#, no Godot types.</summary>
[TestSuite]
public class GridVisionBackendTest
{
	private static EntityId Id(uint i) => new(i, 1);

	private static (NavigationWorld World, GridVisionBackend Vision) Setup(int teams = 2, int size = 24)
	{
		var world = new NavigationWorld(size, size, 1f, 8);
		var vision = new GridVisionBackend();
		vision.Configure(world, teams);
		return (world, vision);
	}

	private static VisionViewer Viewer(uint id, ushort team, float cellX, float cellY, float radius, float fx = 0f, float fy = 0f, float cone = 0f) =>
		new(Id(id), team, cellX + 0.5f, cellY + 0.5f, radius, fx, fy, cone);

	private static void Update(GridVisionBackend v, params VisionViewer[] viewers) => v.UpdateViewers(viewers);

	[TestCase]
	public void ViewerSeesEveryUnobstructedCellWithinRadiusAndNothingElse()
	{
		var (_, vision) = Setup();
		Update(vision, Viewer(1, 0, 12, 12, 5f));
		vision.Compute(1);
		for (var y = 0; y < 24; y++)
		{
			for (var x = 0; x < 24; x++)
			{
				var inRange = (x - 12) * (x - 12) + (y - 12) * (y - 12) <= 25;
				AssertThat(vision.IsVisible(0, new CellCoord(x, y))).IsEqual(inRange);
			}
		}
	}

	[TestCase]
	public void DiagonalWallDoesNotLeakVisionThroughCorner()
	{
		var (world, vision) = Setup();
		world.SetBlocked(new CellCoord(13, 12), true);
		world.SetBlocked(new CellCoord(12, 13), true);
		vision.SyncBlockers(world);
		Update(vision, Viewer(1, 0, 12, 12, 8f));
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, new CellCoord(13, 12))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(12, 13))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(13, 13))).IsFalse();
		AssertThat(vision.IsVisible(0, new CellCoord(14, 14))).IsFalse();
	}

	[TestCase]
	public void SingleBlockerDiagonalStillAllowsSight()
	{
		var (world, vision) = Setup();
		world.SetBlocked(new CellCoord(13, 12), true);
		vision.SyncBlockers(world);
		Update(vision, Viewer(1, 0, 12, 12, 8f));
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, new CellCoord(13, 13))).IsTrue();
	}

	[TestCase]
	public void WallBlocksCellsBehindItButIsItselfSeen()
	{
		var (world, vision) = Setup();
		for (var y = 0; y < 24; y++)
		{
			world.SetBlocked(new CellCoord(15, y), true);
		}
		vision.SyncBlockers(world);
		Update(vision, Viewer(1, 0, 12, 12, 8f));
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, new CellCoord(14, 12))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(15, 12))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(16, 12))).IsFalse();
		AssertThat(vision.IsVisible(0, new CellCoord(18, 14))).IsFalse();
		AssertThat(vision.IsVisible(0, new CellCoord(8, 12))).IsTrue();
	}

	[TestCase]
	public void VisionStateNeverWritesToTheNavigationWorld()
	{
		var (world, vision) = Setup();
		world.SetBlocked(new CellCoord(5, 5), true);
		var revision = world.Revision;
		Update(vision, Viewer(1, 0, 3, 3, 6f));
		vision.Compute(1);
		AssertThat(world.Revision).IsEqual(revision);
	}

	[TestCase]
	public void TeamsDoNotShareVisibility()
	{
		var (_, vision) = Setup();
		Update(vision, Viewer(1, 0, 3, 3, 3f), Viewer(2, 1, 20, 20, 3f));
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, new CellCoord(3, 3))).IsTrue();
		AssertThat(vision.IsVisible(1, new CellCoord(3, 3))).IsFalse();
		AssertThat(vision.IsVisible(1, new CellCoord(20, 20))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(20, 20))).IsFalse();
		AssertThat(vision.IsExplored(1, new CellCoord(3, 3))).IsFalse();
	}

	[TestCase]
	public void ExploredCellsStayExploredAfterTheyStopBeingVisible()
	{
		var (_, vision) = Setup();
		Update(vision, Viewer(1, 0, 3, 3, 3f));
		vision.Compute(1);
		Update(vision, Viewer(1, 0, 20, 20, 3f));
		var batch = vision.Compute(2);
		var cell = new CellCoord(3, 3);
		AssertThat(vision.IsVisible(0, cell)).IsFalse();
		AssertThat(vision.IsExplored(0, cell)).IsTrue();
		AssertThat(batch.VisionChanged.Single().HiddenCells).Contains(3 * 24 + 3);
		// Returning does not count the cells as newly explored.
		Update(vision, Viewer(1, 0, 3, 3, 3f));
		var back = vision.Compute(3);
		AssertThat(back.VisionChanged.Single().NewlyExploredCount).IsEqual(0);
	}

	[TestCase]
	public void ChangesAreBatchedOncePerTeamPerTick()
	{
		var (_, vision) = Setup();
		var viewers = Enumerable.Range(0, 40).Select(i => Viewer((uint)i, (ushort)(i % 2), 2 + i % 20, 2 + i / 2, 3f)).ToArray();
		vision.UpdateViewers(viewers);
		var batch = vision.Compute(7);
		AssertThat(batch.Tick).IsEqual(7UL);
		AssertThat(batch.VisionChanged.Count).IsEqual(2);
		AssertThat(batch.VisionChanged.Select(c => (int)c.Team).OrderBy(t => t).ToArray()).IsEqual(new[] { 0, 1 });
		AssertThat(batch.VisionChanged.All(c => c.Tick == 7UL && c.HiddenCells.Length == 0 && c.RevealedCells.Length > 0)).IsTrue();
		// Nothing changed: an empty batch, and cheap repeats.
		AssertThat(vision.Compute(8).IsEmpty).IsTrue();
		// Moving one viewer reports only the difference.
		var moved = viewers[0] with { X = viewers[0].X + 1f };
		vision.UpdateViewers(new[] { moved });
		var delta = vision.Compute(9).VisionChanged.Single();
		AssertThat(delta.Team).IsEqual((ushort)0);
		AssertThat(delta.RevealedCells.Length).IsLess(30);
	}

	[TestCase]
	public void EntitiesAreRevealedAndHiddenInBatches()
	{
		var (_, vision) = Setup();
		vision.UpdateTargets(new[] { new VisionTarget(Id(10), 12.5f, 12.5f), new VisionTarget(Id(11), 13.5f, 12.5f), new VisionTarget(Id(12), 22.5f, 22.5f) });
		Update(vision, Viewer(1, 0, 11, 12, 4f));
		var batch = vision.Compute(1);
		var revealed = batch.EntityRevealed.Single();
		AssertThat(revealed.Team).IsEqual((ushort)0);
		AssertThat(revealed.Entities).IsEqual(new[] { Id(10), Id(11) });
		AssertThat(vision.IsEntityVisible(0, Id(10))).IsTrue();
		AssertThat(vision.IsEntityVisible(1, Id(10))).IsFalse();
		AssertThat(batch.EntityHidden.Count).IsEqual(0);
		vision.RemoveViewer(Id(1));
		var hidden = vision.Compute(2).EntityHidden.Single();
		AssertThat(hidden.Entities).IsEqual(new[] { Id(10), Id(11) });
		// Removing a visible target reports it hidden too.
		Update(vision, Viewer(1, 0, 11, 12, 4f));
		vision.Compute(3);
		vision.RemoveTarget(Id(10));
		AssertThat(vision.Compute(4).EntityHidden.Single().Entities).IsEqual(new[] { Id(10) });
	}

	[TestCase]
	public void FacingConeLimitsTheViewToItsArc()
	{
		var (_, vision) = Setup();
		// 90-degree cone facing +x.
		Update(vision, Viewer(1, 0, 12, 12, 6f, 1f, 0f, MathF.PI / 2f));
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, new CellCoord(16, 12))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(15, 14))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(14, 14))).IsTrue(); // exactly on the 45-degree edge: inclusive
		AssertThat(vision.IsVisible(0, new CellCoord(13, 15))).IsFalse();
		AssertThat(vision.IsVisible(0, new CellCoord(8, 12))).IsFalse();
		AssertThat(vision.IsVisible(0, new CellCoord(12, 12))).IsTrue(); // own cell
		AssertThat(vision.IsVisible(0, new CellCoord(11, 12))).IsFalse();
	}

	[TestCase]
	public void BlockerEditsAreAppliedOnSync()
	{
		var (world, vision) = Setup();
		Update(vision, Viewer(1, 0, 4, 12, 8f));
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, new CellCoord(10, 12))).IsTrue();
		world.SetBlocked(new CellCoord(7, 12), true);
		vision.SyncBlockers(world);
		var batch = vision.Compute(2);
		AssertThat(vision.IsVisible(0, new CellCoord(10, 12))).IsFalse();
		AssertThat(batch.VisionChanged.Single().HiddenCells).Contains(12 * 24 + 10);
	}

	[TestCase]
	public void InvalidInputIsRejectedWithoutCrashing()
	{
		var (_, vision) = Setup(teams: 2);
		var accepted = vision.UpdateViewers(new[]
		{
			Viewer(1, 5, 3, 3, 3f),
			Viewer(2, 0, 3, 3, float.NaN),
			new VisionViewer(EntityId.Invalid, 0, 1f, 1f, 3f),
			Viewer(3, 0, 3, 3, 3f),
		});
		AssertThat(accepted).IsEqual(1);
		// A viewer outside the grid sees nothing.
		Update(vision, Viewer(4, 1, -50, -50, 5f));
		vision.Compute(1);
		AssertThat(vision.IsVisible(1, new CellCoord(0, 0))).IsFalse();
		AssertThat(vision.IsVisible(9, new CellCoord(0, 0))).IsFalse();
		AssertThat(vision.IsVisible(0, new CellCoord(-1, 0))).IsFalse();
	}

	// --- #446: timed reveals -----------------------------------------------------------------------

	[TestCase]
	public void AreaRevealSeesThroughWallsAndIsNoTargetOrViewer()
	{
		var (world, vision) = Setup();
		world.SetBlocked(new CellCoord(14, 12), true);
		vision.SyncBlockers(world);
		vision.UpdateTargets(new[] { new VisionTarget(Id(7), 16.5f, 12.5f) });
		AssertThat(vision.SetReveal(1, new VisionReveal(0, 12.5f, 12.5f, 5f))).IsTrue();
		var batch = vision.Compute(1);
		AssertThat(vision.IsVisible(0, new CellCoord(16, 12))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(17, 12))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(18, 12))).IsFalse();
		AssertThat(vision.IsEntityVisible(0, Id(7))).IsTrue();
		AssertThat(vision.IsVisible(1, new CellCoord(12, 12))).IsFalse(); // only its team
		AssertThat(batch.EntityRevealed.Single().Entities).IsEqual(new[] { Id(7) });
		// With line of sight the wall hides what is behind it.
		vision.SetReveal(1, new VisionReveal(0, 12.5f, 12.5f, 5f, LineOfSight: true));
		vision.Compute(2);
		AssertThat(vision.IsVisible(0, new CellCoord(14, 12))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(16, 12))).IsFalse();
		AssertThat(vision.IsEntityVisible(0, Id(7))).IsFalse();
		AssertThat(vision.RemoveReveal(1)).IsTrue();
		AssertThat(vision.RemoveReveal(1)).IsFalse();
		vision.Compute(3);
		AssertThat(vision.IsVisible(0, new CellCoord(12, 12))).IsFalse();
		AssertThat(vision.IsExplored(0, new CellCoord(12, 12))).IsTrue();
	}

	[TestCase]
	public void EntityRevealFollowsItsTargetAndRadiusZeroShowsItAlone()
	{
		var (_, vision) = Setup();
		vision.UpdateTargets(new[] { new VisionTarget(Id(7), 5.5f, 5.5f), new VisionTarget(Id(8), 5.6f, 5.6f) });
		vision.SetReveal(1, new VisionReveal(0, 0f, 0f, 0f, Entity: Id(7)));
		vision.Compute(1);
		AssertThat(vision.IsEntityVisible(0, Id(7))).IsTrue();
		AssertThat(vision.IsEntityVisible(0, Id(8))).IsFalse();
		AssertThat(vision.IsVisible(0, new CellCoord(5, 5))).IsFalse();
		vision.SetReveal(1, new VisionReveal(0, 0f, 0f, 2f, Entity: Id(7)));
		vision.UpdateTargets(new[] { new VisionTarget(Id(7), 15.5f, 15.5f) });
		vision.Compute(2);
		AssertThat(vision.IsVisible(0, new CellCoord(17, 15))).IsTrue();
		AssertThat(vision.IsVisible(0, new CellCoord(5, 5))).IsFalse();
		// An untracked entity: the reveal shows nothing.
		vision.RemoveTarget(Id(7));
		vision.Compute(3);
		AssertThat(vision.IsVisible(0, new CellCoord(15, 15))).IsFalse();
	}

	[TestCase]
	public void BadRevealsAreRejected()
	{
		var (_, vision) = Setup(teams: 2);
		AssertThat(vision.SetReveal(1, new VisionReveal(2, 1f, 1f, 1f))).IsFalse();
		AssertThat(vision.SetReveal(1, new VisionReveal(0, float.NaN, 1f, 1f))).IsFalse();
		AssertThat(vision.SetReveal(1, new VisionReveal(0, 1f, 1f, -1f))).IsFalse();
		AssertThat(vision.SetReveal(1, new VisionReveal(0, 1f, 1f, 1f, Height: float.PositiveInfinity))).IsFalse();
		AssertThat(vision.RevealCount).IsEqual(0);
	}
}
