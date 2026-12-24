namespace Cohors.Combat;

using System;
using Cohors.Attributes;
using Cohors.Core;

/// <summary>
/// Which attributes (M10-01) feed an attacker's <see cref="AttackProfile"/>: the first consumer of the
/// shared attribute system. The game picks the IDs; <see cref="AttributeId.None"/> leaves that field on
/// the static profile. The attribute core attaches no meaning to them: this type is where "damage" and
/// "range" are decided.
/// </summary>
/// <remarks>
/// Rounding: damage is a whole number of health, so the evaluated float is rounded half away from zero and
/// floored at 0. Range and cooldown stay floats (a negative result is floored at 0).
/// </remarks>
public readonly record struct AttackAttributes(AttributeId Damage, AttributeId Range, AttributeId Cooldown)
{
	public static readonly AttackAttributes None = new(AttributeId.None, AttributeId.None, AttributeId.None);

	/// <summary>
	/// Writes <paramref name="profile"/> into the set as the base values of <paramref name="entity"/>, so the
	/// profile stays the single authored source and modifiers layer on top of it.
	/// </summary>
	public AttributeError Seed(AttributeSet set, EntityId entity, in AttackProfile profile)
	{
		var error = SeedOne(set, entity, Damage, profile.Damage);
		if (error == AttributeError.None)
		{
			error = SeedOne(set, entity, Range, profile.Range);
		}
		return error == AttributeError.None ? SeedOne(set, entity, Cooldown, profile.CooldownSeconds) : error;
	}

	/// <summary>
	/// <paramref name="profile"/> with each configured field replaced by the evaluated attribute. An
	/// entity the set does not know keeps the static profile. Pure: reads never mutate the set.
	/// </summary>
	public AttackProfile Resolve(AttributeSet set, EntityId entity, in AttackProfile profile)
	{
		var damage = profile.Damage;
		var range = profile.Range;
		var cooldown = profile.CooldownSeconds;
		if (!Damage.IsNone && set.Evaluate(entity, Damage, out var d))
		{
			damage = (int)MathF.Max(0f, MathF.Round(d, MidpointRounding.AwayFromZero));
		}
		if (!Range.IsNone && set.Evaluate(entity, Range, out var r))
		{
			range = MathF.Max(0f, r);
		}
		if (!Cooldown.IsNone && set.Evaluate(entity, Cooldown, out var c))
		{
			cooldown = MathF.Max(0f, c);
		}
		return profile with { Damage = damage, Range = range, CooldownSeconds = cooldown };
	}

	private static AttributeError SeedOne(AttributeSet set, EntityId entity, AttributeId id, float value) =>
		id.IsNone ? AttributeError.None : set.SetBase(entity, id, value);
}
