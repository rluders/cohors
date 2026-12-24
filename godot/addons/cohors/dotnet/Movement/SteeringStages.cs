namespace Cohors.Movement;

using System;

/// <summary>
/// The steering stages (C-09, M3-01). Each stage is a pure function of its arguments: no Node, no
/// SceneTree, no physics, no Godot math types, no shared state. Each returns a velocity contribution
/// in units per second, before its weight; <see cref="SteeringPipeline"/> orders, weights, and sums
/// them. No stage integrates position.
///
/// The formulas are the reference for the native port (M3-05): keep the operation order when porting.
/// </summary>
public static class SteeringStages
{
	/// <summary>
	/// Seek: full speed toward the target. Zero when the agent is on the target (distance at or below
	/// <see cref="Vec2.Epsilon"/>), so a zero-length offset never produces NaN.
	/// </summary>
	public static Vec2 Seek(Vec2 position, Vec2 target, float maxSpeed)
	{
		return (target - position).Normalized() * Math.Max(0f, maxSpeed);
	}

	/// <summary>
	/// Arrive: seek that slows linearly inside <paramref name="arrivalRadius"/> and is zero within
	/// <paramref name="arrivalTolerance"/> of the target. A radius at or below the tolerance means no
	/// slowing before the stop.
	/// </summary>
	public static Vec2 Arrive(Vec2 position, Vec2 target, float maxSpeed, float arrivalRadius, float arrivalTolerance)
	{
		var offset = target - position;
		var distance = offset.Length;
		if (distance <= Math.Max(arrivalTolerance, Vec2.Epsilon))
		{
			return Vec2.Zero;
		}
		var speed = Math.Max(0f, maxSpeed);
		if (arrivalRadius > arrivalTolerance && distance < arrivalRadius)
		{
			speed *= distance / arrivalRadius;
		}
		return offset * (speed / distance);
	}

	/// <summary>True when the agent is within the arrival tolerance of the target.</summary>
	public static bool HasArrived(Vec2 position, Vec2 target, float arrivalTolerance)
	{
		var tolerance = Math.Max(arrivalTolerance, Vec2.Epsilon);
		return (target - position).LengthSquared <= tolerance * tolerance;
	}

	/// <summary>
	/// Separation: away from every neighbour closer than <paramref name="radius"/>, each push scaled
	/// by <c>1 - distance / radius</c> and summed in neighbour order, then scaled by max speed. The
	/// sum is not normalized, so a crowded agent pushes harder; the pipeline caps the total.
	///
	/// Two agents at the same position push along the x axis in opposite directions: the one with
	/// the smaller key toward -x, the other toward +x, so the pair stays symmetric. A neighbour with
	/// the agent's own key at the same position is the agent itself and is ignored.
	/// </summary>
	public static Vec2 Separation(Vec2 position, long selfKey, ReadOnlySpan<SteeringNeighbor> neighbors, float radius, float maxSpeed)
	{
		if (!(radius > 0f))
		{
			return Vec2.Zero;
		}
		var sum = Vec2.Zero;
		foreach (var neighbor in neighbors)
		{
			var away = position - neighbor.Position;
			var distance = away.Length;
			if (distance >= radius)
			{
				continue;
			}
			Vec2 direction;
			if (distance <= Vec2.Epsilon)
			{
				if (neighbor.Key == selfKey)
				{
					continue;
				}
				direction = new Vec2(selfKey < neighbor.Key ? -1f : 1f, 0f);
			}
			else
			{
				direction = away * (1f / distance);
			}
			sum += direction * (1f - distance / radius);
		}
		return sum * Math.Max(0f, maxSpeed);
	}

	/// <summary>
	/// Obstacle avoidance: a side-step away from the nearest obstacle that blocks the corridor ahead.
	///
	/// The corridor runs along <paramref name="heading"/> (normalized here; zero heading means no
	/// avoidance) for <paramref name="lookahead"/> plus the combined radius, and is
	/// <c>agentRadius + obstacle.Radius</c> wide on each side. Obstacles behind the agent
	/// (projection &lt; 0) are ignored. The nearest blocking obstacle wins; equal distances keep the
	/// first in input order.
	///
	/// The side-step is perpendicular to the heading, toward the side the obstacle centre is not on:
	/// an obstacle counter-clockwise of the heading gives the clockwise perpendicular, and the reverse.
	/// An obstacle exactly on the heading line gives the counter-clockwise perpendicular
	/// <c>(-heading.y, heading.x)</c>. Its magnitude is max speed times the urgency
	/// <c>1 - ahead / (lookahead + combinedRadius)</c>, clamped to 0..1.
	///
	/// Overlap comes first: when the agent already overlaps an obstacle (centre distance below the
	/// combined radius), wherever its centre is and with or without a heading, the result is a
	/// push-out at max speed along <c>position - centre</c> from the deepest overlap (ties keep the
	/// first in input order). An agent exactly on an obstacle centre is pushed along the
	/// counter-clockwise perpendicular of the heading, or +x without a heading.
	/// </summary>
	public static Vec2 Avoidance(Vec2 position, Vec2 heading, ReadOnlySpan<SteeringObstacle> obstacles, float agentRadius, float lookahead, float maxSpeed)
	{
		if (obstacles.IsEmpty)
		{
			return Vec2.Zero;
		}
		var direction = heading.Normalized();
		var pushOut = PushOut(position, direction, obstacles, agentRadius);
		if (pushOut != Vec2.Zero)
		{
			return pushOut * Math.Max(0f, maxSpeed);
		}
		if (direction == Vec2.Zero)
		{
			return Vec2.Zero;
		}
		var found = false;
		var bestAhead = 0f;
		var bestLateral = 0f;
		var bestReach = 0f;
		foreach (var obstacle in obstacles)
		{
			var toCenter = obstacle.Center - position;
			var ahead = Vec2.Dot(toCenter, direction);
			var combined = Math.Max(0f, agentRadius) + Math.Max(0f, obstacle.Radius);
			var reach = Math.Max(0f, lookahead) + combined;
			if (ahead < 0f || ahead > reach)
			{
				continue;
			}
			var lateral = Vec2.Cross(direction, toCenter);
			if (Math.Abs(lateral) >= combined)
			{
				continue;
			}
			if (!found || ahead < bestAhead)
			{
				found = true;
				bestAhead = ahead;
				bestLateral = lateral;
				bestReach = reach;
			}
		}
		if (!found)
		{
			return Vec2.Zero;
		}
		var side = bestLateral > 0f ? -direction.Perpendicular : direction.Perpendicular;
		var urgency = bestReach > Vec2.Epsilon ? Math.Clamp(1f - bestAhead / bestReach, 0f, 1f) : 1f;
		return side * (Math.Max(0f, maxSpeed) * urgency);
	}

	/// <summary>The unit push-out from the deepest overlapped obstacle, or zero when none overlaps.</summary>
	private static Vec2 PushOut(Vec2 position, Vec2 direction, ReadOnlySpan<SteeringObstacle> obstacles, float agentRadius)
	{
		var found = false;
		var bestDepth = 0f;
		var bestAway = Vec2.Zero;
		foreach (var obstacle in obstacles)
		{
			var away = position - obstacle.Center;
			var distance = away.Length;
			var depth = Math.Max(0f, agentRadius) + Math.Max(0f, obstacle.Radius) - distance;
			if (depth > 0f && (!found || depth > bestDepth))
			{
				found = true;
				bestDepth = depth;
				bestAway = away;
			}
		}
		if (!found)
		{
			return Vec2.Zero;
		}
		var unit = bestAway.Normalized();
		if (unit != Vec2.Zero)
		{
			return unit;
		}
		return direction != Vec2.Zero ? direction.Perpendicular : new Vec2(1f, 0f);
	}
}
