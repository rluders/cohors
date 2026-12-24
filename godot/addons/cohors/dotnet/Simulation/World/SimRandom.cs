namespace Cohors.Simulation;

using System;
using Cohors.Movement;

/// <summary>
/// The seedable RNG owned by a <see cref="SimulationWorld"/> (M4-07): a single-state SplitMix64 stream.
/// Integer-only core, so a sequence is identical on every platform; the
/// float helpers use only exactly-rounded operations on 24-bit values plus one sin/cos pair
/// (<see cref="NextInDisc"/>), which is the single place platform math can differ (see docs/determinism.md).
/// Simulation code must never call <c>GD.Randf</c>, <c>System.Random</c> or similar.
/// </summary>
public sealed class SimRandom
{
	private ulong _state;

	public SimRandom(ulong seed) => _state = seed;

	/// <summary>The current internal state; restoring it with the constructor resumes the stream.</summary>
	public ulong State => _state;

	public ulong NextUInt64()
	{
		_state += 0x9E3779B97F4A7C15UL;
		var z = _state;
		z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
		z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
		return z ^ (z >> 31);
	}

	/// <summary>A float in [0, 1), from the top 24 bits.</summary>
	public float NextFloat() => (NextUInt64() >> 40) * (1f / (1 << 24));

	/// <summary>An int in [0, bound). Throws for a non-positive bound.</summary>
	public int NextInt(int bound)
	{
		if (bound <= 0)
		{
			throw new ArgumentOutOfRangeException(nameof(bound));
		}
		return (int)(NextUInt64() % (ulong)bound);
	}

	/// <summary>A point in the disc of the given radius around the origin; always draws two numbers.</summary>
	public Vec2 NextInDisc(float radius)
	{
		var angle = NextFloat() * (2f * MathF.PI);
		var distance = MathF.Sqrt(NextFloat()) * radius;
		return new Vec2(MathF.Cos(angle) * distance, MathF.Sin(angle) * distance);
	}
}
