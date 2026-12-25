namespace Cohors.Combat;

using System.Collections.Generic;
using Cohors.Attributes;
using Cohors.Core;
using Cohors.Environment;

/// <summary>An attack passed validation and started. Melee resolves in the same call, so a completion follows.</summary>
public readonly record struct AttackStarted(EntityId Attacker, EntityId Target);

/// <summary>An attack finished and its damage went through the damage model (which emits E-04 itself).</summary>
public readonly record struct AttackCompleted(EntityId Attacker, EntityId Target, int Damage, bool Destroyed);

/// <summary>E-03 <c>OrderFailed</c> for an attack: <see cref="Reason"/> is <see cref="AttackRules.Reason"/>.</summary>
public readonly record struct AttackFailed(EntityId Attacker, EntityId Target, AttackFailure Failure, string Reason);

/// <summary>
/// The cooldown of one attacker. Time is a caller-supplied delta, never a clock, so replays match.
/// A running cooldown survives a change of values (#385): setting <see cref="Profile"/> keeps
/// <see cref="CooldownRemaining"/>, and when the cooldown itself changes the remaining time is scaled by
/// new / old, so the fraction already waited stays the same (half of a 2 s cooldown left becomes half of a
/// 1 s one). A new cooldown of 0 makes the attacker ready. <see cref="Rescale"/> applies the same rule to an
/// evaluated (attribute-bound) cooldown; <see cref="ResetCooldown"/> makes the attacker ready on purpose.
/// </summary>
public sealed class AttackModel
{
	private AttackProfile _profile;
	// The cooldown the running one is measured against: the value it started with, scaled with every change.
	private float _duration;

	public AttackModel(AttackProfile profile)
	{
		_profile = profile;
		_duration = NonNegative(profile.CooldownSeconds);
	}

	/// <summary>
	/// The static profile. Setting it keeps the running cooldown; a changed <see cref="AttackProfile.CooldownSeconds"/>
	/// scales the remaining time by new / old.
	/// </summary>
	public AttackProfile Profile
	{
		get => _profile;
		set
		{
			float old = NonNegative(_profile.CooldownSeconds), next = NonNegative(value.CooldownSeconds);
			if (next != old)
			{
				if (old > 0f)
				{
					// Scale the reference too, so an attribute-evaluated cooldown is not scaled twice.
					float scale = next / old;
					CooldownRemaining *= scale;
					_duration *= scale;
				}
				else
				{
					Rescale(next);
				}
			}
			_profile = value;
		}
	}

	/// <summary>Seconds until the next attack is allowed; 0 means ready.</summary>
	public float CooldownRemaining { get; private set; }

	/// <summary>The cooldown <see cref="CooldownRemaining"/> counts down from (after any rescale).</summary>
	public float CooldownDuration => _duration;

	public void Tick(float deltaSeconds)
	{
		if (CooldownRemaining > 0f)
		{
			CooldownRemaining = deltaSeconds >= CooldownRemaining ? 0f : CooldownRemaining - deltaSeconds;
		}
	}

	/// <summary>Starts the cooldown after an attack.</summary>
	public void Start() => Start(Profile.CooldownSeconds);

	/// <summary>Starts a cooldown of <paramref name="cooldownSeconds"/> (the evaluated cooldown when attributes modify it).</summary>
	public void Start(float cooldownSeconds)
	{
		_duration = NonNegative(cooldownSeconds);
		CooldownRemaining = _duration;
	}

	/// <summary>
	/// Measures the running cooldown against <paramref name="cooldownSeconds"/> from now on: the remaining time
	/// is scaled by new / <see cref="CooldownDuration"/>, so the progress stays the same; 0 makes the attacker
	/// ready. <see cref="AttackSystem"/> calls it with the evaluated cooldown when attributes are bound.
	/// </summary>
	public void Rescale(float cooldownSeconds)
	{
		float next = NonNegative(cooldownSeconds);
		if (next != _duration && CooldownRemaining > 0f)
		{
			CooldownRemaining = next > 0f ? CooldownRemaining * (next / _duration) : 0f;
		}
		_duration = next;
	}

	/// <summary>Ends the running cooldown: the next attack is allowed at once.</summary>
	public void ResetCooldown() => CooldownRemaining = 0f;

	private static float NonNegative(float seconds) => seconds > 0f ? seconds : 0f;
}

/// <summary>
/// The attack path for simulation entities (C-16, M6-02): validate the shared <see cref="AttackTarget"/>,
/// apply the profile's damage through <see cref="DamageSystem"/> (M6-01, which emits E-04
/// <c>DamageApplied</c> and <c>EntityDestroyed</c>), start the cooldown, and buffer attack events in
/// call order for the host to drain. A refused attack changes nothing and buffers one
/// <see cref="AttackFailed"/>. Node entities use <see cref="AttackBridge"/> with the same rules.
/// With an <see cref="AttributeSet"/> (M10-01), damage, range and cooldown are the attacker's evaluated
/// attributes (<see cref="AttackAttributes"/>) instead of the static profile; entities the set does not
/// know keep the profile. The (rounded) damage is the raw amount of a <see cref="DamageSourceKind.Attack"/>
/// request; <see cref="DamageSystem.Resolver"/> resolves it once. Tick attribute-bound attackers with
/// <see cref="Tick"/> so a changed cooldown attribute rescales the running cooldown (#385).
/// </summary>
public sealed class AttackSystem
{
	private readonly DamageSystem _damage;
	private readonly ITargetSource _targets;
	private readonly List<AttackStarted> _started = new();
	private readonly List<AttackCompleted> _completed = new();
	private readonly List<AttackFailed> _failed = new();

	private readonly AttributeSet? _attributes;
	private readonly AttackAttributes _attackAttributes;

	public AttackSystem(DamageSystem damage, ITargetSource targets)
	{
		_damage = damage;
		_targets = targets;
	}

	public AttackSystem(DamageSystem damage, ITargetSource targets, AttributeSet attributes, AttackAttributes attackAttributes)
		: this(damage, targets)
	{
		_attributes = attributes;
		_attackAttributes = attackAttributes;
	}

	/// <summary>
	/// The environment geometry snapshot direct-fire attacks are checked against. The host swaps it once per
	/// tick, at the commit boundary (<see cref="EnvironmentGeometryPublisher.Commit"/>), so every attack in a
	/// tick sees one generation. Null means no geometry: a weapon that <see cref="AttackProfile.RequiresLineOfFire"/> then fails closed.
	/// </summary>
	public EnvironmentGeometrySnapshot? Geometry { get; set; }

	/// <summary>The line-of-fire answer of the last attack that reached the check (blocking cell); null when no query ran (no snapshot, or the attack failed earlier).</summary>
	public LineOfFireResult? LastLineOfFire { get; private set; }

	public IReadOnlyList<AttackStarted> StartedEvents => _started;
	public IReadOnlyList<AttackCompleted> CompletedEvents => _completed;
	public IReadOnlyList<AttackFailed> FailedEvents => _failed;

	/// <summary>Attempts one attack. Returns <see cref="AttackFailure.None"/> when damage was applied.</summary>
	public AttackFailure TryAttack(EntityId attackerId, in AttackerState attacker, AttackModel model, AttackTarget target)
	{
		LastLineOfFire = null; // describes only this attempt
		var failure = target.Resolve(_targets, out var state);
		if (failure == AttackFailure.None && !target.Entity.IsValid)
		{
			failure = AttackFailure.TargetMissing; // a point has nothing to damage
		}
		if (failure == AttackFailure.None)
		{
			failure = ResolveLiveness(target.Entity, ref state);
		}
		var profile = _attributes == null ? model.Profile : _attackAttributes.Resolve(_attributes, attackerId, model.Profile);
		if (_attributes != null)
		{
			model.Rescale(profile.CooldownSeconds); // a cooldown buff since the last Tick applies to this check
		}
		if (failure == AttackFailure.None)
		{
			failure = AttackRules.Check(attacker, profile, state, model.CooldownRemaining);
		}
		if (failure == AttackFailure.None && profile.RequiresLineOfFire)
		{
			failure = CheckLineOfFire(attackerId, attacker, state, target.Entity);
		}
		if (failure != AttackFailure.None)
		{
			_failed.Add(new AttackFailed(attackerId, target.Entity, failure, AttackRules.Reason(failure)));
			return failure;
		}
		_started.Add(new AttackStarted(attackerId, target.Entity));
		var result = _damage.Apply(new DamageRequest(attackerId, target.Entity, profile.Damage, profile.DamageType, DamageSourceKind.Attack));
		model.Start(profile.CooldownSeconds);
		_completed.Add(new AttackCompleted(attackerId, target.Entity, result.Applied, result.Destroyed));
		return AttackFailure.None;
	}

	/// <summary>
	/// Advances <paramref name="model"/>'s cooldown by <paramref name="deltaSeconds"/>. With an
	/// <see cref="AttributeSet"/>, the running cooldown is first rescaled to the attacker's evaluated cooldown
	/// (<see cref="AttackModel.Rescale"/>), so a buff or debuff landing mid-cooldown keeps the progress. Without
	/// one it is <see cref="AttackModel.Tick"/>. Call it once per simulation tick with the fixed step.
	/// </summary>
	public void Tick(EntityId attackerId, AttackModel model, float deltaSeconds)
	{
		if (_attributes != null && model.CooldownRemaining > 0f)
		{
			model.Rescale(_attackAttributes.Resolve(_attributes, attackerId, model.Profile).CooldownSeconds);
		}
		model.Tick(deltaSeconds);
	}

	// Visibility never reaches here: only the snapshot decides. Runs after range/height/team and before the
	// cooldown starts, so a blocked attempt costs nothing.
	private AttackFailure CheckLineOfFire(EntityId attackerId, in AttackerState attacker, in TargetState target, EntityId targetId)
	{
		var query = new LineOfFireQuery(attacker.Ground, attacker.Height, target.Ground, target.Height, attackerId, targetId);
		var failure = AttackRules.CheckLineOfFire(Geometry, query, out var answer);
		LastLineOfFire = answer;
		return failure;
	}

	// The damage model is the authority on death: an entity without a model cannot be attacked.
	private AttackFailure ResolveLiveness(EntityId id, ref TargetState state)
	{
		if (!_damage.TryGetModel(id, out var model))
		{
			return AttackFailure.TargetMissing;
		}
		state = state with { Alive = state.Alive && model.IsAlive };
		return AttackFailure.None;
	}

	/// <summary>Clears the buffers once the host has delivered the events.</summary>
	public void ClearEvents()
	{
		_started.Clear();
		_completed.Clear();
		_failed.Clear();
	}
}
