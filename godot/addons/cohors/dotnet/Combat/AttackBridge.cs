namespace Cohors.Combat;

using Godot;
using Cohors.Environment;
using Cohors.Movement;

/// <summary>
/// GDScript-facing handle on the attack rules (M6-02). The AttackComponent facade owns one: it passes
/// ground positions (3D: x,z; 2D: x,y), height and team, and gets back the failure reason ("" when the
/// attack may go ahead). Damage itself goes through the target's DamageableComponent (M6-01), so this
/// bridge holds only the profile and the cooldown, and no combat arithmetic lives in GDScript.
/// A profile that requires line of fire is checked with <see cref="AttackRules.CheckLineOfFire"/>, the rule
/// <see cref="AttackSystem"/> uses, against the geometry passed to <see cref="check"/>.
/// </summary>
[GlobalClass]
public partial class AttackBridge : RefCounted
{
	private readonly AttackModel _model = new(new AttackProfile(0f, 0, 0f));

	/// <summary>
	/// Sets the profile. <paramref name="targetLayers"/> is the <see cref="TargetLayerMask"/> as an int
	/// (<c>TargetLayers.ALL</c>, or -1, accepts every layer). <paramref name="requiresLineOfFire"/> opts the
	/// weapon into the direct-fire check (<see cref="AttackProfile.RequiresLineOfFire"/>).
	/// A running cooldown is kept (#385); a changed cooldown scales the remaining time by new / old
	/// (<see cref="AttackModel.Profile"/>).
	/// </summary>
	public void configure(float range, int damage, float cooldownSeconds, float maxHeightDifference, long targetLayers,
		bool requiresLineOfFire)
	{
		_model.Profile = new AttackProfile(range, damage, cooldownSeconds,
			maxHeightDifference < 0f ? float.PositiveInfinity : maxHeightDifference,
			RequiresLineOfFire: requiresLineOfFire,
			TargetLayers: TargetLayer.MaskFromGodot(targetLayers));
	}

	public bool get_requires_line_of_fire() => _model.Profile.RequiresLineOfFire;

	public float get_range() => _model.Profile.Range;
	public int get_damage() => _model.Profile.Damage;
	public long get_target_layers() => (long)_model.Profile.TargetLayers;
	public float get_cooldown_remaining() => _model.CooldownRemaining;

	public void tick(float deltaSeconds) => _model.Tick(deltaSeconds);

	/// <summary>Ends the running cooldown on purpose: the next attack is allowed at once.</summary>
	public void reset_cooldown() => _model.ResetCooldown();

	/// <summary>True when the target ground position is within range (boundary inclusive), ignoring height and cooldown.</summary>
	public bool in_range(Vector2 attackerGround, Vector2 targetGround)
	{
		var a = new AttackerState(new Vec2(attackerGround.X, attackerGround.Y), 0f, 0);
		var t = new TargetState(new Vec2(targetGround.X, targetGround.Y), 0f, -1, true, false);
		return AttackRules.Check(a, _model.Profile with { MaxHeightDifference = float.PositiveInfinity }, t, 0f)
			!= AttackFailure.OutOfRange;
	}

	/// <summary>
	/// "" when an attack may start now, otherwise the E-03 reason. Does not start the cooldown.
	/// <paramref name="targetLayer"/> is the target's <see cref="TargetLayer"/> id (ignored for a point).
	/// <paramref name="geometry"/> is the direct-fire geometry, read only when the profile requires line of
	/// fire: a <see cref="LineOfFireBridge"/> or an <see cref="EnvironmentGeometryRuntime"/> (its committed
	/// snapshot). The segment runs between the two ground positions at the two heights (2D callers pass one
	/// plane height for both). Null, a runtime with no snapshot, or another type fails closed with
	/// "line_of_fire_unavailable", as <see cref="AttackSystem"/> does without geometry.
	/// </summary>
	public string check(Vector2 attackerGround, float attackerHeight, int attackerTeam,
		Vector2 targetGround, float targetHeight, int targetTeam, bool targetAlive, bool targetIsEntity, long targetLayer,
		GodotObject? geometry)
	{
		var a = new AttackerState(new Vec2(attackerGround.X, attackerGround.Y), attackerHeight, attackerTeam);
		var t = new TargetState(new Vec2(targetGround.X, targetGround.Y), targetHeight, targetTeam, targetAlive, targetIsEntity,
			TargetLayer.FromGodot(targetLayer));
		var failure = AttackRules.Check(a, _model.Profile, t, _model.CooldownRemaining);
		if (failure == AttackFailure.None && _model.Profile.RequiresLineOfFire)
		{
			var query = new LineOfFireQuery(a.Ground, a.Height, t.Ground, t.Height);
			failure = AttackRules.CheckLineOfFire(SnapshotOf(geometry), query, out _);
		}
		return AttackRules.Reason(failure);
	}

	private static EnvironmentGeometrySnapshot? SnapshotOf(GodotObject? geometry) => geometry switch
	{
		LineOfFireBridge bridge => bridge.Snapshot,
		EnvironmentGeometryRuntime runtime => runtime.Snapshot,
		_ => null,
	};

	/// <summary>Starts the cooldown after the caller applied the attack.</summary>
	public void start() => _model.Start();
}
