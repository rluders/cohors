namespace RTSFramework.Combat;

using System;
using RTSFramework.Attributes;
using RTSFramework.Core;

/// <summary>
/// The authored form of one absorption layer (#378): an energy shield, plating or a temporary barrier that
/// takes damage before health. <see cref="Key"/> is an opaque id the game picks (unique per entity);
/// <see cref="Maximum"/> is the layer's value and its starting value, <see cref="RegenerationPerSecond"/> how much it
/// regains per second once <see cref="RegenerationDelaySeconds"/> have passed without a hit.
/// </summary>
/// <remarks>
/// Layers are hit in ascending <see cref="Order"/> (equal orders: the layer added first). A layer resolves the
/// hit against its own <see cref="Armor"/> (<see cref="ArmorClassId.None"/>: the raw amount). With
/// <see cref="StopsOverflow"/>, the hit that breaks the layer ends there; otherwise the rest goes on to the next
/// layer and then to health. <see cref="Attributes"/> lets buffs and upgrades (M10-01) change the maximum and the
/// regeneration over the authored values.
/// </remarks>
public readonly record struct AbsorptionLayerSpec(int Key, int Maximum, float RegenerationPerSecond = 0f, float RegenerationDelaySeconds = 0f)
{
	public ArmorClassId Armor { get; init; }
	public bool StopsOverflow { get; init; }
	public int Order { get; init; }
	public ShieldAttributes Attributes { get; init; }
}

/// <summary>What one layer did during one <see cref="DamageModel.Apply(in DamageRequest, IDamageResolver?)"/>.</summary>
public readonly record struct LayerHit(int Key, int Absorbed, int Remaining, bool Broken);

/// <summary>
/// The state of one absorption layer of a <see cref="DamageModel"/> (#378): its current value, maximum and
/// regeneration. Damage and regeneration change it only through the model, so it is deterministic: time is
/// the caller's delta, never a clock.
/// </summary>
public sealed class AbsorptionLayer
{
	private float _sinceHit;
	private float _carry;

	internal AbsorptionLayer(in AbsorptionLayerSpec spec)
	{
		Spec = spec;
		Armor = spec.Armor;
		Maximum = Math.Max(spec.Maximum, 0);
		Current = Maximum;
		RegenerationPerSecond = NonNegative(spec.RegenerationPerSecond);
		// A new layer is not waiting for a delay: it has not been hit yet.
		_sinceHit = RegenerationDelaySeconds;
	}

	public AbsorptionLayerSpec Spec { get; }
	public int Key => Spec.Key;
	public int Order => Spec.Order;
	public bool StopsOverflow => Spec.StopsOverflow;
	public float RegenerationDelaySeconds => NonNegative(Spec.RegenerationDelaySeconds);

	/// <summary>The armor class hits on this layer resolve against. Starts as the spec's.</summary>
	public ArmorClassId Armor { get; set; }

	public int Maximum { get; private set; }
	public int Current { get; private set; }
	public float RegenerationPerSecond { get; private set; }

	/// <summary>True from the hit that took the layer to zero until it regenerates above zero again.</summary>
	public bool IsBroken { get; private set; }

	/// <summary>Current / Maximum, 0 for a layer with no maximum: what presentation reads.</summary>
	public float Fraction => Maximum > 0 ? (float)Current / Maximum : 0f;

	/// <summary>Changes the maximum. A full layer stays full; otherwise the value is clamped to it.</summary>
	public void SetMaximum(int maximum)
	{
		bool wasFull = Current == Maximum;
		Maximum = Math.Max(maximum, 0);
		Current = wasFull && !IsBroken ? Maximum : Math.Min(Current, Maximum);
		if (Current == Maximum)
		{
			_carry = 0f;
		}
	}

	/// <summary>Changes the regeneration per second (negative or NaN is 0).</summary>
	public void SetRegeneration(float perSecond) => RegenerationPerSecond = NonNegative(perSecond);

	/// <summary>Restarts the delay: no regeneration until <see cref="RegenerationDelaySeconds"/> passed again.</summary>
	internal void MarkHit()
	{
		_sinceHit = 0f;
		_carry = 0f;
	}

	/// <summary>Takes up to <paramref name="amount"/> (> 0) from the layer and returns what it took.</summary>
	internal int Absorb(int amount, out bool broke)
	{
		int taken = Math.Min(amount, Current);
		Current -= taken;
		broke = taken > 0 && Current == 0;
		if (broke)
		{
			IsBroken = true;
		}
		return taken;
	}

	/// <summary>Advances the delay and the regeneration by <paramref name="deltaSeconds"/>. True when a broken layer came back.</summary>
	internal bool Advance(float deltaSeconds)
	{
		if (!(deltaSeconds > 0f))
		{
			return false;
		}
		float delay = RegenerationDelaySeconds;
		float since = _sinceHit + deltaSeconds;
		_sinceHit = Math.Min(since, delay);
		if (since < delay || Current >= Maximum || RegenerationPerSecond <= 0f)
		{
			return false;
		}
		// Only the part of the step after the delay regenerates.
		_carry += RegenerationPerSecond * Math.Min(deltaSeconds, since - delay);
		int missing = Maximum - Current;
		int whole = _carry >= missing ? missing : (int)_carry;
		if (whole <= 0)
		{
			return false;
		}
		Current += whole;
		_carry = Current == Maximum ? 0f : _carry - whole;
		if (IsBroken)
		{
			IsBroken = false;
			return true;
		}
		return false;
	}

	private static float NonNegative(float value) => value > 0f ? value : 0f;
}

/// <summary>
/// Which attributes (M10-01) feed an absorption layer's maximum and regeneration (#378), like
/// <see cref="AttackAttributes"/> for attacks. The spec's values are the base and the entity's modifiers apply
/// over them (<see cref="AttributeSet.EvaluateOver"/>), so a +50 % shield upgrade is a multiply of 1.5.
/// <see cref="AttributeId.None"/> leaves that value on the spec. The maximum rounds half away from zero; negative
/// or NaN results are 0. An entity the set does not know keeps the spec's values.
/// </summary>
public readonly record struct ShieldAttributes(AttributeId Maximum, AttributeId Regeneration)
{
	public static readonly ShieldAttributes None = new(AttributeId.None, AttributeId.None);

	public bool IsNone => Maximum.IsNone && Regeneration.IsNone;

	/// <summary>Sets <paramref name="layer"/>'s maximum and regeneration from <paramref name="set"/> for <paramref name="entity"/>.</summary>
	public void Apply(AttributeSet set, EntityId entity, AbsorptionLayer layer)
	{
		var spec = layer.Spec;
		int maximum = spec.Maximum;
		float regeneration = spec.RegenerationPerSecond;
		if (set.HasEntity(entity))
		{
			if (!Maximum.IsNone && set.EvaluateOver(entity, Maximum, spec.Maximum, out var max))
			{
				maximum = max > 0f ? (int)Math.Min(Math.Round((double)max, MidpointRounding.AwayFromZero), int.MaxValue) : 0;
			}
			if (!Regeneration.IsNone && set.EvaluateOver(entity, Regeneration, spec.RegenerationPerSecond, out var regen))
			{
				regeneration = regen;
			}
		}
		layer.SetMaximum(maximum);
		layer.SetRegeneration(regeneration);
	}
}
