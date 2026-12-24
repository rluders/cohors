namespace Cohors.Tests;

using System;
using GdUnit4;
using Cohors.Movement;
using static GdUnit4.Assertions;

/// <summary>M3-01: the pure steering stages, the stage order, integration, and the path cursor.</summary>
[TestSuite]
public class SteeringStagesTest
{
	private const float Tolerance = 1e-5f;

	private static void AssertVec(Vec2 actual, float x, float y)
	{
		AssertThat(Math.Abs(actual.X - x) <= Tolerance).OverrideFailureMessage($"x: expected {x}, got {actual}").IsTrue();
		AssertThat(Math.Abs(actual.Y - y) <= Tolerance).OverrideFailureMessage($"y: expected {y}, got {actual}").IsTrue();
	}

	private static void AssertFinite(Vec2 v) =>
		AssertThat(float.IsFinite(v.X) && float.IsFinite(v.Y)).OverrideFailureMessage($"not finite: {v}").IsTrue();

	// --- Vec2 safety ---

	[TestCase]
	public void NormalizingZeroOrTinyVectorsGivesZero()
	{
		AssertThat(Vec2.Zero.Normalized() == Vec2.Zero).IsTrue();
		AssertThat(new Vec2(1e-8f, -1e-8f).Normalized() == Vec2.Zero).IsTrue();
		var unit = new Vec2(3f, 4f).Normalized();
		AssertVec(unit, 0.6f, 0.8f);
		AssertThat(Vec2.Zero.LimitLength(5f) == Vec2.Zero).IsTrue();
		AssertThat(new Vec2(3f, 4f).LimitLength(0f) == Vec2.Zero).IsTrue();
		AssertVec(new Vec2(30f, 40f).LimitLength(5f), 3f, 4f);
	}

	// --- Seek ---

	[TestCase]
	public void SeekPointsAtTheTargetAtMaxSpeed()
	{
		var v = SteeringStages.Seek(new Vec2(1f, 1f), new Vec2(4f, 5f), 10f);
		AssertVec(v, 6f, 8f);
		// Close targets still get full speed: seek does not slow down.
		var near = SteeringStages.Seek(Vec2.Zero, new Vec2(0f, 0.01f), 10f);
		AssertVec(near, 0f, 10f);
	}

	[TestCase]
	public void SeekOnTheTargetIsZeroNotNaN()
	{
		var v = SteeringStages.Seek(new Vec2(2f, 2f), new Vec2(2f, 2f), 10f);
		AssertThat(v == Vec2.Zero).IsTrue();
	}

	// --- Arrive ---

	[TestCase]
	public void ArriveIsFullSpeedOutsideTheArrivalRadius()
	{
		var v = SteeringStages.Arrive(Vec2.Zero, new Vec2(10f, 0f), 4f, 2f, 0.1f);
		AssertVec(v, 4f, 0f);
	}

	[TestCase]
	public void ArriveSlowsLinearlyInsideTheArrivalRadius()
	{
		var half = SteeringStages.Arrive(Vec2.Zero, new Vec2(0f, 1f), 4f, 2f, 0.1f);
		AssertVec(half, 0f, 2f);
		var quarter = SteeringStages.Arrive(Vec2.Zero, new Vec2(0f, 0.5f), 4f, 2f, 0.1f);
		AssertVec(quarter, 0f, 1f);
		AssertThat(quarter.Length < half.Length).IsTrue();
	}

	[TestCase]
	public void ArriveStopsWithinTheTolerance()
	{
		AssertThat(SteeringStages.Arrive(Vec2.Zero, new Vec2(0.05f, 0f), 4f, 2f, 0.1f) == Vec2.Zero).IsTrue();
		AssertThat(SteeringStages.Arrive(new Vec2(3f, 3f), new Vec2(3f, 3f), 4f, 2f, 0f) == Vec2.Zero).IsTrue();
		AssertThat(SteeringStages.HasArrived(Vec2.Zero, new Vec2(0.05f, 0f), 0.1f)).IsTrue();
		AssertThat(SteeringStages.HasArrived(Vec2.Zero, new Vec2(0.5f, 0f), 0.1f)).IsFalse();
	}

	[TestCase]
	public void ArriveWithoutASlowingRadiusDoesNotDivideByZero()
	{
		var v = SteeringStages.Arrive(Vec2.Zero, new Vec2(0.5f, 0f), 4f, 0f, 0f);
		AssertVec(v, 4f, 0f);
	}

	// --- Separation ---

	[TestCase]
	public void SeparationPushesAwayFromNeighborsSymmetrically()
	{
		var a = new Vec2(0f, 0f);
		var b = new Vec2(1f, 0f);
		var onA = SteeringStages.Separation(a, 0, new[] { new SteeringNeighbor(b, 1) }, 2f, 4f);
		var onB = SteeringStages.Separation(b, 1, new[] { new SteeringNeighbor(a, 0) }, 2f, 4f);
		AssertVec(onA, -2f, 0f); // (1 - 1/2) * 4 away from b
		AssertVec(onA + onB, 0f, 0f);
	}

	[TestCase]
	public void SeparationIgnoresNeighborsOutsideTheRadius()
	{
		var v = SteeringStages.Separation(Vec2.Zero, 0, new[] { new SteeringNeighbor(new Vec2(3f, 0f), 1) }, 2f, 4f);
		AssertThat(v == Vec2.Zero).IsTrue();
		AssertThat(SteeringStages.Separation(Vec2.Zero, 0, ReadOnlySpan<SteeringNeighbor>.Empty, 2f, 4f) == Vec2.Zero).IsTrue();
		AssertThat(SteeringStages.Separation(Vec2.Zero, 0, new[] { new SteeringNeighbor(new Vec2(1f, 0f), 1) }, 0f, 4f) == Vec2.Zero).IsTrue();
	}

	[TestCase]
	public void SeparationOfCoincidentAgentsIsDefinedAndSymmetric()
	{
		var p = new Vec2(5f, 5f);
		var low = SteeringStages.Separation(p, 3, new[] { new SteeringNeighbor(p, 7) }, 2f, 4f);
		var high = SteeringStages.Separation(p, 7, new[] { new SteeringNeighbor(p, 3) }, 2f, 4f);
		AssertFinite(low);
		AssertVec(low, -4f, 0f);
		AssertVec(high, 4f, 0f);
		// The agent itself in its neighbour list is ignored.
		AssertThat(SteeringStages.Separation(p, 3, new[] { new SteeringNeighbor(p, 3) }, 2f, 4f) == Vec2.Zero).IsTrue();
	}

	[TestCase]
	public void SeparationFromBalancedNeighborsCancels()
	{
		var neighbors = new[]
		{
			new SteeringNeighbor(new Vec2(1f, 0f), 1),
			new SteeringNeighbor(new Vec2(-1f, 0f), 2),
		};
		AssertVec(SteeringStages.Separation(Vec2.Zero, 0, neighbors, 2f, 4f), 0f, 0f);
	}

	// --- Avoidance ---

	private static readonly SteeringObstacle[] AheadOnLine = { new(new Vec2(3f, 0f), 1f) };

	[TestCase]
	public void AvoidanceSideStepsAnObstacleDeadAheadCounterClockwise()
	{
		// Heading +x, obstacle centred on the line: side-step toward (-h.y, h.x) = +y.
		var v = SteeringStages.Avoidance(Vec2.Zero, new Vec2(1f, 0f), AheadOnLine, 0.5f, 4f, 10f);
		// reach = 4 + 1.5 = 5.5; urgency = 1 - 3 / 5.5.
		AssertVec(v, 0f, 10f * (1f - 3f / 5.5f));
	}

	[TestCase]
	public void AvoidanceSideStepsAwayFromTheObstacleSide()
	{
		var left = new[] { new SteeringObstacle(new Vec2(3f, 0.5f), 1f) };
		var right = new[] { new SteeringObstacle(new Vec2(3f, -0.5f), 1f) };
		var fromLeft = SteeringStages.Avoidance(Vec2.Zero, new Vec2(1f, 0f), left, 0.5f, 4f, 10f);
		var fromRight = SteeringStages.Avoidance(Vec2.Zero, new Vec2(1f, 0f), right, 0.5f, 4f, 10f);
		AssertThat(fromLeft.Y < 0f).IsTrue();
		AssertThat(fromRight.Y > 0f).IsTrue();
		AssertVec(fromLeft + fromRight, 0f, 0f);
		AssertVec(new Vec2(fromLeft.X, 0f), 0f, 0f);
	}

	[TestCase]
	public void AvoidanceIgnoresObstaclesBehindBesideOrBeyond()
	{
		var heading = new Vec2(1f, 0f);
		var behind = new[] { new SteeringObstacle(new Vec2(-3f, 0f), 1f) };
		var beside = new[] { new SteeringObstacle(new Vec2(3f, 2f), 1f) };
		var beyond = new[] { new SteeringObstacle(new Vec2(10f, 0f), 1f) };
		AssertThat(SteeringStages.Avoidance(Vec2.Zero, heading, behind, 0.5f, 4f, 10f) == Vec2.Zero).IsTrue();
		AssertThat(SteeringStages.Avoidance(Vec2.Zero, heading, beside, 0.5f, 4f, 10f) == Vec2.Zero).IsTrue();
		AssertThat(SteeringStages.Avoidance(Vec2.Zero, heading, beyond, 0.5f, 4f, 10f) == Vec2.Zero).IsTrue();
	}

	[TestCase]
	public void AvoidanceWithoutAHeadingIsZero()
	{
		AssertThat(SteeringStages.Avoidance(Vec2.Zero, Vec2.Zero, AheadOnLine, 0.5f, 4f, 10f) == Vec2.Zero).IsTrue();
	}

	[TestCase]
	public void AvoidancePicksTheNearestBlockingObstacle()
	{
		var obstacles = new[]
		{
			new SteeringObstacle(new Vec2(4f, -0.5f), 1f), // farther, would push +y
			new SteeringObstacle(new Vec2(2f, 0.5f), 1f),  // nearer, pushes -y
		};
		var v = SteeringStages.Avoidance(Vec2.Zero, new Vec2(1f, 0f), obstacles, 0.5f, 4f, 10f);
		AssertThat(v.Y < 0f).IsTrue();
	}

	[TestCase]
	public void AvoidancePushesOutOfAnOverlappedObstacleBehindTheAgent()
	{
		// Centre behind the agent (ahead < 0) but within the combined radius 1.5: push out along position - centre.
		var behind = new[] { new SteeringObstacle(new Vec2(-1f, 0f), 1f) };
		var v = SteeringStages.Avoidance(Vec2.Zero, new Vec2(1f, 0f), behind, 0.5f, 4f, 10f);
		AssertVec(v, 10f, 0f);
		// Without a heading the push-out still applies.
		var still = SteeringStages.Avoidance(new Vec2(0f, 0.5f), Vec2.Zero, new[] { new SteeringObstacle(Vec2.Zero, 1f) }, 0.5f, 4f, 10f);
		AssertVec(still, 0f, 10f);
	}

	[TestCase]
	public void AvoidancePushOutPicksTheDeepestOverlapAndHandlesACoincidentCentre()
	{
		var obstacles = new[]
		{
			new SteeringObstacle(new Vec2(1.2f, 0f), 1f), // depth 0.3, would push -x
			new SteeringObstacle(new Vec2(0f, 0.5f), 1f), // depth 1.0, pushes -y
		};
		AssertVec(SteeringStages.Avoidance(Vec2.Zero, new Vec2(1f, 0f), obstacles, 0.5f, 4f, 10f), 0f, -10f);
		var onCentre = new[] { new SteeringObstacle(Vec2.Zero, 1f) };
		var withHeading = SteeringStages.Avoidance(Vec2.Zero, new Vec2(1f, 0f), onCentre, 0.5f, 4f, 10f);
		AssertFinite(withHeading);
		AssertVec(withHeading, 0f, 10f);
		AssertVec(SteeringStages.Avoidance(Vec2.Zero, Vec2.Zero, onCentre, 0.5f, 4f, 10f), 10f, 0f);
	}

	[TestCase]
	public void PipelinePushesAnArrivedAgentOutOfAnObstacle()
	{
		var obstacles = new[] { new SteeringObstacle(new Vec2(-1f, 0f), 1f) };
		var desired = SteeringPipeline.DesiredVelocity(Vec2.Zero, Vec2.Zero, 0, Vec2.Zero, TargetMode.Arrive,
			ReadOnlySpan<SteeringNeighbor>.Empty, obstacles, Config);
		AssertThat(desired.X > 0f).IsTrue();
	}

	// --- Pipeline order and determinism ---

	private static readonly SteeringConfig Config = SteeringConfig.Default with { MaxSpeed = 4f };

	[TestCase]
	public void PipelineSumsTheStagesInOrderAndCapsAtMaxSpeed()
	{
		var neighbors = new[] { new SteeringNeighbor(new Vec2(0f, -1f), 1) };
		var desired = SteeringPipeline.DesiredVelocity(Vec2.Zero, Vec2.Zero, 0, new Vec2(10f, 0f), TargetMode.Seek,
			neighbors, ReadOnlySpan<SteeringObstacle>.Empty, Config);
		var seek = SteeringStages.Seek(Vec2.Zero, new Vec2(10f, 0f), 4f);
		var separation = SteeringStages.Separation(Vec2.Zero, 0, neighbors, Config.SeparationRadius, 4f);
		var expected = (seek + separation * Config.SeparationWeight).LimitLength(4f);
		AssertVec(desired, expected.X, expected.Y);
		AssertThat(desired.Length <= 4f + Tolerance).IsTrue();
	}

	[TestCase]
	public void PipelineAvoidsAlongTheTargetDirection()
	{
		var obstacles = new[] { new SteeringObstacle(new Vec2(3f, 0f), 1f) };
		var desired = SteeringPipeline.DesiredVelocity(Vec2.Zero, Vec2.Zero, 0, new Vec2(10f, 0f), TargetMode.Seek,
			ReadOnlySpan<SteeringNeighbor>.Empty, obstacles, Config);
		AssertThat(desired.Y > 0f).IsTrue();
		AssertThat(desired.X > 0f).IsTrue();
		// Without a target the current velocity is the heading.
		var drifting = SteeringPipeline.DesiredVelocity(Vec2.Zero, new Vec2(1f, 0f), 0, Vec2.Zero, TargetMode.None,
			ReadOnlySpan<SteeringNeighbor>.Empty, obstacles, Config);
		AssertThat(drifting.Y > 0f).IsTrue();
	}

	[TestCase]
	public void PipelineWithoutTargetNeighborsOrObstaclesIsZero()
	{
		var desired = SteeringPipeline.DesiredVelocity(new Vec2(1f, 2f), Vec2.Zero, 0, new Vec2(9f, 9f), TargetMode.None,
			ReadOnlySpan<SteeringNeighbor>.Empty, ReadOnlySpan<SteeringObstacle>.Empty, Config);
		AssertThat(desired == Vec2.Zero).IsTrue();
	}

	[TestCase]
	public void PipelineIsDeterministicForTheSameInput()
	{
		var neighbors = new[]
		{
			new SteeringNeighbor(new Vec2(0.3f, 0.2f), 4),
			new SteeringNeighbor(new Vec2(-0.7f, 0.1f), 2),
			new SteeringNeighbor(new Vec2(0f, 0f), 9),
		};
		var obstacles = new[] { new SteeringObstacle(new Vec2(2f, 0.2f), 0.6f), new SteeringObstacle(new Vec2(2f, -0.2f), 0.6f) };
		var first = SteeringPipeline.DesiredVelocity(Vec2.Zero, new Vec2(1f, 0f), 1, new Vec2(5f, 0.5f), TargetMode.Arrive, neighbors, obstacles, Config);
		for (var run = 0; run < 10; run++)
		{
			var again = SteeringPipeline.DesiredVelocity(Vec2.Zero, new Vec2(1f, 0f), 1, new Vec2(5f, 0.5f), TargetMode.Arrive, neighbors, obstacles, Config);
			AssertThat(again == first).IsTrue();
		}
		AssertFinite(first);
	}

	[TestCase]
	public void PipelineFollowsAFixedPathToAStop()
	{
		var path = new[] { new Vec2(0f, 0f), new Vec2(4f, 0f), new Vec2(4f, 4f) };
		var position = new Vec2(0f, 0f);
		var velocity = Vec2.Zero;
		var facing = new Vec2(1f, 0f);
		var cursor = 0;
		var config = Config with { SeparationWeight = 0f, AvoidanceWeight = 0f };
		for (var tick = 0; tick < 600; tick++)
		{
			cursor = PathCursor.Advance(path, cursor, position, config.WaypointTolerance);
			var desired = SteeringPipeline.DesiredVelocity(position, velocity, 0, path[cursor], PathCursor.ModeAt(path.Length, cursor),
				ReadOnlySpan<SteeringNeighbor>.Empty, ReadOnlySpan<SteeringObstacle>.Empty, config);
			var step = MovementIntegrator.Step(position, velocity, facing, desired, config, 1f / 60f);
			(position, velocity, facing) = (step.Position, step.Velocity, step.Facing);
		}
		AssertThat(cursor).IsEqual(2);
		AssertThat((position - path[2]).Length <= 0.2f).OverrideFailureMessage($"stopped at {position}").IsTrue();
		AssertThat(velocity.Length <= 0.05f).OverrideFailureMessage($"still moving at {velocity}").IsTrue();
	}

	// --- Integration ---

	[TestCase]
	public void IntegrationLimitsAccelerationAndSpeed()
	{
		var config = SteeringConfig.Default with { MaxSpeed = 5f, MaxAcceleration = 10f };
		var step = MovementIntegrator.Step(Vec2.Zero, Vec2.Zero, new Vec2(0f, 1f), new Vec2(100f, 0f), config, 0.1f);
		AssertVec(step.Velocity, 1f, 0f); // 10 * 0.1
		AssertVec(step.Position, 0.1f, 0f);
		AssertVec(step.Facing, 1f, 0f);
		var fast = MovementIntegrator.Step(Vec2.Zero, new Vec2(5f, 0f), new Vec2(1f, 0f), new Vec2(100f, 0f), config, 0.1f);
		AssertThat(fast.Velocity.Length <= 5f + Tolerance).IsTrue();
	}

	[TestCase]
	public void IntegrationKeepsTheFacingWhenStoppedAndIgnoresNonPositiveDelta()
	{
		var facing = new Vec2(0f, -1f);
		var stopped = MovementIntegrator.Step(new Vec2(1f, 1f), Vec2.Zero, facing, Vec2.Zero, SteeringConfig.Default, 0.1f);
		AssertThat(stopped.Facing == facing).IsTrue();
		AssertThat(stopped.Position == new Vec2(1f, 1f)).IsTrue();
		var frozen = MovementIntegrator.Step(new Vec2(1f, 1f), new Vec2(2f, 0f), facing, new Vec2(5f, 0f), SteeringConfig.Default, 0f);
		AssertThat(frozen.Velocity == new Vec2(2f, 0f)).IsTrue();
		AssertThat(frozen.Position == new Vec2(1f, 1f)).IsTrue();
	}

	// --- Path cursor and configuration ---

	[TestCase]
	public void PathCursorAdvancesPastReachedWaypointsButNotPastTheEnd()
	{
		var path = new[] { new Vec2(0f, 0f), new Vec2(1f, 0f), new Vec2(2f, 0f) };
		AssertThat(PathCursor.Advance(path, 0, new Vec2(0.1f, 0f), 0.5f)).IsEqual(1);
		// Points are passed in order: reaching point 1 does not skip an unreached point 0.
		AssertThat(PathCursor.Advance(path, 0, new Vec2(1f, 0f), 0.5f)).IsEqual(0);
		AssertThat(PathCursor.Advance(path, 1, new Vec2(1f, 0f), 0.5f)).IsEqual(2);
		var dense = new[] { new Vec2(0f, 0f), new Vec2(0.3f, 0f), new Vec2(2f, 0f) };
		AssertThat(PathCursor.Advance(dense, 0, new Vec2(0.1f, 0f), 0.5f)).IsEqual(2);
		AssertThat(PathCursor.Advance(path, 2, new Vec2(2f, 0f), 0.5f)).IsEqual(2);
		AssertThat(PathCursor.Advance(path, 9, Vec2.Zero, 0.5f)).IsEqual(2);
		AssertThat(PathCursor.Advance(ReadOnlySpan<Vec2>.Empty, 0, Vec2.Zero, 0.5f)).IsEqual(-1);
		AssertThat(PathCursor.ModeAt(3, 1)).IsEqual(TargetMode.Seek);
		AssertThat(PathCursor.ModeAt(3, 2)).IsEqual(TargetMode.Arrive);
		AssertThat(PathCursor.ModeAt(0, -1)).IsEqual(TargetMode.None);
	}

	[TestCase]
	public void ConfigValidationReportsImpossibleValues()
	{
		AssertThat(SteeringConfig.Default.Validate().Count).IsEqual(0);
		var bad = SteeringConfig.Default with { MaxSpeed = 0f, ArrivalRadius = 0.05f, SeparationWeight = -1f, MaxAcceleration = float.NaN };
		AssertThat(bad.Validate().Count).IsEqual(4);
		// Non-finite values are reported once each, so INF cannot reach the stages and produce NaN.
		var infinite = SteeringConfig.Default with { MaxSpeed = float.PositiveInfinity, AvoidanceWeight = float.NegativeInfinity, ArrivalTolerance = float.NaN };
		AssertThat(infinite.Validate().Count).IsEqual(3);
	}
}
