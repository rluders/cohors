namespace Cohors.Movement;

using System;

/// <summary>
/// The movement contract (C-09, M3-01): a fixed order of steering stages that turns a target, the
/// agent's current state, and neighbour and obstacle data into a desired velocity. Integration is a
/// separate step (<see cref="MovementIntegrator"/>). Everything here is pure.
///
/// Stage order, applied identically for every agent:
/// <list type="number">
/// <item>Target: <see cref="SteeringStages.Seek"/> for <see cref="TargetMode.Seek"/>,
/// <see cref="SteeringStages.Arrive"/> for <see cref="TargetMode.Arrive"/>, nothing for
/// <see cref="TargetMode.None"/>. Weight 1.</item>
/// <item>Separation over the neighbours, in the order given, times <c>SeparationWeight</c>.</item>
/// <item>Avoidance along the target direction (or, without one, the current velocity), times
/// <c>AvoidanceWeight</c>.</item>
/// <item>Sum in that order, then cap the length at <c>MaxSpeed</c>.</item>
/// </list>
/// </summary>
public static class SteeringPipeline
{
	public static Vec2 DesiredVelocity(
		Vec2 position,
		Vec2 velocity,
		long key,
		Vec2 target,
		TargetMode mode,
		ReadOnlySpan<SteeringNeighbor> neighbors,
		ReadOnlySpan<SteeringObstacle> obstacles,
		in SteeringConfig config)
	{
		var toward = mode switch
		{
			TargetMode.Seek => SteeringStages.Seek(position, target, config.MaxSpeed),
			TargetMode.Arrive => SteeringStages.Arrive(position, target, config.MaxSpeed, config.ArrivalRadius, config.ArrivalTolerance),
			_ => Vec2.Zero,
		};
		var separation = config.SeparationWeight > 0f
			? SteeringStages.Separation(position, key, neighbors, config.SeparationRadius, config.MaxSpeed) * config.SeparationWeight
			: Vec2.Zero;
		var heading = toward != Vec2.Zero ? toward : velocity;
		var avoidance = config.AvoidanceWeight > 0f
			? SteeringStages.Avoidance(position, heading, obstacles, config.AgentRadius, config.AvoidanceLookahead, config.MaxSpeed) * config.AvoidanceWeight
			: Vec2.Zero;
		return (toward + separation + avoidance).LimitLength(config.MaxSpeed);
	}
}

/// <summary>
/// The integration step (C-09): moves velocity toward the desired velocity within the acceleration
/// limit, caps it at max speed, advances the position, and updates the facing. It is not a stage;
/// the entity that owns movement (M3-02) calls it once per tick after the pipeline.
/// </summary>
public static class MovementIntegrator
{
	public readonly record struct Result(Vec2 Position, Vec2 Velocity, Vec2 Facing);

	/// <summary>
	/// <paramref name="facing"/> is the previous unit facing; it is kept while the new speed is at or
	/// below <see cref="Vec2.Epsilon"/>, so a stopped agent does not snap to a default direction.
	/// A delta at or below zero returns the inputs unchanged.
	/// </summary>
	public static Result Step(Vec2 position, Vec2 velocity, Vec2 facing, Vec2 desired, in SteeringConfig config, float delta)
	{
		if (!(delta > 0f))
		{
			return new Result(position, velocity, facing);
		}
		var change = (desired - velocity).LimitLength(Math.Max(0f, config.MaxAcceleration) * delta);
		var next = (velocity + change).LimitLength(config.MaxSpeed);
		var nextFacing = next.Length > Vec2.Epsilon ? next.Normalized() : facing;
		return new Result(position + next * delta, next, nextFacing);
	}
}

/// <summary>Path following for C-07 paths: which point to steer toward, and how.</summary>
public static class PathCursor
{
	/// <summary>
	/// Advances <paramref name="cursor"/> past every intermediate point within
	/// <paramref name="waypointTolerance"/> of <paramref name="position"/>; never past the last point.
	/// Returns the new cursor (clamped to the path; -1 for an empty path).
	/// </summary>
	public static int Advance(ReadOnlySpan<Vec2> path, int cursor, Vec2 position, float waypointTolerance)
	{
		if (path.IsEmpty)
		{
			return -1;
		}
		cursor = Math.Clamp(cursor, 0, path.Length - 1);
		var tolerance = Math.Max(waypointTolerance, Vec2.Epsilon);
		while (cursor < path.Length - 1 && (path[cursor] - position).LengthSquared <= tolerance * tolerance)
		{
			cursor++;
		}
		return cursor;
	}

	/// <summary>Arrive for the last point, Seek before it, None without a path.</summary>
	public static TargetMode ModeAt(int pathLength, int cursor) =>
		pathLength <= 0 || cursor < 0 ? TargetMode.None : cursor >= pathLength - 1 ? TargetMode.Arrive : TargetMode.Seek;
}
