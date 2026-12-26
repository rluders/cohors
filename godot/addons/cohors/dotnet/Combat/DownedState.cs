namespace Cohors.Combat;

using System;
using System.Collections.Generic;
using Cohors.Core;

/// <summary>
/// How a downed entity (#455) behaves, set per entity with <see cref="DamageModel.SetDownedRules"/>. Counts are
/// simulation ticks, so a replay at the same tick rate repeats them.
/// </summary>
/// <param name="BleedOutTicks">Ticks without a rescuer before the entity is destroyed; 0 or less: never.</param>
/// <param name="FinishDamage">Damage the entity takes while down before it is finished off: it is destroyed by
/// the hit that takes the total above this limit (0: any hit); negative: damage never finishes it.</param>
/// <param name="RescueTicks">Ticks of rescue work that bring it back (at least 1).</param>
/// <param name="RescueHealthShare">Share of the maximum health it comes back with, 0..1 (at least 1 health).</param>
/// <param name="RestartInterrupted">When the last rescuer stops before the work is done: true starts the work
/// again from zero, false keeps the work done so far.</param>
public readonly record struct DownedRules(int BleedOutTicks, int FinishDamage, int RescueTicks,
	float RescueHealthShare, bool RestartInterrupted = false)
{
	/// <summary>The health a rescued entity with <paramref name="maxHealth"/> comes back with.</summary>
	public int RescuedHealth(int maxHealth)
	{
		if (maxHealth <= 0)
		{
			return 0;
		}
		float share = Math.Clamp(RescueHealthShare, 0f, 1f);
		int health = (int)Math.Round((decimal)maxHealth * (decimal)share, MidpointRounding.AwayFromZero);
		return Math.Clamp(health, 1, maxHealth);
	}
}

/// <summary>What one <see cref="DamageModel.TickDowned"/> step ended in.</summary>
public enum DownedOutcome
{
	/// <summary>Not downed, or still downed.</summary>
	None = 0,
	/// <summary>The bleed-out timer ran out: the entity is destroyed.</summary>
	BledOut = 1,
	/// <summary>The rescue work was done: the entity is back with <see cref="DownedRules.RescuedHealth"/>.</summary>
	Rescued = 2,
}

/// <summary>
/// The state of one downed entity (#455): who put it down (the kill credit), the hit that did, the bleed-out
/// timer, the damage taken while down and the rescue work. <see cref="DamageModel"/> owns it; plain data, no
/// clocks, so the same calls give the same result.
/// </summary>
public sealed class DownedState
{
	private readonly List<EntityId> _rescuers = new();

	internal DownedState(in DownedRules rules, EntityId downedBy, DamageTypeId type, DamageSourceKind kind)
	{
		Rules = rules;
		DownedBy = downedBy;
		DamageType = type;
		Kind = kind;
		BleedOutTicksLeft = rules.BleedOutTicks > 0 ? rules.BleedOutTicks : -1;
	}

	/// <summary>
	/// The rules this episode runs on: those it went down with, or the latest set while it is down. Clearing the
	/// rules while down keeps these, so the episode still ends (rescue, bleed-out or finishing damage).
	/// </summary>
	public DownedRules Rules { get; internal set; }

	/// <summary>The source of the hit that took health to zero; it gets the kill if the entity is lost.</summary>
	public EntityId DownedBy { get; }

	/// <summary>The damage type of the hit that put it down (the one the destruction reports).</summary>
	public DamageTypeId DamageType { get; }

	/// <summary>The source kind of the hit that put it down.</summary>
	public DamageSourceKind Kind { get; }

	/// <summary>Ticks left before it bleeds out; -1 when the rules have no timer. Paused while it is rescued.</summary>
	public int BleedOutTicksLeft { get; internal set; }

	/// <summary>Damage taken while down (resolved amounts).</summary>
	public int DamageTaken { get; internal set; }

	/// <summary>Ticks of rescue work done so far.</summary>
	public int RescueProgress { get; internal set; }

	/// <summary>The entities working on the rescue, in the order they started.</summary>
	public IReadOnlyList<EntityId> Rescuers => _rescuers;

	/// <summary>The first rescuer still working, or <see cref="EntityId.Invalid"/>.</summary>
	public EntityId Rescuer => _rescuers.Count > 0 ? _rescuers[0] : EntityId.Invalid;

	internal bool AddRescuer(EntityId rescuer)
	{
		if (!rescuer.IsValid || _rescuers.Contains(rescuer))
		{
			return false;
		}
		_rescuers.Add(rescuer);
		return true;
	}

	internal bool RemoveRescuer(EntityId rescuer) => _rescuers.Remove(rescuer);
}
