namespace Cohors.Combat;

/// <summary>How a projectile travels. One simulation handles every kind; the kind is data (M6-03).</summary>
public enum ProjectileMotion
{
	/// <summary>Resolves on its first step, whatever the distance.</summary>
	Instant = 0,

	/// <summary>Homes on the target in 3D, in a straight line from where it is to the target's position (height included).</summary>
	Travelling = 1,

	/// <summary>
	/// Homes on the target along the ground plane; its height runs from the launch height to the target's height
	/// plus a parabola of <see cref="ProjectileSpec.ArcHeight"/>, so it comes down on the target at the end of the arc.
	/// </summary>
	Arcing = 2,
}

/// <summary>
/// The data that defines a projectile (C-16, M6-03). Instant, travelling and arcing projectiles are
/// values of this struct, not classes. Units are simulation units and seconds.
/// </summary>
/// <param name="Motion">Travel kind.</param>
/// <param name="Speed">
/// Units per second: along the 3D path for <see cref="ProjectileMotion.Travelling"/>, along the ground plane for
/// <see cref="ProjectileMotion.Arcing"/> (ignored by <see cref="ProjectileMotion.Instant"/>).
/// </param>
/// <param name="HitRadius">The projectile hits when its path comes within this 3D distance of the target's position (height included).</param>
/// <param name="Lifetime">Seconds after which an unresolved projectile times out; zero or less means no timeout.</param>
/// <param name="Damage">Raw amount handed to the damage sink on a hit.</param>
/// <param name="ArcHeight">Peak height above the straight line for <see cref="ProjectileMotion.Arcing"/>; simulated, so the shell only hits where the arc meets the target.</param>
/// <param name="DamageType">Damage type of the hit (#337); untyped by default.</param>
/// <param name="Blast">
/// Splash on impact (#341). With an area (<see cref="AreaEffect.IsArea"/>) the hit applies <see cref="Damage"/>
/// as area damage around the impact point (the target's position, height included) instead of to the target alone;
/// the default has none.
/// </param>
/// <param name="TargetLayers">
/// The layers the projectile may hit (#338), usually the weapon's <see cref="AttackProfile.TargetLayers"/>. A target
/// whose layer leaves the mask in flight ends the projectile as <see cref="ProjectileOutcome.TargetLayer"/>, without
/// damage. Every layer by default.
/// </param>
/// <param name="Suppression">
/// Suppression the projectile hands to <see cref="ProjectileSimulation.Suppression"/> when it ends (#453): to its target
/// on a hit, and to every entity within <see cref="SuppressionRadius"/> of where it ended. 0 (the default) suppresses nobody.
/// </param>
/// <param name="SuppressionRadius">The radius of that suppression around the end point, in 3D; 0 reaches the target only, even with a <see cref="Blast"/> (<c>ProjectileData.spawn</c> passes the larger of the two).</param>
public readonly record struct ProjectileSpec(
	ProjectileMotion Motion,
	float Speed,
	float HitRadius,
	float Lifetime,
	int Damage,
	float ArcHeight = 0f,
	DamageTypeId DamageType = default,
	AreaEffect Blast = default,
	TargetLayerMask TargetLayers = TargetLayerMask.All,
	float Suppression = 0f,
	float SuppressionRadius = 0f);
