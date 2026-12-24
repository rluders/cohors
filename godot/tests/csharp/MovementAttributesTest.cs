namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using Cohors.Attributes;
using Cohors.Core;
using Cohors.Movement;
using static GdUnit4.Assertions;

/// <summary>#342: the movement consumer of the attribute system. The profile's max speed and acceleration are
/// the base, the entity's modifiers apply over them: slows, roots and buffs, and their removal.</summary>
[TestSuite]
[RequireGodotRuntime]
public class MovementAttributesTest
{
	private static readonly AttributeId Speed = new(0);
	private static readonly AttributeId Acceleration = new(1);
	private static readonly AttributeId Armor = new(2);
	private static readonly EntityId A = new(1, 1);
	private static readonly EntityId B = new(2, 1);
	private static readonly ModifierSource Effect = ModifierSource.FromOwner(5);
	private static readonly MovementAttributes Attributes = new(Speed, Acceleration);
	private static readonly SteeringConfig Profile = SteeringConfig.Default with { MaxSpeed = 4f, MaxAcceleration = 20f };

	private static AttributeSet Set()
	{
		var defs = new List<AttributeDefinition>
		{
			new(Speed, "movement_speed", "m/s", 1f, 0f, 100f),
			new(Acceleration, "movement_acceleration", "m/s2", 1f, 0f, 1000f),
			new(Armor, "armor", "", 0f, 0f, 10f),
		};
		AssertThat(AttributeRegistry.TryCreate(defs, out var registry, out _)).IsEqual(AttributeError.None);
		return new AttributeSet(registry!);
	}

	private static ModifierId Add(AttributeSet set, EntityId target, AttributeId attribute, ModifierOp op, float value, int priority = 0)
	{
		AssertThat(set.AddModifier(new ModifierSpec(target, attribute, op, value, Effect, priority, ModifierSpec.NoExpiry), out var id))
			.IsEqual(AttributeError.None);
		return id;
	}

	[TestCase]
	public void ASlowScalesTheProfileSpeedAndItsRemovalRestoresIt()
	{
		var set = Set();
		var slow = Add(set, A, Speed, ModifierOp.Multiply, 0.75f);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxSpeed).IsEqual(3f);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxAcceleration).IsEqual(20f);
		set.RemoveModifier(slow);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxSpeed).IsEqual(4f);
	}

	[TestCase]
	public void ARootStopsTheUnitByMultiplyOrOverride()
	{
		var set = Set();
		var root = Add(set, A, Speed, ModifierOp.Multiply, 0f);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxSpeed).IsEqual(0f);
		set.RemoveModifier(root);
		Add(set, A, Speed, ModifierOp.Override, 0f, priority: 10);
		Add(set, A, Speed, ModifierOp.Multiply, 1.25f);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxSpeed).IsEqual(0f);
	}

	[TestCase]
	public void ABuffAndASlowComposeInModifierOrder()
	{
		var set = Set();
		Add(set, A, Speed, ModifierOp.Multiply, 1.25f);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxSpeed).IsEqual(5f);
		Add(set, A, Speed, ModifierOp.Multiply, 0.5f);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxSpeed).IsEqual(2.5f);
		Add(set, A, Acceleration, ModifierOp.Add, 10f);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxAcceleration).IsEqual(30f);
	}

	[TestCase]
	public void UnknownEntitiesAndUnconfiguredSlotsKeepTheProfile()
	{
		var set = Set();
		// B has state (armor) but no movement modifier: the profile is its base, not the definition default.
		set.SetBase(B, Armor, 3f);
		AssertThat(Attributes.Resolve(set, B, Profile)).IsEqual(Profile);
		// A is unknown to the set.
		AssertThat(Attributes.Resolve(set, A, Profile)).IsEqual(Profile);
		// None leaves the limit on the profile.
		Add(set, A, Acceleration, ModifierOp.Multiply, 0.5f);
		Add(set, A, Speed, ModifierOp.Multiply, 0.5f);
		AssertThat(new MovementAttributes(Speed, AttributeId.None).Resolve(set, A, Profile).MaxAcceleration).IsEqual(20f);
		AssertThat(MovementAttributes.None.Resolve(set, A, Profile)).IsEqual(Profile);
	}

	[TestCase]
	public void ANegativeResultFloorsAtZeroAndTheDefinitionClampApplies()
	{
		var set = Set();
		var minus = Add(set, A, Speed, ModifierOp.Add, -10f);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxSpeed).IsEqual(0f);
		set.RemoveModifier(minus);
		Add(set, A, Speed, ModifierOp.Multiply, 1000f);
		AssertThat(Attributes.Resolve(set, A, Profile).MaxSpeed).IsEqual(100f);
	}

	[TestCase]
	public void ResolveDoesNotAllocate()
	{
		var set = Set();
		Add(set, A, Speed, ModifierOp.Multiply, 0.5f);
		Add(set, A, Acceleration, ModifierOp.Multiply, 2f);
		var sum = 0f;
		sum += Attributes.Resolve(set, A, Profile).MaxSpeed; // warm up
		var before = GC.GetAllocatedBytesForCurrentThread();
		for (var i = 0; i < 1000; i++)
		{
			sum += Attributes.Resolve(set, A, Profile).MaxSpeed + Attributes.Resolve(set, B, Profile).MaxSpeed;
		}
		AssertThat(GC.GetAllocatedBytesForCurrentThread() - before).IsEqual(0L);
		AssertThat(sum).IsGreater(0f);
	}

	[TestCase]
	public void AZeroSpeedLimitHoldsTheAgentInTheIntegrator()
	{
		var rooted = Profile with { MaxSpeed = 0f };
		var r = MovementIntegrator.Step(new Vec2(1f, 1f), new Vec2(3f, 0f), new Vec2(1f, 0f), new Vec2(4f, 0f), rooted, 0.1f);
		AssertThat(r.Position).IsEqual(new Vec2(1f, 1f));
		AssertThat(r.Velocity).IsEqual(Vec2.Zero);
		AssertThat(r.Facing).IsEqual(new Vec2(1f, 0f));
	}
}
