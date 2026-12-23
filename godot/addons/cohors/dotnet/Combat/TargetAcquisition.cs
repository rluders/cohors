namespace RTSFramework.Combat;

using System;
using System.Collections.Generic;
using RTSFramework.Core;
using RTSFramework.Movement;
using RTSFramework.Spatial;
using RTSFramework.Vision;

/// <summary>
/// How a unit without an order picks and follows targets (#339). Saved data refers to the value: never renumber.
/// <list type="bullet">
/// <item><see cref="Aggressive"/>: scans its <see cref="UnitStanceState.AcquisitionRadius"/> and chases a target
/// while the target stays within <see cref="UnitStanceState.Leash"/> + weapon range of the anchor.</item>
/// <item><see cref="Defensive"/>: scans its weapon range only, returns fire on an attacker
/// (<see cref="UnitStanceState.NotifyAttacked"/>) and chases within the shorter
/// <see cref="UnitStanceState.DefensiveLeash"/>.</item>
/// <item><see cref="Hold"/>: fires only at targets in weapon range of where it stands, never moves.</item>
/// <item><see cref="Passive"/>: never acquires, never returns fire.</item>
/// </list>
/// </summary>
public enum UnitStance : byte
{
	Aggressive = 0,
	Defensive = 1,
	Hold = 2,
	Passive = 3,
}

/// <summary>
/// The order a unit is carrying out, as far as acquisition is concerned (#340). It overrides the unit's
/// <see cref="UnitStanceState.Stance"/> until it ends, and the stance comes back. Saved data refers to the value: never renumber.
/// <list type="bullet">
/// <item><see cref="None"/>: no order, or an order without engagement rules (move, follow): the stance decides.</item>
/// <item><see cref="AttackMove"/>: acquire like <see cref="UnitStance.Aggressive"/>, whatever the stance; the leash is
/// measured from where the unit left its route (the anchor follows the unit while it has no target), and a dropped
/// chase never walks back: <see cref="StanceAction.Idle"/> means "go on with the route".</item>
/// <item><see cref="Hold"/>: act as <see cref="UnitStance.Hold"/> (fire in range, never move) until the next order.</item>
/// </list>
/// </summary>
public enum UnitOrderMode : byte
{
	None = 0,
	AttackMove = 1,
	Hold = 2,
}

/// <summary>What the host should do with a unit this tick (#339). Saved data refers to the value: never renumber.</summary>
public enum StanceAction : byte
{
	/// <summary>No target and nothing to do: stand still.</summary>
	Idle = 0,
	/// <summary>The target is in weapon range: attack it (through <see cref="AttackSystem"/> or <see cref="AttackBridge"/>).</summary>
	Attack = 1,
	/// <summary>The target is out of weapon range but within the leash: move toward <see cref="StanceDecision.MoveTo"/>.</summary>
	Chase = 2,
	/// <summary>The unit dropped a chase away from its anchor: move back to <see cref="StanceDecision.MoveTo"/>.</summary>
	Return = 3,
}

/// <summary>One unit's decision for a tick: its target (or <see cref="EntityId.Invalid"/>), the action and where to move.</summary>
public readonly record struct StanceDecision(EntityId Target, StanceAction Action, Vec2 MoveTo);

/// <summary>
/// A target that passed every filter (#339): its id, its state as the <see cref="ITargetSource"/> reported it, and
/// its squared ground distance to the attacker.
/// </summary>
public readonly record struct TargetCandidate(EntityId Id, TargetState State, float DistanceSquared);

/// <summary>
/// Ranks the candidates of one scan (#339). <see cref="Compare"/> returns a negative number when <c>a</c> is
/// preferred over <c>b</c>. It must be a total order, ending in the <see cref="EntityId"/>, so a scan picks the
/// same target whatever order the spatial index reports candidates in.
/// </summary>
public interface ITargetPriority
{
	int Compare(in TargetCandidate a, in TargetCandidate b);
}

/// <summary>The default priority (#339): the nearest target on the ground plane; equal distances by packed <see cref="EntityId"/>, ascending.</summary>
public sealed class NearestTargetPriority : ITargetPriority
{
	public static readonly NearestTargetPriority Instance = new();

	public int Compare(in TargetCandidate a, in TargetCandidate b)
	{
		int byDistance = a.DistanceSquared.CompareTo(b.DistanceSquared);
		return byDistance != 0 ? byDistance : a.Id.Packed.CompareTo(b.Id.Packed);
	}
}

/// <summary>
/// What a team can see this tick (#339): acquisition never picks, and never keeps, a target its team cannot see.
/// Backed by the vision snapshot (<see cref="VisionBackendVisibility"/>), or <see cref="TeamVisibility.All"/>
/// for games without fog.
/// </summary>
public interface ITeamVisibility
{
	bool IsVisible(int team, EntityId target);
}

/// <summary>Visibility from an <see cref="IVisionBackend"/>: the state of its last <see cref="IVisionBackend.Compute"/>. Teams outside 0-65535 see nothing.</summary>
public sealed class VisionBackendVisibility : ITeamVisibility
{
	private readonly IVisionBackend _vision;

	public VisionBackendVisibility(IVisionBackend vision)
	{
		_vision = vision;
	}

	public bool IsVisible(int team, EntityId target) =>
		team is >= 0 and <= ushort.MaxValue && _vision.IsEntityVisible((ushort)team, target);
}

/// <summary>Plain visibility sources (#339).</summary>
public static class TeamVisibility
{
	private sealed class Fixed : ITeamVisibility
	{
		private readonly bool _visible;

		public Fixed(bool visible)
		{
			_visible = visible;
		}

		public bool IsVisible(int team, EntityId target) => _visible;
	}

	/// <summary>Every team sees every entity: for games without fog of war. Choose it explicitly.</summary>
	public static readonly ITeamVisibility All = new Fixed(true);

	/// <summary>No team sees anything: acquisition finds nothing (the fail-closed default of <see cref="TargetAcquisitionBridge"/>).</summary>
	public static readonly ITeamVisibility None = new Fixed(false);
}

/// <summary>
/// The acquisition state of one unit (#339): its stance, radii, anchor, current target and the last attacker
/// reported to it. The host owns one per unit and passes it to <see cref="TargetAcquisition.Update"/> each tick.
/// Distances are world units (pixels in 2D, metres in 3D). Not thread-safe; the tick owns it.
/// </summary>
public sealed class UnitStanceState
{
	/// <summary>Default distance, in world units, under which a returning unit counts as home.</summary>
	public const float DefaultReturnTolerance = 0.5f;

	public UnitStanceState(EntityId unit, UnitStance stance = UnitStance.Aggressive)
	{
		Unit = unit;
		Stance = stance;
	}

	public EntityId Unit { get; }

	/// <summary>The stance; changing it drops the current target, which the next update re-checks or re-scans.</summary>
	public UnitStance Stance
	{
		get => _stance;
		set
		{
			if (_stance != value)
			{
				_stance = value;
				Target = EntityId.Invalid;
			}
		}
	}

	/// <summary>
	/// The order mode (#340); changing it drops the current target and the anchor, so the next update anchors where the
	/// unit stands (an ended order guards the spot it ended on).
	/// </summary>
	public UnitOrderMode OrderMode
	{
		get => _orderMode;
		set
		{
			if (_orderMode != value)
			{
				_orderMode = value;
				Target = EntityId.Invalid;
				ClearAnchor();
			}
		}
	}

	/// <summary>The stance acquisition applies: <see cref="Stance"/>, unless the <see cref="OrderMode"/> overrides it.</summary>
	public UnitStance EffectiveStance => _orderMode switch
	{
		UnitOrderMode.AttackMove => UnitStance.Aggressive,
		UnitOrderMode.Hold => UnitStance.Hold,
		_ => _stance,
	};

	/// <summary>Aggressive scan radius around the unit; 0 or less uses the weapon range. Other stances scan their weapon range.</summary>
	public float AcquisitionRadius { get; set; }

	/// <summary>Aggressive chase limit: a target farther than Leash + weapon range from the anchor is dropped.</summary>
	public float Leash { get; set; }

	/// <summary>Defensive chase limit, usually shorter than <see cref="Leash"/>.</summary>
	public float DefensiveLeash { get; set; }

	/// <summary>A returning unit within this distance of its anchor is home and stops returning.</summary>
	public float ReturnTolerance { get; set; } = DefaultReturnTolerance;

	/// <summary>Where the leash is measured from and where the unit returns to. Unset, the first update takes the unit's position.</summary>
	public Vec2 Anchor { get; private set; }

	public bool HasAnchor { get; private set; }

	/// <summary>The current target, or <see cref="EntityId.Invalid"/>.</summary>
	public EntityId Target { get; internal set; } = EntityId.Invalid;

	/// <summary>True while the unit walks back to its anchor after dropping a chase.</summary>
	public bool Returning { get; internal set; }

	/// <summary>The attacker reported since the last update, or <see cref="EntityId.Invalid"/>.</summary>
	public EntityId PendingAttacker { get; internal set; } = EntityId.Invalid;

	private UnitStance _stance;
	private UnitOrderMode _orderMode;

	/// <summary>Sets the anchor: call it when the unit stops after an order, so it guards that spot.</summary>
	public void SetAnchor(Vec2 ground)
	{
		Anchor = ground;
		HasAnchor = true;
		Returning = false;
	}

	/// <summary>Forgets the anchor; the next update anchors at the unit's position.</summary>
	public void ClearAnchor()
	{
		HasAnchor = false;
		Returning = false;
	}

	/// <summary>Drops the current target (an order took over). The next scan tick looks again.</summary>
	public void ClearTarget()
	{
		Target = EntityId.Invalid;
		PendingAttacker = EntityId.Invalid;
	}

	/// <summary>
	/// Reports that <paramref name="attacker"/> hit this unit. The next update takes it as the target when the unit
	/// has none, its stance returns fire (not <see cref="UnitStance.Passive"/>), and it passes the same filters and
	/// leash as a scanned target; otherwise it is ignored. The last report of a tick wins.
	/// </summary>
	public void NotifyAttacked(EntityId attacker) => PendingAttacker = attacker;
}

/// <summary>
/// Target acquisition (#339): picks a target for an attacker and keeps it, with no Godot types, no clocks and no
/// randomness, so a replay picks the same targets.
/// </summary>
/// <remarks>
/// <para>Scan (<see cref="Acquire"/>): the candidates are the ids the <see cref="ISpatialIndex"/> returns within the
/// radius of the attacker (edge inclusive, the attacker itself excluded; a capped query is repeated uncapped, so
/// friendly crowds never hide an enemy). A candidate counts when the <see cref="ITargetSource"/> reports it as a
/// live entity of another team, on a layer of the weapon's <see cref="AttackProfile.TargetLayers"/>, and the
/// attacker's team sees it (<see cref="ITeamVisibility"/>). The <see cref="ITargetPriority"/> picks one; the
/// default is <see cref="NearestTargetPriority"/>. Distances use the source's positions, not the index's.</para>
/// <para>Retarget rule (<see cref="Update"/>): a unit keeps its target while it stays valid (the same filters) and
/// within the stance's reach; it never switches to a better one. Without a target it scans only on its scan ticks,
/// <c>(tick + Unit.Index) % ScanIntervalTicks == 0</c>, which spreads the scans of many units over the interval,
/// and takes a reported attacker at once (return fire).</para>
/// <para>Reach per stance: Aggressive and Defensive keep a target within Leash (or DefensiveLeash) + weapon range of
/// the anchor; Hold within weapon range of the unit. The weapon range is <see cref="AttackProfile.Range"/>, so the
/// host passes the evaluated profile when attributes modify it.</para>
/// <para>Orders (#340): the stance applied is <see cref="UnitStanceState.EffectiveStance"/>, so an attack-move acts
/// aggressive and a hold order acts hold (see <see cref="UnitOrderMode"/>). <see cref="AttackMoveDriver"/> drives the
/// attack-move orders of simulated units with it.</para>
/// </remarks>
public sealed class TargetAcquisition
{
	/// <summary>Default ticks between the scans of a unit without a target: at 30 Hz, three scans a second.</summary>
	public const int DefaultScanIntervalTicks = 10;

	private readonly ISpatialIndex _index;
	private readonly ITargetSource _targets;
	private readonly ITeamVisibility _visibility;
	private readonly ITargetPriority _priority;
	private long[] _found = new long[64];
	private int _scanInterval = DefaultScanIntervalTicks;

	public TargetAcquisition(ISpatialIndex index, ITargetSource targets, ITeamVisibility visibility, ITargetPriority? priority = null)
	{
		_index = index ?? throw new ArgumentNullException(nameof(index));
		_targets = targets ?? throw new ArgumentNullException(nameof(targets));
		_visibility = visibility ?? throw new ArgumentNullException(nameof(visibility));
		_priority = priority ?? NearestTargetPriority.Instance;
	}

	/// <summary>Ticks between scans of a unit without a target, >= 1 (1 scans every tick).</summary>
	public int ScanIntervalTicks
	{
		get => _scanInterval;
		set => _scanInterval = value >= 1 ? value : throw new ArgumentOutOfRangeException(nameof(value), "the scan interval is at least 1 tick");
	}

	/// <summary>Spatial scans run since construction (a diagnostic for budgets and tests).</summary>
	public long ScanCount { get; private set; }

	/// <summary>True when <paramref name="unit"/> may scan on <paramref name="tick"/>.</summary>
	public bool IsScanTick(EntityId unit, ulong tick) => (tick + unit.Index) % (ulong)_scanInterval == 0;

	/// <summary>
	/// True when <paramref name="target"/> passes the filters for this attacker: a live entity of another team, on a
	/// layer of the weapon, visible to the attacker's team. Range and leash are not checked.
	/// </summary>
	public bool IsValidTarget(EntityId attackerId, in AttackerState attacker, in AttackProfile profile, EntityId target, out TargetState state)
	{
		state = default;
		if (!target.IsValid || target == attackerId || !_targets.TryGetTarget(target, out state))
		{
			return false;
		}
		return state.IsEntity && state.Alive && state.Team != attacker.Team && state.Layer.IsIn(profile.TargetLayers)
			&& _visibility.IsVisible(attacker.Team, target);
	}

	/// <summary>
	/// One scan: the best valid target within <paramref name="radius"/> of the attacker (see the class remarks), or
	/// <see cref="EntityId.Invalid"/>.
	/// </summary>
	public EntityId Acquire(EntityId attackerId, in AttackerState attacker, in AttackProfile profile, float radius) =>
		Scan(attackerId, attacker, profile, radius, default, float.PositiveInfinity);

	/// <summary>
	/// Advances one unit by one tick (see the class remarks) and returns what the host should do: attack the target
	/// in range, chase it, walk back to the anchor, or stand idle. <paramref name="attacker"/> is the unit's current
	/// position and team; <paramref name="profile"/> its weapon.
	/// </summary>
	public StanceDecision Update(UnitStanceState unit, in AttackerState attacker, in AttackProfile profile, ulong tick)
	{
		var pending = unit.PendingAttacker;
		unit.PendingAttacker = EntityId.Invalid;
		var stance = unit.EffectiveStance;
		if (stance == UnitStance.Passive)
		{
			unit.Target = EntityId.Invalid;
			unit.Returning = false;
			return new StanceDecision(EntityId.Invalid, StanceAction.Idle, attacker.Ground);
		}
		if (!unit.HasAnchor || (unit.OrderMode == UnitOrderMode.AttackMove && !unit.Target.IsValid))
		{
			// An attack-moving unit measures its leash from where it leaves the route.
			unit.SetAnchor(attacker.Ground);
		}
		if (stance == UnitStance.Hold)
		{
			unit.Returning = false; // Hold never moves
		}
		var reachCenter = stance == UnitStance.Hold ? attacker.Ground : unit.Anchor;
		float reach = Reach(unit, stance, profile);
		TargetState state = default;
		if (unit.Target.IsValid && !(IsValidTarget(unit.Unit, attacker, profile, unit.Target, out state) && Within(reachCenter, state.Ground, reach)))
		{
			Drop(unit, stance, attacker);
		}
		if (!unit.Target.IsValid && pending.IsValid && IsValidTarget(unit.Unit, attacker, profile, pending, out state)
			&& Within(reachCenter, state.Ground, reach))
		{
			unit.Target = pending;
		}
		if (!unit.Target.IsValid && IsScanTick(unit.Unit, tick))
		{
			float radius = stance == UnitStance.Aggressive && unit.AcquisitionRadius > 0f ? unit.AcquisitionRadius : profile.Range;
			var found = Scan(unit.Unit, attacker, profile, radius, reachCenter, reach);
			if (found.IsValid)
			{
				unit.Target = found;
				_targets.TryGetTarget(found, out state);
			}
		}
		if (unit.Target.IsValid)
		{
			unit.Returning = false;
			return Within(attacker.Ground, state.Ground, profile.Range)
				? new StanceDecision(unit.Target, StanceAction.Attack, state.Ground)
				: new StanceDecision(unit.Target, StanceAction.Chase, state.Ground);
		}
		if (unit.Returning && Within(attacker.Ground, unit.Anchor, unit.ReturnTolerance))
		{
			unit.Returning = false;
		}
		return unit.Returning
			? new StanceDecision(EntityId.Invalid, StanceAction.Return, unit.Anchor)
			: new StanceDecision(EntityId.Invalid, StanceAction.Idle, attacker.Ground);
	}

	private static float Reach(UnitStanceState unit, UnitStance stance, in AttackProfile profile) => stance switch
	{
		UnitStance.Aggressive => MathF.Max(unit.Leash, 0f) + profile.Range,
		UnitStance.Defensive => MathF.Max(unit.DefensiveLeash, 0f) + profile.Range,
		_ => profile.Range,
	};

	// A dropped chase walks home; Hold never moved, so it has nothing to return from, and an attack-move goes on
	// with its route instead.
	private static void Drop(UnitStanceState unit, UnitStance stance, in AttackerState attacker)
	{
		unit.Target = EntityId.Invalid;
		unit.Returning = stance != UnitStance.Hold && unit.OrderMode != UnitOrderMode.AttackMove
			&& !Within(attacker.Ground, unit.Anchor, unit.ReturnTolerance);
	}

	private static bool Within(Vec2 a, Vec2 b, float distance)
	{
		float dx = b.X - a.X;
		float dy = b.Y - a.Y;
		return dx * dx + dy * dy <= distance * distance;
	}

	private EntityId Scan(EntityId attackerId, in AttackerState attacker, in AttackProfile profile, float radius, Vec2 reachCenter, float reach)
	{
		ScanCount++;
		if (!(radius >= 0f))
		{
			return EntityId.Invalid;
		}
		int count = Query(attackerId, attacker.Ground, radius);
		bool any = false;
		TargetCandidate best = default;
		for (int i = 0; i < count; i++)
		{
			var id = EntityId.FromGodot(_found[i]);
			if (!IsValidTarget(attackerId, attacker, profile, id, out var state))
			{
				continue;
			}
			float dx = state.Ground.X - attacker.Ground.X;
			float dy = state.Ground.Y - attacker.Ground.Y;
			float d2 = dx * dx + dy * dy;
			// The index found it within the radius at its indexed position; the source's position decides.
			if (d2 > radius * radius || !Within(reachCenter, state.Ground, reach))
			{
				continue;
			}
			var candidate = new TargetCandidate(id, state, d2);
			if (!any || _priority.Compare(candidate, best) < 0)
			{
				best = candidate;
				any = true;
			}
		}
		return any ? best.Id : EntityId.Invalid;
	}

	// Every id within the radius, uncapped: a capped answer is repeated with the cap raised to the total.
	private int Query(EntityId attackerId, Vec2 center, float radius)
	{
		long exclude = attackerId.IsValid ? attackerId.ToGodot() : 0;
		int cap = _index.MaxResults;
		if (_found.Length < cap)
		{
			_found = new long[cap];
		}
		int total = _index.QueryRadius(center.X, center.Y, radius, exclude, _found, out int written);
		if (total <= written)
		{
			return written;
		}
		if (_found.Length < total)
		{
			_found = new long[total];
		}
		_index.MaxResults = total;
		try
		{
			_index.QueryRadius(center.X, center.Y, radius, exclude, _found, out written);
		}
		finally
		{
			_index.MaxResults = cap;
		}
		return written;
	}
}
