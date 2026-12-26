namespace Cohors.Combat;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Movement;

/// <summary>The shape of an area effect (#341). Only a circle so far.</summary>
public enum AreaShape : byte
{
	/// <summary>
	/// Every target within <see cref="AreaEffect.Radius"/> of the centre (edge inclusive), measured in 3D: ground
	/// distance and height difference (#353). In 2D every height is 0, so it is a circle on the ground; in 3D it is a
	/// sphere around the impact point, so an air burst reaches aircraft and a ground blast does not reach them. The
	/// ground distance is to the nearest point of the target's <see cref="TargetState.Extent"/> (#447), 0 inside it.
	/// </summary>
	Circle = 0,
}

/// <summary>How damage drops with the distance from the centre of an area effect (#341).</summary>
public enum AreaFalloff : byte
{
	/// <summary>Full damage everywhere in the area.</summary>
	None = 0,

	/// <summary>Full damage at the centre, falling in a straight line to 0 at the edge.</summary>
	Linear = 1,

	/// <summary>The multiplier is read from <see cref="AreaEffect.Curve"/>.</summary>
	Curve = 2,
}

/// <summary>Which teams an area effect damages (#341).</summary>
public enum AreaTeamFilter : byte
{
	/// <summary>Only targets whose team differs from the attacker's (no friendly fire).</summary>
	EnemiesOnly = 0,

	/// <summary>Every team, the attacker's own and the attacker itself included (friendly fire).</summary>
	All = 1,
}

/// <summary>
/// A falloff curve (#341): damage multipliers sampled at evenly spaced distances, from the centre (first
/// sample) to the edge (last sample), read with linear interpolation. One sample is a constant. Samples must
/// be finite and &gt;= 0; values above 1 are allowed (a ring that hits harder than the centre).
/// </summary>
public sealed class AreaFalloffCurve
{
	private readonly float[] _samples;

	public AreaFalloffCurve(IReadOnlyList<float> samples)
	{
		ArgumentNullException.ThrowIfNull(samples);
		if (samples.Count == 0)
		{
			throw new ArgumentException("a falloff curve needs at least one sample", nameof(samples));
		}
		_samples = new float[samples.Count];
		for (int i = 0; i < samples.Count; i++)
		{
			float s = samples[i];
			if (!float.IsFinite(s) || s < 0f)
			{
				throw new ArgumentOutOfRangeException(nameof(samples), $"sample {i} must be finite and >= 0");
			}
			_samples[i] = s;
		}
	}

	public int Count => _samples.Length;

	/// <summary>The multiplier at <paramref name="t"/>, the distance as a fraction of the radius (clamped to 0..1).</summary>
	public float Evaluate(float t)
	{
		int last = _samples.Length - 1;
		if (last == 0 || !(t > 0f))
		{
			return _samples[0];
		}
		if (t >= 1f)
		{
			return _samples[last];
		}
		float x = t * last;
		int i = (int)x;
		if (i >= last)
		{
			return _samples[last];
		}
		return _samples[i] + (_samples[i + 1] - _samples[i]) * (x - i);
	}
}

/// <summary>
/// The shape, falloff and filters of an area effect (#341), the part a projectile spec or an ability carries.
/// A <see cref="Radius"/> of 0 (the default) is no area. <see cref="MaxTargets"/> of 0 or less is unlimited;
/// otherwise the nearest targets are kept (ties by <see cref="EntityId"/>). <see cref="TargetLayers"/>
/// accepts every layer by default.
/// </summary>
public readonly record struct AreaEffect(
	float Radius,
	AreaFalloff Falloff = AreaFalloff.None,
	AreaFalloffCurve? Curve = null,
	AreaTeamFilter Teams = AreaTeamFilter.EnemiesOnly,
	TargetLayerMask TargetLayers = TargetLayerMask.All,
	int MaxTargets = 0,
	AreaShape Shape = AreaShape.Circle)
{
	/// <summary>True when the effect covers an area (a finite radius above 0).</summary>
	public bool IsArea => Radius > 0f && float.IsFinite(Radius);

	/// <summary>The damage multiplier at <paramref name="t"/>, the distance as a fraction of the radius.</summary>
	public float Multiplier(float t) => Falloff switch
	{
		AreaFalloff.Linear => 1f - Math.Clamp(t, 0f, 1f),
		AreaFalloff.Curve => Curve?.Evaluate(t) ?? throw new InvalidOperationException("AreaFalloff.Curve needs a Curve"),
		_ => 1f,
	};
}

/// <summary>
/// One area damage application (#341): <see cref="Damage"/> raw damage of <see cref="DamageType"/> around
/// <see cref="Center"/> (ground plane: 2D x,y; 3D x,z) at <see cref="Height"/> (3D y, compared with
/// <see cref="TargetState.Height"/>; 0 in 2D, #353), shaped and filtered by <see cref="Area"/>.
/// <see cref="AttackerTeam"/> is the team the <see cref="AreaTeamFilter.EnemiesOnly"/> filter spares;
/// <see cref="AreaDamage.NoTeam"/> spares nobody but targets without a team.
/// </summary>
public readonly record struct AreaDamageRequest(
	EntityId Attacker,
	int AttackerTeam,
	Vec2 Center,
	int Damage,
	DamageTypeId DamageType,
	AreaEffect Area,
	float Height = 0f);

/// <summary>
/// One target hit by area damage (#341), for presentation: <see cref="Distance"/> from the centre (3D, height included,
/// to the nearest point of the target's extent, #447),
/// <see cref="Raw"/> the amount after falloff (the request's raw amount), <see cref="Applied"/> the health removed.
/// </summary>
public readonly record struct AreaDamageHit(EntityId Attacker, EntityId Target, float Distance, int Raw, int Applied);

/// <summary>What one <see cref="AreaDamage.Apply"/> did: the number of targets hit and the total health removed.</summary>
public readonly record struct AreaDamageResult(int Hits, int Applied);

/// <summary>
/// Where area damage finds its targets (#341): a ground-plane broad phase (<see cref="CollectInCircle"/>, may over-report,
/// for example the cells of a spatial hash, or <c>SimulationWorld.QueryCircle</c>) and the target state of
/// each candidate (<see cref="ITargetSource"/>), which decides. Order and duplicates do not matter. A broad phase that
/// knows centres only is queried <see cref="AreaDamage.MaxTargetExtent"/> beyond the radius, so it still reports a
/// target whose extent (#447) reaches into the circle.
/// </summary>
public interface IAreaTargetSource : ITargetSource
{
	void CollectInCircle(Vec2 center, float radius, List<EntityId> found);
}

/// <summary>Where an area effect goes (#341): <see cref="AreaDamage"/> implements it; a projectile with a blast calls it on impact.</summary>
public interface IAreaDamageSink
{
	AreaDamageResult Apply(in AreaDamageRequest request);
}

/// <summary>
/// A plain <see cref="IAreaTargetSource"/> (#341): a table of target states the host fills (for example once per
/// tick from a snapshot). <see cref="CollectInCircle"/> scans the whole table, so it suits small worlds and
/// tests; large worlds back the interface with their spatial index. The scan measures to each target's
/// <see cref="TargetState.Extent"/> (#447), so the table needs no <see cref="AreaDamage.MaxTargetExtent"/>.
/// </summary>
public sealed class AreaTargetTable : IAreaTargetSource
{
	private readonly Dictionary<EntityId, TargetState> _targets = new();

	public int Count => _targets.Count;

	public void Set(EntityId id, in TargetState state) => _targets[id] = state;

	public bool Remove(EntityId id) => _targets.Remove(id);

	public void Clear() => _targets.Clear();

	public bool TryGetTarget(EntityId id, out TargetState state) => _targets.TryGetValue(id, out state);

	public void CollectInCircle(Vec2 center, float radius, List<EntityId> found)
	{
		float r2 = radius * radius;
		foreach (var (id, state) in _targets)
		{
			if (state.Extent.DistanceSquared(state.Ground, center) <= r2)
			{
				found.Add(id);
			}
		}
	}
}

/// <summary>
/// Area damage (#341): finds the entities inside a shape, filters them, applies a falloff and resolves damage
/// for each through one <see cref="IProjectileDamageSink"/> (a <see cref="DamageSystem"/>, so the
/// <see cref="DamageSystem.Resolver"/> runs once per target, as a <see cref="DamageSourceKind.Area"/> request).
/// Pure managed code, deterministic: no clocks, no randomness, and targets are damaged in
/// <see cref="EntityId"/> order whatever order the source reports them in.
/// </summary>
/// <remarks>
/// Steps, for a circle: a candidate counts when it is a live entity target (<see cref="TargetState.Alive"/>,
/// <see cref="TargetState.IsEntity"/>), passes the team filter, is on a layer of
/// <see cref="AreaEffect.TargetLayers"/>, and its distance <c>d</c> satisfies <c>d² &lt;= Radius²</c> (the edge is
/// inside), where <c>d²</c> is the squared ground distance plus the squared difference between
/// <see cref="TargetState.Height"/> and <see cref="AreaDamageRequest.Height"/> (#353). The ground distance is to the
/// nearest point of the target's <see cref="TargetState.Extent"/> (#447, <see cref="TargetExtent.DistanceSquared"/>),
/// 0 when the centre lies inside it; without an extent it is the distance to the target's position. Its raw amount is <c>Damage × Multiplier(d / Radius)</c> rounded half away from zero,
/// once; a target whose amount rounds to 0 is not hit. With <see cref="AreaEffect.MaxTargets"/> the nearest
/// targets are kept (equal distances by <see cref="EntityId"/>). The kept targets are then damaged in
/// <see cref="EntityId"/> order, one <see cref="DamageRequest"/> each. A request with no area
/// (<see cref="AreaEffect.IsArea"/> false), a non-finite centre or height, or damage &lt;= 0 hits nothing.
/// The falloff rounding produces the raw amount; the resolver then rounds once for armor, as with
/// attribute-evaluated attack damage.
/// </remarks>
public sealed class AreaDamage : IAreaDamageSink
{
	/// <summary>The team of an attacker that has none: <see cref="AreaTeamFilter.EnemiesOnly"/> then spares only targets without a team.</summary>
	public const int NoTeam = -1;

	private readonly record struct Candidate(EntityId Id, float DistanceSquared, int Raw);

	private static readonly Comparison<Candidate> ByNearest = (a, b) =>
	{
		int c = a.DistanceSquared.CompareTo(b.DistanceSquared);
		return c != 0 ? c : a.Id.Packed.CompareTo(b.Id.Packed);
	};

	private static readonly Comparison<Candidate> ById = (a, b) => a.Id.Packed.CompareTo(b.Id.Packed);

	private readonly IAreaTargetSource _targets;
	private readonly IProjectileDamageSink _damage;
	private readonly List<EntityId> _found = new();
	private readonly List<Candidate> _candidates = new();
	private readonly List<AreaDamageHit> _hits = new();
	private bool _applying;
	private float _maxTargetExtent;

	public AreaDamage(IAreaTargetSource targets, IProjectileDamageSink damage)
	{
		_targets = targets ?? throw new ArgumentNullException(nameof(targets));
		_damage = damage ?? throw new ArgumentNullException(nameof(damage));
	}

	/// <summary>
	/// The largest <see cref="TargetExtent.BoundingRadius"/> of any target the source reports (#447), >= 0: the broad
	/// phase is queried this much beyond the radius, so a source that knows centres only (a spatial index) still
	/// reports a building whose wall is in the blast but whose centre is not. 0 (the default) is right when no target
	/// has an extent, or for an <see cref="AreaTargetTable"/>, whose scan measures to the extent itself.
	/// </summary>
	public float MaxTargetExtent
	{
		get => _maxTargetExtent;
		set => _maxTargetExtent = value >= 0f && float.IsFinite(value) ? value : throw new ArgumentOutOfRangeException(nameof(value), "the extent is finite and >= 0");
	}

	/// <summary>Every target hit, in application order. The host drains them with <see cref="ClearEvents"/>.</summary>
	public IReadOnlyList<AreaDamageHit> HitEvents => _hits;

	public void ClearEvents() => _hits.Clear();

	/// <summary>Applies one area effect. Returns the number of targets hit and the health removed in total.</summary>
	/// <exception cref="InvalidOperationException"><see cref="AreaFalloff.Curve"/> without a curve.</exception>
	public AreaDamageResult Apply(in AreaDamageRequest request)
	{
		var area = request.Area;
		var center = request.Center;
		if (!area.IsArea || request.Damage <= 0 || !float.IsFinite(center.X) || !float.IsFinite(center.Y)
			|| !float.IsFinite(request.Height))
		{
			return default;
		}
		if (area.Falloff == AreaFalloff.Curve && area.Curve == null)
		{
			throw new InvalidOperationException("AreaFalloff.Curve needs an AreaFalloffCurve");
		}
		// A damage sink may apply area damage again (a destroyed unit that explodes): nested calls use their
		// own lists so they cannot clear the ones this call is iterating.
		bool nested = _applying;
		var found = nested ? new List<EntityId>() : _found;
		var candidates = nested ? new List<Candidate>() : _candidates;
		_applying = true;
		try
		{
			Collect(request, found, candidates);
			return Resolve(request, candidates);
		}
		finally
		{
			found.Clear();
			candidates.Clear();
			_applying = nested;
		}
	}

	private void Collect(in AreaDamageRequest request, List<EntityId> found, List<Candidate> candidates)
	{
		var area = request.Area;
		float radius = area.Radius;
		float r2 = radius * radius;
		// The padded sum is rounded up one ulp so float rounding never drops a target the extent check below accepts.
		_targets.CollectInCircle(request.Center, _maxTargetExtent > 0f ? MathF.BitIncrement(radius + _maxTargetExtent) : radius, found);
		foreach (var id in found)
		{
			if (!_targets.TryGetTarget(id, out var state) || !state.IsEntity || !state.Alive)
			{
				continue;
			}
			if (area.Teams == AreaTeamFilter.EnemiesOnly && state.Team == request.AttackerTeam)
			{
				continue;
			}
			if (!state.Layer.IsIn(area.TargetLayers))
			{
				continue;
			}
			float dh = state.Height - request.Height;
			float d2 = state.Extent.DistanceSquared(state.Ground, request.Center) + dh * dh;
			if (!(d2 <= r2))
			{
				continue;
			}
			int raw = Scale(request.Damage, area.Multiplier(MathF.Sqrt(d2) / radius));
			if (raw > 0)
			{
				candidates.Add(new Candidate(id, d2, raw));
			}
		}
		candidates.Sort(ById);
		// A broad phase may report an entity twice; it is hit once.
		int write = 0;
		for (int i = 0; i < candidates.Count; i++)
		{
			if (write == 0 || candidates[write - 1].Id != candidates[i].Id)
			{
				candidates[write++] = candidates[i];
			}
		}
		candidates.RemoveRange(write, candidates.Count - write);
		if (area.MaxTargets > 0 && candidates.Count > area.MaxTargets)
		{
			candidates.Sort(ByNearest);
			candidates.RemoveRange(area.MaxTargets, candidates.Count - area.MaxTargets);
			candidates.Sort(ById);
		}
	}

	private AreaDamageResult Resolve(in AreaDamageRequest request, List<Candidate> candidates)
	{
		int total = 0;
		foreach (var c in candidates)
		{
			int applied = _damage.Apply(new DamageRequest(request.Attacker, c.Id, c.Raw, request.DamageType, DamageSourceKind.Area));
			_hits.Add(new AreaDamageHit(request.Attacker, c.Id, MathF.Sqrt(c.DistanceSquared), c.Raw, applied));
			total = applied > int.MaxValue - total ? int.MaxValue : total + applied;
		}
		return new AreaDamageResult(candidates.Count, total);
	}

	// Half away from zero, once; saturates at int.MaxValue. Like DamageTypeMatrix, the product is decimal with the
	// multiplier read to 7 significant digits, so 5 × 0.7 is exactly 3.5 (→ 4), not 3.4999998.
	private static int Scale(int damage, float multiplier)
	{
		if (!(multiplier > 0f) || !float.IsFinite(multiplier))
		{
			return 0;
		}
		if ((double)damage * multiplier >= int.MaxValue)
		{
			return int.MaxValue;
		}
		return (int)Math.Round(damage * (decimal)multiplier, MidpointRounding.AwayFromZero);
	}
}
