namespace Cohors.Attributes;

using System;
using Cohors.Core;

/// <summary>
/// A stable attribute key (M10-01). The game authors the numeric value and keeps it across versions and
/// saves; the framework never assigns or renumbers it. Valid IDs are <c>0 .. AttributeRegistry.MaxAttributes-1</c>.
/// </summary>
public readonly record struct AttributeId(int Value)
{
	/// <summary>"No attribute": consumers use it for an unconfigured slot.</summary>
	public static readonly AttributeId None = new(-1);

	public bool IsNone => Value < 0;

	public override string ToString() => IsNone ? "none" : Value.ToString();
}

/// <summary>A modifier's identity: unique per <see cref="AttributeSet"/>, issued in increasing order, never reused. 0 is invalid.</summary>
public readonly record struct ModifierId(ulong Value)
{
	public static readonly ModifierId Invalid = new(0);

	public bool IsValid => Value != 0;

	public override string ToString() => IsValid ? $"mod{Value}" : "invalid";
}

/// <summary>Whether a <see cref="ModifierSource"/> is a simulation entity or a game-defined owner key (an upgrade, a player, a squad).</summary>
public enum SourceKind : byte
{
	Owner = 0,
	Entity = 1,
}

/// <summary>
/// Who applied a modifier, so everything one source applied can be removed together and equal-priority
/// overrides resolve in a stable order. Orders by <see cref="Kind"/> (owner keys first), then <see cref="Value"/>.
/// </summary>
public readonly record struct ModifierSource(SourceKind Kind, ulong Value) : IComparable<ModifierSource>
{
	public static ModifierSource FromEntity(EntityId id) => new(SourceKind.Entity, id.Packed);

	/// <summary>A game-defined owner: an upgrade, a player, a squad. The framework attaches no meaning to the key.</summary>
	public static ModifierSource FromOwner(ulong key) => new(SourceKind.Owner, key);

	/// <summary>The entity this source names, or <see cref="EntityId.Invalid"/> for an owner key.</summary>
	public EntityId Entity => Kind == SourceKind.Entity ? EntityId.FromPacked(Value) : EntityId.Invalid;

	public int CompareTo(ModifierSource other)
	{
		var byKind = Kind.CompareTo(other.Kind);
		return byKind != 0 ? byKind : Value.CompareTo(other.Value);
	}
}

/// <summary>
/// The evaluation stages, applied in this order: base, then every <see cref="Add"/>, then every
/// <see cref="Multiply"/>, then the winning <see cref="Override"/>, then the clamp to the definition's range.
/// </summary>
public enum ModifierOp : byte
{
	/// <summary>Adds <see cref="ModifierSpec.Value"/> to the running value (negative values subtract).</summary>
	Add = 0,
	/// <summary>Multiplies the running value by <see cref="ModifierSpec.Value"/> (a factor: 1.5 is +50 %, 0 zeroes it).</summary>
	Multiply = 1,
	/// <summary>Replaces the running value. Highest <see cref="ModifierSpec.Priority"/> wins; ties go to the lowest source, then the lowest modifier ID.</summary>
	Override = 2,
}

/// <summary>Why the attribute system rejected a definition, base value or modifier. Nothing changes on a rejection.</summary>
public enum AttributeError : byte
{
	None = 0,
	/// <summary>The ID is outside <c>0..MaxAttributes-1</c> or two definitions share it.</summary>
	InvalidId,
	DuplicateId,
	/// <summary>The key is empty or already used.</summary>
	InvalidKey,
	/// <summary>Default, minimum or maximum is NaN or infinite, or minimum exceeds maximum, or the default is outside the range.</summary>
	InvalidRange,
	/// <summary>A base or modifier value is NaN or infinite.</summary>
	NonFiniteValue,
	UnknownAttribute,
	InvalidEntity,
	/// <summary>The modifier source is an entity ID that is not valid.</summary>
	InvalidSource,
	/// <summary>The operation is not one of <see cref="ModifierOp"/>.</summary>
	InvalidOp,
}

/// <summary>
/// One attribute's contract (M10-01): a stable <see cref="Id"/>, a script-facing <see cref="Key"/>, a declared
/// <see cref="Unit"/> (documentation only: "hp", "units/s", "seconds"; the core attaches no meaning), the
/// <see cref="DefaultBase"/> an entity without an explicit base starts from, and the inclusive
/// <see cref="Min"/>..<see cref="Max"/> every evaluated value is clamped to. Values are 32-bit floats.
/// </summary>
public readonly record struct AttributeDefinition(AttributeId Id, string Key, string Unit, float DefaultBase, float Min, float Max)
{
	public AttributeError Validate()
	{
		if (Id.Value < 0 || Id.Value >= AttributeRegistry.MaxAttributes)
		{
			return AttributeError.InvalidId;
		}
		if (string.IsNullOrWhiteSpace(Key))
		{
			return AttributeError.InvalidKey;
		}
		if (!float.IsFinite(DefaultBase) || !float.IsFinite(Min) || !float.IsFinite(Max) || Min > Max
			|| DefaultBase < Min || DefaultBase > Max)
		{
			return AttributeError.InvalidRange;
		}
		return AttributeError.None;
	}
}

/// <summary>
/// A modifier request. <see cref="Priority"/> only orders <see cref="ModifierOp.Override"/>s.
/// <see cref="ExpiresAtTick"/> is the first simulation tick at which the modifier is gone
/// (<see cref="NoExpiry"/> = until removed); lifetimes are integer ticks, never wall-clock time.
/// </summary>
public readonly record struct ModifierSpec(
	EntityId Target,
	AttributeId Attribute,
	ModifierOp Op,
	float Value,
	ModifierSource Source,
	int Priority = 0,
	long ExpiresAtTick = ModifierSpec.NoExpiry)
{
	public const long NoExpiry = long.MaxValue;
}
