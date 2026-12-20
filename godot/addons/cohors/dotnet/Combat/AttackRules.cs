namespace RTSFramework.Combat;

using System;
using RTSFramework.Core;
using RTSFramework.Movement;

/// <summary>Why an attack was refused (C-16, M6-02). <see cref="AttackRules.Reason"/> gives the E-03 string.</summary>
public enum AttackFailure : byte
{
	None = 0,
	/// <summary>The <see cref="AttackTarget"/> holds nothing.</summary>
	NoTarget,
	/// <summary>The target entity no longer exists, or the host cannot resolve it.</summary>
	TargetMissing,
	TargetDead,
	/// <summary>The target is on the attacker's team (or is the attacker).</summary>
	TargetFriendly,
	OutOfRange,
	/// <summary>In range on the ground plane, but the height difference exceeds the profile limit (3D only).</summary>
	HeightOutOfRange,
	OnCooldown,
	/// <summary>A direct-fire attack whose straight path to the target is obstructed (M8-08). Never starts the cooldown.</summary>
	LineOfFireBlocked,
	/// <summary>A direct-fire attack that could not be checked: no occlusion snapshot, bad coordinates, out of bounds, or unknown geometry. Fails closed.</summary>
	LineOfFireUnavailable,
}

/// <summary>
/// Tunable numbers of one attacker. <see cref="Range"/> is a ground-plane distance in world units
/// (pixels in 2D, metres in 3D). <see cref="MaxHeightDifference"/> is the 3D height rule: the vertical
/// gap an attack can bridge. The default is infinity, so height is ignored (2D, or flat 3D maps);
/// set it for units that cannot hit targets on a cliff or in the air. <see cref="RequiresLineOfFire"/> opts a
/// weapon into the direct-fire obstruction check (M8-08); melee and other weapons leave it off.
/// </summary>
public readonly record struct AttackProfile(
	float Range,
	int Damage,
	float CooldownSeconds,
	float MaxHeightDifference = float.PositiveInfinity,
	bool RequiresLineOfFire = false);

/// <summary>An attacker's position on the ground plane (2D: x,y; 3D: x,z), its height (3D y; 0 in 2D) and team.</summary>
public readonly record struct AttackerState(Vec2 Ground, float Height, int Team);

/// <summary>
/// What a target looks like to the attack rules, read fresh on every check. A point target
/// (<see cref="IsEntity"/> false) has no team and cannot die; it is range-checked only.
/// </summary>
public readonly record struct TargetState(Vec2 Ground, float Height, int Team, bool Alive, bool IsEntity = true);

/// <summary>Where the attack rules read target position, team and liveness (the simulation, or a Node-side adapter).</summary>
public interface ITargetSource
{
	bool TryGetTarget(EntityId id, out TargetState state);
}

/// <summary>
/// The shared target handle (C-16). Many attackers or projectiles hold the same instance instead of
/// copying a position or an entity: it stores only the <see cref="EntityId"/> (or a fixed point), and
/// every check resolves it through an <see cref="ITargetSource"/>, so all holders see the target move
/// or die, and <see cref="Retarget"/> switches every holder at once. Not thread-safe; the tick owns it.
/// </summary>
public sealed class AttackTarget
{
	private Vec2 _pointGround;
	private float _pointHeight;
	private bool _isPoint;

	public EntityId Entity { get; private set; } = EntityId.Invalid;

	public bool HasTarget => _isPoint || Entity.IsValid;

	public static AttackTarget ForEntity(EntityId id) => new() { Entity = id };

	public static AttackTarget ForPoint(Vec2 ground, float height = 0f) =>
		new() { _isPoint = true, _pointGround = ground, _pointHeight = height };

	public void Retarget(EntityId id)
	{
		_isPoint = false;
		Entity = id;
	}

	public void Clear()
	{
		_isPoint = false;
		Entity = EntityId.Invalid;
	}

	/// <summary>Reads the target's current state, or the failure that explains why there is none.</summary>
	public AttackFailure Resolve(ITargetSource source, out TargetState state)
	{
		if (_isPoint)
		{
			state = new TargetState(_pointGround, _pointHeight, -1, true, false);
			return AttackFailure.None;
		}
		state = default;
		if (!Entity.IsValid)
		{
			return AttackFailure.NoTarget;
		}
		return source.TryGetTarget(Entity, out state) ? AttackFailure.None : AttackFailure.TargetMissing;
	}
}

/// <summary>
/// The pure attack checks (C-16, M6-02), shared by the simulation path (<see cref="AttackSystem"/>)
/// and the Node path (<see cref="AttackBridge"/>). No Godot types, no clocks.
/// </summary>
/// <remarks>
/// Range rule: the distance between the attacker and target ground positions is compared as squared
/// lengths, <c>dx² + dy² &lt;= Range²</c>, so a target exactly at <see cref="AttackProfile.Range"/> is in
/// range. Entity radii are not added. Height rule: the ground distance alone decides range; only when
/// <see cref="AttackProfile.MaxHeightDifference"/> is finite is <c>|Δheight|</c> also required to be
/// within it. Check order: dead, friendly, range, height, cooldown, so a cooldown never hides a bad target.
/// </remarks>
public static class AttackRules
{
	public static AttackFailure Check(in AttackerState attacker, in AttackProfile profile, in TargetState target, float cooldownRemaining)
	{
		if (target.IsEntity)
		{
			if (!target.Alive)
			{
				return AttackFailure.TargetDead;
			}
			if (target.Team == attacker.Team)
			{
				return AttackFailure.TargetFriendly;
			}
		}
		float dx = target.Ground.X - attacker.Ground.X;
		float dy = target.Ground.Y - attacker.Ground.Y;
		if (dx * dx + dy * dy > profile.Range * profile.Range)
		{
			return AttackFailure.OutOfRange;
		}
		if (MathF.Abs(target.Height - attacker.Height) > profile.MaxHeightDifference)
		{
			return AttackFailure.HeightOutOfRange;
		}
		return cooldownRemaining > 0f ? AttackFailure.OnCooldown : AttackFailure.None;
	}

	/// <summary>The E-03 <c>ORDER_FAILED</c> payload reason for a failure ("" for <see cref="AttackFailure.None"/>).</summary>
	public static string Reason(AttackFailure failure) => failure switch
	{
		AttackFailure.NoTarget => "no_target",
		AttackFailure.TargetMissing => "target_missing",
		AttackFailure.TargetDead => "target_dead",
		AttackFailure.TargetFriendly => "target_friendly",
		AttackFailure.OutOfRange => "out_of_range",
		AttackFailure.HeightOutOfRange => "height_out_of_range",
		AttackFailure.OnCooldown => "on_cooldown",
		AttackFailure.LineOfFireBlocked => "line_of_fire_blocked",
		AttackFailure.LineOfFireUnavailable => "line_of_fire_unavailable",
		_ => "",
	};
}
