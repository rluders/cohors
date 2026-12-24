namespace Cohors.Tests;

using GdUnit4;
using Cohors.Combat;
using Cohors.Environment;
using Cohors.Movement;
using Cohors.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>M8-09: directional cover and terrain facts over a grid, and game-owned policies on top.</summary>
[TestSuite]
public class CoverQueryTest
{
	// 20x20 grid, 1 unit cells. Attacker west at (2.5, 5.5), target east at (8.5, 5.5).
	/// <summary>Stages edits on the shared publisher; <see cref="Geo"/> commits and reads the new snapshot.</summary>
	private sealed class Fixture
	{
		public readonly NavigationWorld World = new(20, 20, 1f, 8);
		public readonly EnvironmentGeometryPublisher Publisher;
		public Fixture() { Publisher = new EnvironmentGeometryPublisher(World); }
		public SnapshotCoverGeometry Geo => new(Publisher.Commit());
		public void SetOccluder(int x, int y, float top) => Publisher.StageOcclusion(new CellCoord(x, y), OcclusionState.Occluder, top);
		public void ClearOccluder(int x, int y) => Publisher.StageOcclusion(new CellCoord(x, y), OcclusionState.Unknown);
		public void SetTag(int x, int y, ushort tag) => Publisher.StageTerrainTag(new CellCoord(x, y), tag);
	}

	private static CoverRequest West(float radius = 0f, float aH = 1f, float tH = 1f) =>
		new(new Vec2(2.5f, 5.5f), aH, new Vec2(8.5f, 5.5f), tH, radius);

	private static CoverRequest East(float radius = 0f) =>
		new(new Vec2(8.5f, 5.5f), 1f, new Vec2(2.5f, 5.5f), 1f, radius);

	[TestCase]
	public void OpenGroundIsNoCover()
	{
		var r = CoverQuery.Evaluate(new Fixture().Geo, West(0.4f));
		AssertThat(r.Status).IsEqual(EnvironmentQueryStatus.Ok);
		AssertThat(r.Class).IsEqual(CoverClass.None);
		AssertThat(r.Exposure).IsEqual(1f);
		AssertThat(r.FirstBlockingCellX).IsEqual(-1);
	}

	[TestCase]
	public void HighWallInTheWayIsFullCoverAndReportsTheCell()
	{
		var f = new Fixture();
		f.SetOccluder(5, 5, 3f);
		var r = CoverQuery.Evaluate(f.Geo, West());
		AssertThat(r.Class).IsEqual(CoverClass.Full);
		AssertThat(r.Exposure).IsEqual(0f);
		AssertThat(r.FirstBlockingCellX).IsEqual(5);
		AssertThat(r.FirstBlockingCellY).IsEqual(5);
	}

	[TestCase]
	public void CoverIsDirectional()
	{
		var f = new Fixture();
		f.SetOccluder(10, 5, 3f); // beyond the target, west->east
		AssertThat(CoverQuery.Evaluate(f.Geo, West()).Class).IsEqual(CoverClass.None);
		// From the east, the wall at x=10 is behind the attacker; still nothing between them.
		AssertThat(CoverQuery.Evaluate(f.Geo, East()).Class).IsEqual(CoverClass.None);
		// A wall right next to the target on its attacker side covers it from there only.
		f.SetOccluder(7, 5, 3f);
		var geo = f.Geo;
		AssertThat(CoverQuery.Evaluate(geo, West()).Class).IsEqual(CoverClass.Full);
		// An attacker on the far side is covered by the other wall (x=10), not by the one at x=7.
		var behind = new CoverRequest(new Vec2(12.5f, 5.5f), 1f, new Vec2(8.5f, 5.5f), 1f, 0f);
		var fromBehind = CoverQuery.Evaluate(geo, behind);
		AssertThat(fromBehind.Class).IsEqual(CoverClass.Full);
		AssertThat(fromBehind.FirstBlockingCellX).IsEqual(10);
	}

	[TestCase]
	public void NarrowBlockerPartlyCoversALargeTarget()
	{
		var f = new Fixture();
		f.SetOccluder(5, 5, 3f);
		var geo = f.Geo;
		var small = CoverQuery.Evaluate(geo, West(0f));
		var large = CoverQuery.Evaluate(geo, West(1.2f));
		AssertThat(small.Class).IsEqual(CoverClass.Full);
		AssertThat(large.BlockedSamples).IsGreater(0);
		AssertThat(large.BlockedSamples).IsLess(large.SampleCount);
		AssertThat(large.Class == CoverClass.Light || large.Class == CoverClass.Heavy).IsTrue();
	}

	[TestCase]
	public void MoreBlockersCoverMore()
	{
		var f = new Fixture();
		f.SetOccluder(5, 5, 3f);
		var one = CoverQuery.Evaluate(f.Geo, West(1.2f));
		f.SetOccluder(5, 4, 3f);
		f.SetOccluder(5, 6, 3f);
		var three = CoverQuery.Evaluate(f.Geo, West(1.2f));
		AssertThat(three.BlockedSamples).IsGreater(one.BlockedSamples);
		AssertThat(three.Exposure).IsLess(one.Exposure);
	}

	[TestCase]
	public void LowCoverOnlyBlocksFlatRays()
	{
		var f = new Fixture();
		f.SetOccluder(5, 5, 1.5f);
		var geo = f.Geo;
		AssertThat(CoverQuery.Evaluate(geo, West(0f, 1f, 1f)).Class).IsEqual(CoverClass.Full);
		// Shooting from a 6 m vantage down to a 1 m target clears the 1.5 m wall near the attacker.
		AssertThat(CoverQuery.Evaluate(geo, West(0f, 6f, 1f)).Class).IsEqual(CoverClass.None);
	}

	[TestCase]
	public void MissingDataIsNotCoverAndZeroHeightAndUnknownHeightAreDistinct()
	{
		var f = new Fixture();
		// No data at all, and an authored Open cell, contribute no cover.
		AssertThat(CoverQuery.Evaluate(f.Geo, West()).Class).IsEqual(CoverClass.None);
		f.Publisher.StageOcclusion(new CellCoord(5, 5), OcclusionState.Open);
		AssertThat(CoverQuery.Evaluate(f.Geo, West()).Class).IsEqual(CoverClass.None);
		// Zero-height occluder: real, but below the ray at height 1.
		f.SetOccluder(5, 5, 0f);
		var flat = f.Geo;
		AssertThat(flat.GetCell(5, 5).HasTopHeight).IsTrue();
		AssertThat(CoverQuery.Evaluate(flat, West()).Class).IsEqual(CoverClass.None);
		// A navigation-blocked cell is a known occluder of unknown height: it blocks at every height.
		f.ClearOccluder(5, 5);
		f.World.SetBlocked(new CellCoord(5, 5), true);
		var blocked = f.Geo;
		AssertThat(blocked.GetCell(5, 5).Source).IsEqual(OcclusionSource.NavigationBlocked);
		AssertThat(CoverQuery.Evaluate(blocked, West()).Class).IsEqual(CoverClass.Full);
		AssertThat(CoverQuery.Evaluate(blocked, West(0f, 50f, 1f)).Class).IsEqual(CoverClass.Full); // unknown height blocks even a steep ray
	}

	[TestCase]
	public void MovingBlockerIsSeenOnlyAfterCommitAndPinnedSnapshotsStayStable()
	{
		var f = new Fixture();
		var before = f.Geo;
		var beforeResult = CoverQuery.Evaluate(before, West());
		f.SetOccluder(5, 5, 3f);
		AssertThat(CoverQuery.Evaluate(before, West()).Class).IsEqual(CoverClass.None); // still the pinned generation
		var after = f.Geo;
		var afterResult = CoverQuery.Evaluate(after, West());
		AssertThat(afterResult.Revision).IsGreater(beforeResult.Revision);
		AssertThat(afterResult.Class).IsEqual(CoverClass.Full);
		f.SetOccluder(5, 5, 3f); // an unchanged edit publishes nothing, so the revision stays
		AssertThat(CoverQuery.Evaluate(f.Geo, West()).Revision).IsEqual(afterResult.Revision);
		f.ClearOccluder(5, 5);
		AssertThat(CoverQuery.Evaluate(f.Geo, West()).Class).IsEqual(CoverClass.None);
	}

	[TestCase]
	public void InvalidAndOutOfBoundsAreStructuredStatuses()
	{
		var geo = new Fixture().Geo;
		var nan = new CoverRequest(new Vec2(float.NaN, 1f), 0f, new Vec2(3f, 3f), 0f, 0f);
		AssertThat(CoverQuery.Evaluate(geo, nan).Status).IsEqual(EnvironmentQueryStatus.InvalidInput);
		var neg = new CoverRequest(new Vec2(1f, 1f), 0f, new Vec2(3f, 3f), 0f, -1f);
		AssertThat(CoverQuery.Evaluate(geo, neg).Status).IsEqual(EnvironmentQueryStatus.InvalidInput);
		var oob = new CoverRequest(new Vec2(-0.5f, 1f), 0f, new Vec2(3f, 3f), 0f, 0f);
		AssertThat(CoverQuery.Evaluate(geo, oob).Status).IsEqual(EnvironmentQueryStatus.OutOfBounds);
		AssertThat(CoverQuery.GetTerrainFacts(geo, new Vec2(20f, 0f)).Status).IsEqual(EnvironmentQueryStatus.OutOfBounds);
	}

	[TestCase]
	public void BatchPreservesOrderAndIsDeterministic()
	{
		var f = new Fixture();
		f.SetOccluder(5, 5, 3f);
		var geo = f.Geo;
		var reqs = new[] { West(), East(), West(1.2f) };
		var a = new CoverResult[3];
		var b = new CoverResult[3];
		CoverQuery.EvaluateBatch(geo, reqs, a);
		CoverQuery.EvaluateBatch(geo, reqs, b);
		for (var i = 0; i < 3; i++) AssertThat(a[i]).IsEqual(b[i]);
		AssertThat(a[0].Class).IsEqual(CoverQuery.Evaluate(geo, reqs[0]).Class);
	}

	[TestCase]
	public void ThreeDHeightsGiveTheSameResultAsTheFlat2DFixtureShiftedUp()
	{
		// 2D: heights 0, wall top 1. 3D: the same wall on ground at y=10, heights 10 (XZ is the ground vector).
		var flat = new Fixture();
		flat.SetOccluder(5, 5, 1f);
		var raised = new Fixture();
		raised.SetOccluder(5, 5, 11f);
		var a = CoverQuery.Evaluate(flat.Geo, West(0.4f, 0f, 0f));
		var b = CoverQuery.Evaluate(raised.Geo, West(0.4f, 10f, 10f));
		AssertThat(b.Class).IsEqual(a.Class);
		AssertThat(b.Exposure).IsEqual(a.Exposure);
	}

	[TestCase]
	public void TerrainFactsAreGenericAndIndependentOfNavigationCost()
	{
		const ushort marsh = 7;
		var f = new Fixture();
		f.World.SetElevation(new CellCoord(4, 4), 2f);
		f.World.SetElevation(new CellCoord(5, 4), 2f);
		f.World.SetCost(new CellCoord(4, 4), 400);
		f.SetTag(4, 4, marsh);
		var geo = f.Geo;
		var tagged = CoverQuery.GetTerrainFacts(geo, new Vec2(4.5f, 4.5f));
		AssertThat(tagged.Tag).IsEqual(marsh);
		AssertThat(tagged.Elevation).IsEqual(2f);
		AssertThat(tagged.SlopeDegrees).IsGreater(0f);
		// Cost alone never produces a tag.
		f.World.SetCost(new CellCoord(10, 10), 400);
		var untagged = CoverQuery.GetTerrainFacts(f.Geo, new Vec2(10.5f, 10.5f));
		AssertThat(untagged.Tag).IsEqual((ushort)0);
		AssertThat(untagged.SlopeDegrees).IsEqual(0f);
	}

	private sealed class CautiousGame : ICombatFactsPolicy<float>
	{
		public float Evaluate(in CoverResult cover, in TerrainFacts attacker, in TerrainFacts target) =>
			cover.Class switch { CoverClass.None => 1f, CoverClass.Light => 0.75f, CoverClass.Heavy => 0.5f, _ => 0.1f };
	}

	private sealed class HighGroundGame : ICombatFactsPolicy<string>
	{
		public const ushort Forest = 3;
		public string Evaluate(in CoverResult cover, in TerrainFacts attacker, in TerrainFacts target) =>
			attacker.Elevation > target.Elevation ? "high-ground" : (target.Tag == Forest ? "concealed" : "plain");
	}

	[TestCase]
	public void GamePoliciesMapTheSameFactsToTheirOwnModifiers()
	{
		var f = new Fixture();
		f.SetOccluder(5, 5, 3f);
		f.World.SetElevation(new CellCoord(2, 5), 3f);
		f.SetTag(8, 5, HighGroundGame.Forest);
		var geo = f.Geo;
		var cover = CoverQuery.Evaluate(geo, West());
		var a = CoverQuery.GetTerrainFacts(geo, new Vec2(2.5f, 5.5f));
		var t = CoverQuery.GetTerrainFacts(geo, new Vec2(8.5f, 5.5f));
		AssertThat(new CautiousGame().Evaluate(cover, a, t)).IsEqual(0.1f);
		AssertThat(new HighGroundGame().Evaluate(cover, a, t)).IsEqual("high-ground");
		// Same geometry, flat ground: the game's other branch sees the forest tag.
		var flat = CoverQuery.GetTerrainFacts(geo, new Vec2(3.5f, 9.5f));
		AssertThat(new HighGroundGame().Evaluate(cover, flat, t)).IsEqual("concealed");
	}
}
