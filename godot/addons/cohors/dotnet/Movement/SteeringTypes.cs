namespace Cohors.Movement;

using System;
using System.Collections.Generic;

/// <summary>
/// A ground-plane vector for the steering stages (C-09, M3-01). The stages use it instead of Godot
/// math types so the formulas port to the C++ core (M3-05) unchanged. 2D callers use (x, y); 3D
/// callers use (x, z). Lengths are world units: pixels in 2D, metres in 3D.
/// </summary>
public readonly struct Vec2 : IEquatable<Vec2>
{
	/// <summary>Lengths at or below this are treated as zero; no stage divides by a shorter vector.</summary>
	public const float Epsilon = 1e-6f;

	public static readonly Vec2 Zero = new(0f, 0f);

	public float X { get; }
	public float Y { get; }

	public Vec2(float x, float y)
	{
		X = x;
		Y = y;
	}

	public float Length => MathF.Sqrt(X * X + Y * Y);
	public float LengthSquared => X * X + Y * Y;

	/// <summary>The unit vector, or <see cref="Zero"/> when the length is at or below <see cref="Epsilon"/>.</summary>
	public Vec2 Normalized()
	{
		var length = Length;
		return length > Epsilon ? new Vec2(X / length, Y / length) : Zero;
	}

	/// <summary>This vector shortened to <paramref name="max"/> when longer; never longer than max (max ≤ 0 gives zero).</summary>
	public Vec2 LimitLength(float max)
	{
		if (max <= 0f)
		{
			return Zero;
		}
		var length = Length;
		return length > max ? this * (max / length) : this;
	}

	/// <summary>The counter-clockwise perpendicular (-y, x).</summary>
	public Vec2 Perpendicular => new(-Y, X);

	public static float Dot(Vec2 a, Vec2 b) => a.X * b.X + a.Y * b.Y;

	/// <summary>The z of the 3D cross product: positive when <paramref name="b"/> is counter-clockwise of <paramref name="a"/>.</summary>
	public static float Cross(Vec2 a, Vec2 b) => a.X * b.Y - a.Y * b.X;

	public static Vec2 operator +(Vec2 a, Vec2 b) => new(a.X + b.X, a.Y + b.Y);
	public static Vec2 operator -(Vec2 a, Vec2 b) => new(a.X - b.X, a.Y - b.Y);
	public static Vec2 operator -(Vec2 a) => new(-a.X, -a.Y);
	public static Vec2 operator *(Vec2 a, float s) => new(a.X * s, a.Y * s);

	public bool Equals(Vec2 other) => X.Equals(other.X) && Y.Equals(other.Y);
	public override bool Equals(object? obj) => obj is Vec2 other && Equals(other);
	public override int GetHashCode() => HashCode.Combine(X, Y);
	public static bool operator ==(Vec2 a, Vec2 b) => a.Equals(b);
	public static bool operator !=(Vec2 a, Vec2 b) => !a.Equals(b);
	public override string ToString() => $"({X}, {Y})";
}

/// <summary>How the target stage treats an agent's target.</summary>
public enum TargetMode : byte
{
	/// <summary>No target: the target stage contributes nothing.</summary>
	None = 0,
	/// <summary>An intermediate waypoint: full speed toward it.</summary>
	Seek = 1,
	/// <summary>The final point: slow inside the arrival radius, stop within the tolerance.</summary>
	Arrive = 2,
}

/// <summary>A neighbour seen by the separation stage. <see cref="Key"/> breaks ties for coincident agents.</summary>
public readonly record struct SteeringNeighbor(Vec2 Position, long Key);

/// <summary>A circular obstacle on the ground plane.</summary>
public readonly record struct SteeringObstacle(Vec2 Center, float Radius);

/// <summary>
/// Steering configuration (C-09) as plain data; <c>MovementProfile</c> is its authorable form. Lengths
/// are world units, speeds units per second, acceleration units per second squared.
/// </summary>
public readonly record struct SteeringConfig(
	float MaxSpeed,
	float MaxAcceleration,
	float ArrivalRadius,
	float ArrivalTolerance,
	float WaypointTolerance,
	float AgentRadius,
	float SeparationRadius,
	float SeparationWeight,
	float AvoidanceLookahead,
	float AvoidanceWeight)
{
	/// <summary>The defaults of <c>MovementProfile</c> (3D scale, metres).</summary>
	public static readonly SteeringConfig Default = new(
		MaxSpeed: 5f,
		MaxAcceleration: 20f,
		ArrivalRadius: 2f,
		ArrivalTolerance: 0.1f,
		WaypointTolerance: 0.5f,
		AgentRadius: 0.5f,
		SeparationRadius: 1.5f,
		SeparationWeight: 1f,
		AvoidanceLookahead: 3f,
		AvoidanceWeight: 1f);

	/// <summary>
	/// Every impossible setting as a readable message; empty when the configuration is usable. A NaN or
	/// infinite value is reported once as not finite; the bounds checks apply to finite values.
	/// </summary>
	public IReadOnlyList<string> Validate()
	{
		var errors = new List<string>();
		var fields = new (string Name, float Value)[]
		{
			("max_speed", MaxSpeed), ("max_acceleration", MaxAcceleration), ("arrival_radius", ArrivalRadius),
			("arrival_tolerance", ArrivalTolerance), ("waypoint_tolerance", WaypointTolerance), ("agent_radius", AgentRadius),
			("separation_radius", SeparationRadius), ("separation_weight", SeparationWeight),
			("avoidance_lookahead", AvoidanceLookahead), ("avoidance_weight", AvoidanceWeight),
		};
		foreach (var (name, value) in fields)
		{
			if (!float.IsFinite(value))
			{
				errors.Add($"{name} must be a finite number (is {value})");
			}
		}
		if (float.IsFinite(MaxSpeed) && MaxSpeed <= 0f) errors.Add($"max_speed must be greater than 0 (is {MaxSpeed})");
		if (float.IsFinite(MaxAcceleration) && MaxAcceleration <= 0f) errors.Add($"max_acceleration must be greater than 0 (is {MaxAcceleration})");
		if (float.IsFinite(ArrivalTolerance) && ArrivalTolerance < 0f) errors.Add($"arrival_tolerance must not be negative (is {ArrivalTolerance})");
		if (float.IsFinite(ArrivalRadius) && float.IsFinite(ArrivalTolerance) && ArrivalRadius < ArrivalTolerance)
		{
			errors.Add($"arrival_radius ({ArrivalRadius}) must be at least arrival_tolerance ({ArrivalTolerance})");
		}
		foreach (var (name, value) in fields[4..])
		{
			if (float.IsFinite(value) && value < 0f)
			{
				errors.Add($"{name} must not be negative (is {value})");
			}
		}
		return errors;
	}
}
