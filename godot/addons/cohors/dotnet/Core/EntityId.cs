namespace RTSFramework.Core;

using System;

/// <summary>
/// EntityId (C-01, M1-01): an entity's identity, index plus generation, packed into 64 bits.
/// Layout shared with GDScript <c>EntityId</c> (addons/cohors/core/entity_id.gd):
/// <c>packed = (generation &lt;&lt; 32) | index</c>. Index <c>0xFFFFFFFF</c> is the invalid sentinel,
/// generation 0 is invalid, and the first live generation is 1. Across the Godot boundary the ID is a
/// signed 64-bit <c>long</c> (<see cref="ToGodot"/> / <see cref="FromGodot"/>) with the same bits.
/// </summary>
public readonly struct EntityId : IEquatable<EntityId>
{
	public const uint InvalidIndex = 0xFFFFFFFF;
	public const uint MaxIndex = 0xFFFFFFFE;
	public const uint MaxGeneration = 0xFFFFFFFF;
	public const uint FirstGeneration = 1;

	public static readonly EntityId Invalid = new(InvalidIndex, 0);

	public uint Index { get; }
	public uint Generation { get; }

	public EntityId(uint index, uint generation)
	{
		Index = index;
		Generation = generation;
	}

	public ulong Packed => ((ulong)Generation << 32) | Index;

	public bool IsValid => Index != InvalidIndex && Generation != 0;

	public static EntityId FromPacked(ulong packed) => new((uint)(packed & 0xFFFFFFFF), (uint)(packed >> 32));

	/// <summary>The value GDScript sees: the packed bits as a signed 64-bit int.</summary>
	public long ToGodot() => unchecked((long)Packed);

	public static EntityId FromGodot(long value) => FromPacked(unchecked((ulong)value));

	/// <summary>The generation after <paramref name="generation"/>; skips 0 on wrap.</summary>
	public static uint NextGeneration(uint generation) =>
		generation == MaxGeneration ? FirstGeneration : generation + 1;

	public bool Equals(EntityId other) => Packed == other.Packed;

	public override bool Equals(object? obj) => obj is EntityId other && Equals(other);

	public override int GetHashCode() => Packed.GetHashCode();

	public static bool operator ==(EntityId left, EntityId right) => left.Equals(right);

	public static bool operator !=(EntityId left, EntityId right) => !left.Equals(right);

	/// <summary>"index:generation", or "invalid".</summary>
	public override string ToString() => IsValid ? $"{Index}:{Generation}" : "invalid";

	/// <summary>The unsigned 16-digit hexadecimal form of <see cref="Packed"/>.</summary>
	public string ToHex() => Packed.ToString("x16");
}
