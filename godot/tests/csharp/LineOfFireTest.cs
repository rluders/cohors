namespace RTSFramework.Tests;

using System.Collections.Generic;
using GdUnit4;
using RTSFramework.Combat;
using RTSFramework.Core;
using RTSFramework.Environment;
using RTSFramework.Movement;
using RTSFramework.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>M8-08: authoritative direct-fire queries over the shared environment geometry snapshot, and their AttackSystem integration.</summary>
[TestSuite]
[RequireGodotRuntime]
public class LineOfFireTest
{
	private static readonly EntityId Shooter = new(1, 1);
	private static readonly EntityId Victim = new(2, 1);

	/// <summary>Test wrapper over the shared publisher (M8-10): the only geometry source the query reads.</summary>
	private sealed class Geo
	{
		private readonly EnvironmentGeometryPublisher _publisher;

		public Geo(int w = 10, int h = 10, float cell = 1f, float ox = 0f, float oy = 0f) =>
			_publisher = new EnvironmentGeometryPublisher(new NavigationWorld(w, h, cell, 8, ox, oy));

		public EnvironmentGeometrySnapshot Current => _publisher.Current;
		public void SetOccluder(int x, int y, float top) => _publisher.StageOcclusion(new CellCoord(x, y), OcclusionState.Occluder, top);
		public void SetOccluderUnknownHeight(int x, int y) => _publisher.StageOcclusion(new CellCoord(x, y), OcclusionState.Occluder);
		public void ClearOccluder(int x, int y) => _publisher.StageOcclusion(new CellCoord(x, y), OcclusionState.Open);
		public EnvironmentGeometrySnapshot Commit() => _publisher.Commit();
	}

	// 10x10 grid of 1-unit cells at the origin.
	private static Geo Grid() => new();

	private static LineOfFireQuery Shot(float x0, float y0, float x1, float y1, float h = 1f) =>
		LineOfFireQuery.From2D(new Vec2(x0, y0), new Vec2(x1, y1), h, Shooter, Victim);

	[TestCase]
	public void ClearShotIsClearAndWallBlocksWithBlockerIdentity()
	{
		var b = Grid();
		AssertThat(LineOfFire.Query(b.Commit(), Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
		b.SetOccluder(5, 5, 2f);
		var r = LineOfFire.Query(b.Commit(), Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default);
		AssertThat(r.Outcome).IsEqual(LineOfFireOutcome.Blocked);
		AssertThat(r.BlockedCellX).IsEqual(5);
		AssertThat(r.BlockedCellY).IsEqual(5);
	}

	[TestCase]
	public void NavigationBlockedCellHasUnknownHeightAndReportsUnsupportedGeometry()
	{
		var world = new NavigationWorld(10, 10, 1f, 8);
		world.SetBlocked(new CellCoord(5, 5), true);
		var snapshot = new EnvironmentGeometryPublisher(world).Current;
		AssertThat(LineOfFire.Query(snapshot, Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.UnsupportedGeometry);
	}

	[TestCase]
	public void UnknownAndOpenCellsNeverObstruct()
	{
		var b = Grid();
		b.ClearOccluder(5, 5);
		AssertThat(LineOfFire.Query(b.Commit(), Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
		AssertThat(LineOfFire.Query(Grid().Current, Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
	}

	[TestCase]
	public void HeightDecidesAndGrazingTheTopIsClear()
	{
		var b = Grid();
		b.SetOccluder(5, 5, 2f);
		var s = b.Commit();
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 5.5f, 9.5f, 5.5f, 2.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 5.5f, 9.5f, 5.5f, 2f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 5.5f, 9.5f, 5.5f, 1.99f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Blocked);
		// Descending 3D shot: high start clears the wall only where the line is above its top.
		var down = new LineOfFireQuery(new Vec2(0.5f, 5.5f), 6f, new Vec2(9.5f, 5.5f), 0f);
		AssertThat(LineOfFire.Query(s, down, LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
		var steep = new LineOfFireQuery(new Vec2(0.5f, 5.5f), 3f, new Vec2(9.5f, 5.5f), 0f);
		AssertThat(LineOfFire.Query(s, steep, LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Blocked);
	}

	[TestCase]
	public void EndpointCellsAreIgnoredByDefaultButNotWhenDisabled()
	{
		var b = Grid();
		b.SetOccluder(9, 5, 5f); // the target's own cell
		var s = b.Commit();
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 5.5f, 9.5f, 5.5f), new LineOfFirePolicy(false)).Outcome).IsEqual(LineOfFireOutcome.Blocked);
		// Same cell for source and target.
		AssertThat(LineOfFire.Query(s, Shot(9.2f, 5.2f, 9.8f, 5.8f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
	}

	[TestCase]
	public void DiagonalCornerPassTestsBothSideCells()
	{
		var b = Grid();
		b.SetOccluder(3, 2, 2f); // beside the exact corner (3,3) of a 45-degree shot
		var s = b.Commit();
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 0.5f, 8.5f, 8.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Blocked);
		b.ClearOccluder(3, 2);
		b.SetOccluder(2, 3, 2f);
		AssertThat(LineOfFire.Query(b.Commit(), Shot(0.5f, 0.5f, 8.5f, 8.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Blocked);
	}

	[TestCase]
	public void ReversedSegmentGivesTheSameBlockedAnswer()
	{
		var b = Grid();
		b.SetOccluder(4, 7, 2f);
		var s = b.Commit();
		var fwd = LineOfFire.Query(s, Shot(0.5f, 9.5f, 8.5f, 5.5f), LineOfFirePolicy.Default);
		var back = LineOfFire.Query(s, Shot(8.5f, 5.5f, 0.5f, 9.5f), LineOfFirePolicy.Default);
		AssertThat(fwd.Outcome).IsEqual(back.Outcome);
	}

	[TestCase]
	public void InvalidOutOfBoundsAndUnknownHeightAreDistinctOutcomes()
	{
		var b = Grid();
		b.SetOccluderUnknownHeight(5, 5);
		var s = b.Commit();
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 5.5f, float.NaN, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.InvalidInput);
		AssertThat(LineOfFire.Query(s, Shot(-0.1f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.OutOfBounds);
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 5.5f, 10f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.OutOfBounds);
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.UnsupportedGeometry);
	}

	[TestCase]
	public void OriginAndCellSizeMapWorldCoordinates()
	{
		var b = new Geo(4, 4, 5f, -10f, -10f); // cell (2,2) spans world [0,5)
		b.SetOccluder(2, 2, 3f);
		var s = b.Commit();
		var through = LineOfFireQuery.From2D(new Vec2(-9f, 2f), new Vec2(9f, 2f), 1f);
		AssertThat(LineOfFire.Query(s, through, LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Blocked);
		var above = LineOfFireQuery.From2D(new Vec2(-9f, 7f), new Vec2(9f, 7f), 1f);
		AssertThat(LineOfFire.Query(s, above, LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
	}

	[TestCase]
	public void TwoDAndThreeDMappingsGiveTheSameAnswer()
	{
		// 3D uses (x, z) on the ground plane and y as height; the same logical geometry as 2D (x, y) at plane height.
		var b = Grid();
		b.SetOccluder(5, 5, 2f);
		var s = b.Commit();
		var two = LineOfFireQuery.From2D(new Vec2(0.5f, 5.5f), new Vec2(9.5f, 5.5f), 1f);
		var three = new LineOfFireQuery(new Vec2(0.5f, 5.5f), 1f, new Vec2(9.5f, 5.5f), 1f);
		AssertThat(LineOfFire.Query(s, two, LineOfFirePolicy.Default)).IsEqual(LineOfFire.Query(s, three, LineOfFirePolicy.Default));
	}

	[TestCase]
	public void EditsBecomeVisibleOnlyAtCommitAndNoOpCommitKeepsGeneration()
	{
		var b = Grid();
		var before = b.Commit();
		b.SetOccluder(5, 5, 2f);
		AssertThat(b.Current).IsSame(before); // staged, not published
		AssertThat(LineOfFire.Query(before, Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
		var after = b.Commit();
		AssertThat(after.Generation).IsNotEqual(before.Generation);
		AssertThat(LineOfFire.Query(after, Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Generation).IsEqual(after.Generation);
		// The old snapshot is immutable: a reader holding it still sees the old world.
		AssertThat(LineOfFire.Query(before, Shot(0.5f, 5.5f, 9.5f, 5.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
		AssertThat(b.Commit()).IsSame(after); // nothing staged
		b.ClearOccluder(5, 5);
		AssertThat(b.Commit().Generation).IsNotEqual(after.Generation);
	}

	[TestCase]
	public void ParameterlessPolicyIsTheDocumentedDefault()
	{
		AssertThat(new LineOfFirePolicy().IgnoreEndpointCells).IsTrue();
		var b = Grid();
		b.SetOccluder(9, 5, 5f);
		AssertThat(LineOfFire.Query(b.Commit(), Shot(0.5f, 5.5f, 9.5f, 5.5f), new LineOfFirePolicy()).Outcome).IsEqual(LineOfFireOutcome.Clear);
	}

	[TestCase]
	public void ExactCornerOnShallowSlopeIsDetectedInBothDirections()
	{
		// (0.5,0.5)->(1.5,7.5) crosses the corner (1,4) exactly; accumulated rounding must not hide the (1,3) blocker.
		var b = Grid();
		b.SetOccluder(1, 3, 2f);
		var s = b.Commit();
		AssertThat(LineOfFire.Query(s, Shot(0.5f, 0.5f, 1.5f, 7.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Blocked);
		AssertThat(LineOfFire.Query(s, Shot(1.5f, 7.5f, 0.5f, 0.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Blocked);
	}

	[TestCase]
	public void NearCornerPassIsNotTreatedAsACorner()
	{
		// (1e-9,0.5)->(2,1.5) enters (1,0) before (1,1) and never touches (0,1): a blocker there must not stop it.
		var b = Grid();
		b.SetOccluder(0, 1, 2f);
		var s = b.Commit();
		AssertThat(LineOfFire.Query(s, Shot(1e-9f, 0.5f, 2f, 1.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
		// Crossing times differ by only ~2.5e-14 here; still not a corner pass.
		AssertThat(LineOfFire.Query(s, Shot(1e-13f, 0.5f, 2f, 1.5f), LineOfFirePolicy.Default).Outcome).IsEqual(LineOfFireOutcome.Clear);
	}

	[TestCase]
	public void ExactDiagonalBatchAllocatesNothing()
	{
		// A 45-degree shot between cell centres ties at every step: the corner path must not allocate.
		var b = Grid();
		b.SetOccluder(3, 2, 2f);
		var s = b.Commit();
		var queries = new LineOfFireQuery[64];
		for (int i = 0; i < queries.Length; i++)
		{
			queries[i] = Shot(0.5f, 0.5f, 8.5f, 8.5f);
		}
		var results = new LineOfFireResult[queries.Length];
		LineOfFire.QueryBatch(s, queries, results, LineOfFirePolicy.Default); // warm up (JIT)
		long before = System.GC.GetAllocatedBytesForCurrentThread();
		LineOfFire.QueryBatch(s, queries, results, LineOfFirePolicy.Default);
		long allocated = System.GC.GetAllocatedBytesForCurrentThread() - before;
		AssertThat(results[0].Outcome).IsEqual(LineOfFireOutcome.Blocked);
		AssertThat(allocated).IsEqual(0L);
	}

	[TestCase]
	public void BatchPreservesOrderAndIsDeterministic()
	{
		var b = Grid();
		b.SetOccluder(5, 5, 2f);
		var s = b.Commit();
		var queries = new LineOfFireQuery[]
		{
			Shot(0.5f, 5.5f, 9.5f, 5.5f),
			Shot(0.5f, 2.5f, 9.5f, 2.5f),
			Shot(0.5f, 5.5f, float.NaN, 5.5f),
			Shot(9.5f, 5.5f, 0.5f, 5.5f),
		};
		var a = new LineOfFireResult[4];
		var c = new LineOfFireResult[4];
		LineOfFire.QueryBatch(s, queries, a, LineOfFirePolicy.Default);
		LineOfFire.QueryBatch(s, queries, c, LineOfFirePolicy.Default);
		AssertThat(a[0].Outcome).IsEqual(LineOfFireOutcome.Blocked);
		AssertThat(a[1].Outcome).IsEqual(LineOfFireOutcome.Clear);
		AssertThat(a[2].Outcome).IsEqual(LineOfFireOutcome.InvalidInput);
		AssertThat(a[3].Outcome).IsEqual(LineOfFireOutcome.Blocked);
		for (int i = 0; i < 4; i++)
		{
			AssertThat(a[i]).IsEqual(c[i]);
			AssertThat(a[i]).IsEqual(LineOfFire.Query(s, queries[i], LineOfFirePolicy.Default));
		}
	}

	// ---- AttackSystem integration ----

	private sealed class Targets : ITargetSource
	{
		public readonly Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	private static (AttackSystem attacks, DamageSystem damage, AttackModel model, Geo grid) Arrange(bool requires = true, bool visibleToAttackerTeam = true)
	{
		var targets = new Targets();
		// TargetState carries no visibility on purpose: line of fire must not read it. visibleToAttackerTeam documents the scenario.
		targets.States[Victim] = new TargetState(new Vec2(9.5f, 5.5f), 1f, 1, visibleToAttackerTeam);
		var damage = new DamageSystem();
		damage.Register(Victim, 10);
		var attacks = new AttackSystem(damage, targets);
		var grid = Grid();
		attacks.Geometry = grid.Commit();
		return (attacks, damage, new AttackModel(new AttackProfile(20f, 4, 1f, float.PositiveInfinity, requires)), grid);
	}

	private static AttackerState From() => new(new Vec2(0.5f, 5.5f), 1f, 0);

	[TestCase]
	public void VisibleButObstructedTargetCannotBeShotAndCooldownIsNotStarted()
	{
		var (attacks, damage, model, grid) = Arrange();
		grid.SetOccluder(5, 5, 2f);
		attacks.Geometry = grid.Commit();
		var failure = attacks.TryAttack(Shooter, From(), model, AttackTarget.ForEntity(Victim));
		AssertThat(failure).IsEqual(AttackFailure.LineOfFireBlocked);
		AssertThat(attacks.FailedEvents[0].Reason).IsEqual("line_of_fire_blocked");
		AssertThat(attacks.LastLineOfFire!.Value.BlockedCellX).IsEqual(5);
		AssertThat(model.CooldownRemaining).IsEqual(0f);
		damage.TryGetModel(Victim, out var health);
		AssertThat(health.CurrentHealth).IsEqual(10);
		AssertThat(attacks.StartedEvents.Count).IsEqual(0);
	}

	[TestCase]
	public void RemovingTheBlockerPermitsTheShotAtTheNextCommit()
	{
		var (attacks, damage, model, grid) = Arrange();
		grid.SetOccluder(5, 5, 2f);
		attacks.Geometry = grid.Commit();
		AssertThat(attacks.TryAttack(Shooter, From(), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.LineOfFireBlocked);
		grid.ClearOccluder(5, 5); // destroyed this tick, not yet committed
		AssertThat(attacks.TryAttack(Shooter, From(), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.LineOfFireBlocked);
		attacks.Geometry = grid.Commit(); // tick boundary
		AssertThat(attacks.TryAttack(Shooter, From(), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
		damage.TryGetModel(Victim, out var health);
		AssertThat(health.CurrentHealth).IsEqual(6);
		AssertThat(model.CooldownRemaining).IsEqual(1f);
	}

	[TestCase]
	public void LastLineOfFireDoesNotSurviveALaterAttackThatFailsEarlier()
	{
		var (attacks, _, model, grid) = Arrange();
		grid.SetOccluder(5, 5, 2f);
		attacks.Geometry = grid.Commit();
		AssertThat(attacks.TryAttack(Shooter, From(), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.LineOfFireBlocked);
		AssertThat(attacks.LastLineOfFire.HasValue).IsTrue();
		var shortRange = new AttackModel(new AttackProfile(2f, 4, 1f, float.PositiveInfinity, true));
		AssertThat(attacks.TryAttack(Shooter, From(), shortRange, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.OutOfRange);
		AssertThat(attacks.LastLineOfFire.HasValue).IsFalse();
	}

	[TestCase]
	public void WeaponsThatDoNotRequireLineOfFireIgnoreWalls()
	{
		var (attacks, _, model, grid) = Arrange(requires: false);
		grid.SetOccluder(5, 5, 2f);
		attacks.Geometry = grid.Commit();
		AssertThat(attacks.TryAttack(Shooter, From(), model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
	}

	[TestCase]
	public void MissingSnapshotFailsClosedForDirectFire()
	{
		var (attacks, _, model, _) = Arrange();
		attacks.Geometry = null;
		var failure = attacks.TryAttack(Shooter, From(), model, AttackTarget.ForEntity(Victim));
		AssertThat(failure).IsEqual(AttackFailure.LineOfFireUnavailable);
		AssertThat(attacks.FailedEvents[0].Reason).IsEqual("line_of_fire_unavailable");
		AssertThat(attacks.LastLineOfFire.HasValue).IsFalse(); // no query ran: not reported as Clear
		AssertThat(model.CooldownRemaining).IsEqual(0f);
	}

	[TestCase]
	public void OutOfRangeAndCooldownStillReportTheirOwnReason()
	{
		var (attacks, _, _, grid) = Arrange();
		grid.SetOccluder(5, 5, 2f);
		attacks.Geometry = grid.Commit();
		var shortRange = new AttackModel(new AttackProfile(2f, 4, 1f, float.PositiveInfinity, true));
		AssertThat(attacks.TryAttack(Shooter, From(), shortRange, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.OutOfRange);
		var cooling = new AttackModel(new AttackProfile(20f, 4, 1f, float.PositiveInfinity, true));
		cooling.Start();
		AssertThat(attacks.TryAttack(Shooter, From(), cooling, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.OnCooldown);
	}
}
