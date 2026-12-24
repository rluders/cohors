namespace Cohors.Simulation;

using System;
using Cohors.Movement;

/// <summary>
/// FNV-1a 64-bit over the raw bits of authoritative state (M4-07). Cheap, order-sensitive, and free of
/// presentation state. Floats are hashed by bit pattern, with -0 folded into +0, so the hash detects any
/// real divergence on the same build.
/// </summary>
public struct StateHasher
{
	private const ulong Offset = 14695981039346656037UL;
	private const ulong Prime = 1099511628211UL;

	private ulong _hash;

	public StateHasher() => _hash = Offset;

	public readonly ulong Value => _hash;

	public void Add(ulong value)
	{
		for (var i = 0; i < 8; i++)
		{
			_hash = (_hash ^ ((value >> (i * 8)) & 0xFF)) * Prime;
		}
	}

	public void Add(uint value) => Add((ulong)value);

	public void Add(float value) => Add((uint)BitConverter.SingleToInt32Bits(value == 0f ? 0f : value));

	public void Add(Vec2 value)
	{
		Add(value.X);
		Add(value.Y);
	}
}
