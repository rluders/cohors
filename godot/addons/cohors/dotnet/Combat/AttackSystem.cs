namespace RTSFramework.Combat;

using System.Collections.Generic;
using RTSFramework.Attributes;
using RTSFramework.Core;
using RTSFramework.Environment;

/// <summary>An attack passed validation and started. Melee resolves in the same call, so a completion follows.</summary>
public readonly record struct AttackStarted(EntityId Attacker, EntityId Target);

/// <summary>An attack finished and its damage went through the damage model (which emits E-04 itself).</summary>
public readonly record struct AttackCompleted(EntityId Attacker, EntityId Target, int Damage, bool Destroyed);

/// <summary>E-03 <c>OrderFailed</c> for an attack: <see cref="Reason"/> is <see cref="AttackRules.Reason"/>.</summary>
public readonly record struct AttackFailed(EntityId Attacker, EntityId Target, AttackFailure Failure, string Reason);

/// <summary>The cooldown of one attacker. Time is a caller-supplied delta, never a clock, so replays match.</summary>
public sealed class AttackModel
{
	public AttackModel(AttackProfile profile)
	{
		Profile = profile;
	}

	public AttackProfile Profile { get; set; }

	/// <summary>Seconds until the next attack is allowed; 0 means ready.</summary>
	public float CooldownRemaining { get; private set; }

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
	public void Start(float cooldownSeconds) => CooldownRemaining = cooldownSeconds > 0f ? cooldownSeconds : 0f;
}

/// <summary>
/// The attack path for simulation entities (C-16, M6-02): validate the shared <see cref="AttackTarget"/>,
/// apply the profile's damage through <see cref="DamageSystem"/> (M6-01, which emits E-04
/// <c>DamageApplied</c> and <c>EntityDestroyed</c>), start the cooldown, and buffer attack events in
/// call order for the host to drain. A refused attack changes nothing and buffers one
/// <see cref="AttackFailed"/>. Node entities use <see cref="AttackBridge"/> with the same rules.
/// With an <see cref="AttributeSet"/> (M10-01), damage, range and cooldown are the attacker's evaluated
/// attributes (<see cref="AttackAttributes"/>) instead of the static profile; entities the set does not
/// know keep the profile.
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
		var result = _damage.Apply(target.Entity, profile.Damage, attackerId);
		model.Start(profile.CooldownSeconds);
		_completed.Add(new AttackCompleted(attackerId, target.Entity, result.Applied, result.Destroyed));
		return AttackFailure.None;
	}

	// Visibility never reaches here: only the snapshot decides. Runs after range/height/team and before the
	// cooldown starts, so a blocked attempt costs nothing.
	private AttackFailure CheckLineOfFire(EntityId attackerId, in AttackerState attacker, in TargetState target, EntityId targetId)
	{
		if (Geometry == null)
		{
			return AttackFailure.LineOfFireUnavailable;
		}
		var query = new LineOfFireQuery(attacker.Ground, attacker.Height, target.Ground, target.Height, attackerId, targetId);
		var answer = LineOfFire.Query(Geometry, query, LineOfFirePolicy.Default);
		LastLineOfFire = answer;
		return answer.Outcome switch
		{
			LineOfFireOutcome.Clear => AttackFailure.None,
			LineOfFireOutcome.Blocked => AttackFailure.LineOfFireBlocked,
			_ => AttackFailure.LineOfFireUnavailable,
		};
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
