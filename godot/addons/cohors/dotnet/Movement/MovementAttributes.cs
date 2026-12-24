namespace Cohors.Movement;

using System;
using Cohors.Attributes;
using Cohors.Core;

/// <summary>
/// Which attributes (M10-01) feed a unit's speed limits (#342), like <see cref="Combat.AttackAttributes"/>
/// does for attacks. The game picks the IDs (a MovementSpeed attribute, optionally an acceleration one);
/// <see cref="AttributeId.None"/> leaves that limit on the profile. The attribute core attaches no meaning
/// to them: this type is where "max speed" and "max acceleration" are decided.
/// </summary>
/// <remarks>
/// The <see cref="SteeringConfig"/> (the unit's MovementProfile) stays the single authored source: its value
/// is the base, and the entity's modifiers in the <see cref="AttributeSet"/> apply over it
/// (<see cref="AttributeSet.EvaluateOver"/>: add, multiply, override, then the definition's clamp). A slow is
/// a multiply below 1, a root a multiply by 0 (or an override of 0), a buff a multiply above 1. A base value
/// set on the entity for these attributes is not read. An entity the set does not know keeps the profile
/// unchanged (no clamp). A negative or NaN result is floored at 0. The definition's <c>Min..Max</c> must
/// cover the profile speeds (pixels per second in 2D), or the clamp caps them.
/// </remarks>
public readonly record struct MovementAttributes(AttributeId MaxSpeed, AttributeId MaxAcceleration)
{
	public static readonly MovementAttributes None = new(AttributeId.None, AttributeId.None);

	/// <summary>
	/// <paramref name="config"/> with max speed and max acceleration replaced by the evaluated attributes.
	/// Pure: reads never mutate the set, and nothing is allocated.
	/// </summary>
	public SteeringConfig Resolve(AttributeSet set, EntityId entity, in SteeringConfig config)
	{
		if (!set.HasEntity(entity))
		{
			return config;
		}
		return config with
		{
			MaxSpeed = Over(set, entity, MaxSpeed, config.MaxSpeed),
			MaxAcceleration = Over(set, entity, MaxAcceleration, config.MaxAcceleration),
		};
	}

	private static float Over(AttributeSet set, EntityId entity, AttributeId id, float profile)
	{
		if (id.IsNone || !set.EvaluateOver(entity, id, profile, out var value))
		{
			return profile;
		}
		return value > 0f ? value : 0f;
	}
}
