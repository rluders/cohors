namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Spatial;

/// <summary>Stable identity of one control point. Chosen by the host; never reused for another point.</summary>
public readonly record struct ControlPointId(int Value);

/// <summary>
/// The generic lifecycle of a discrete control point. <see cref="Neutral"/> and <see cref="Owned"/> are
/// decided by the owner the ownership authority reports; <see cref="Contested"/> is the state of the last
/// evaluated tick (more than one team present); <see cref="Locked"/> freezes progress and ownership;
/// <see cref="Disabled"/> removes the point from evaluation. Games extend the lifecycle by reading
/// transitions, not by adding values here.
/// </summary>
public enum ControlPointState
{
	Neutral,
	Owned,
	Contested,
	Locked,
	Disabled,
}

/// <summary>
/// Game-authored capture policy. Every rate is an integer in progress units per simulation tick, so
/// results are exact and platform independent; the core hardcodes no rate and assumes no team count.
/// </summary>
/// <param name="CaptureThreshold">Progress needed to take ownership of a neutral point (&gt; 0).</param>
/// <param name="CaptureRate">Progress a team adds per tick while it holds the point alone (&gt;= 0).</param>
/// <param name="NeutralizeRate">Progress an enemy removes from the owner's hold per tick (&gt;= 0).</param>
/// <param name="DecayRate">Partial progress drifts back to the resting value (0 for a neutral point, the threshold for an owned one) by this much per tick when nobody is present (&gt;= 0; 0 holds it).</param>
/// <param name="MinPresence">Units a team needs inside the point to count as present (&gt;= 1).</param>
/// <param name="RatePerExtraUnit">Added to <see cref="CaptureRate"/> / <see cref="NeutralizeRate"/> for each unit above <see cref="MinPresence"/>, up to <see cref="MaxCountedUnits"/> (&gt;= 0).</param>
/// <param name="MaxCountedUnits">Units beyond this add no further rate; 0 means no cap.</param>
/// <param name="Radius">Capture radius a spatial adapter uses when it gathers presence (&gt;= 0); the evaluator itself ignores geometry.</param>
public sealed record ControlPointPolicy(
	int CaptureThreshold,
	int CaptureRate,
	int NeutralizeRate,
	int DecayRate = 0,
	int MinPresence = 1,
	int RatePerExtraUnit = 0,
	int MaxCountedUnits = 0,
	float Radius = 0f)
{
	/// <summary>Null when valid, otherwise the first problem.</summary>
	public string? Validate()
	{
		if (CaptureThreshold <= 0) { return "capture_threshold"; }
		if (CaptureRate < 0 || NeutralizeRate < 0 || DecayRate < 0 || RatePerExtraUnit < 0) { return "negative_rate"; }
		if (MinPresence < 1) { return "min_presence"; }
		if (MaxCountedUnits < 0) { return "max_counted_units"; }
		if (!(Radius >= 0f) || float.IsInfinity(Radius)) { return "radius"; }
		return null;
	}

	internal long Scaled(int baseRate, int units)
	{
		var counted = MaxCountedUnits > 0 ? Math.Min(units, MaxCountedUnits) : units;
		return baseRate + (long)RatePerExtraUnit * Math.Max(0, counted - MinPresence);
	}
}

/// <summary>One eligible entity inside one point on the tick being evaluated.</summary>
public readonly record struct ControlPointPresence(ControlPointId Point, EntityId Entity, int Team);

/// <summary>
/// The ownership authority (M9-03, #226). The control point never stores an authoritative owner: it reads
/// it here and commits a change here, atomically. <see cref="NoOwner"/> is the neutral owner.
/// <see cref="AnchorOwnership"/> is the implementation over the GDScript <c>OwnershipService</c>.
/// </summary>
public interface IControlPointOwnership
{
	const int NoOwner = -1;

	/// <summary>The current owner team of <paramref name="point"/>, or <see cref="NoOwner"/>.</summary>
	int OwnerOf(ControlPointId point);

	/// <summary>Commits the transfer; false with a reason code leaves ownership unchanged.</summary>
	bool TryTransfer(ControlPointId point, int newOwner, long tick, out string reason);
}

/// <summary>A point changed lifecycle state this tick.</summary>
public readonly record struct ControlPointStateChanged(ControlPointId Point, ControlPointState From, ControlPointState To, long Tick);

/// <summary>Ownership moved to <see cref="Team"/> (a capture); <see cref="PreviousOwner"/> is <see cref="IControlPointOwnership.NoOwner"/> for a neutral point.</summary>
public readonly record struct ControlPointCaptured(ControlPointId Point, int Team, int PreviousOwner, long Tick);

/// <summary>An owner lost the point to neutral.</summary>
public readonly record struct ControlPointNeutralized(ControlPointId Point, int PreviousOwner, long Tick);

/// <summary>The ownership authority refused a transfer; the point keeps its owner and retries next tick.</summary>
public readonly record struct ControlPointTransferRejected(ControlPointId Point, int RequestedOwner, string Reason, long Tick);

/// <summary>
/// Discrete control points (M11-02): objective points with capture progress, <b>not</b> a territory
/// model. A point is a stable identity with an optional anchor entity and a capture policy; a spatial
/// region map or an influence field is a different data model and is deliberately not part of it.
///
/// The host supplies one presence snapshot per simulation tick (see <see cref="SpatialPresenceAdapter"/>
/// for a spatial-index adapter); nothing here scans the scene tree. Rules, all deterministic:
/// <list type="bullet">
/// <item>A team is present when it has at least <see cref="ControlPointPolicy.MinPresence"/> live, valid-team entities (an entity counts once).</item>
/// <item>More than one team present: the point is contested and progress pauses; it does not reverse, so no tie-break is needed.</item>
/// <item>One team present: its own point restores progress; an enemy's point loses progress until neutral (a neutralization), then that team builds progress to the threshold (a capture). Progress built for another team on a neutral point is undone first.</item>
/// <item>Nobody present: progress decays by the policy's decay rate.</item>
/// </list>
/// Points evaluate in ascending id order and teams are sorted, so results never depend on the order or
/// hashing of the input. Events are buffered for the host to drain: state, capture and neutralization events only on real transitions, and one rejection diagnostic per refusal streak.
/// </summary>
public sealed class ControlPoints
{
	private sealed class Point
	{
		public ControlPointId Id;
		public EntityId Anchor;
		public PlanePointF Position;
		public ControlPointPolicy Policy = null!;
		public int Progress;
		public int Capturer = IControlPointOwnership.NoOwner;
		public ControlPointState State = ControlPointState.Neutral;
		public long Revision;
		public bool Locked;
		public bool Disabled;
		public bool Contested;
		public int LastOwner = IControlPointOwnership.NoOwner;
		public bool RejectPending;
		public bool TransferAttempted;
	}

	private readonly SortedDictionary<int, Point> _points = new();
	private readonly IControlPointOwnership _ownership;
	private readonly Func<int, bool> _isValidTeam;
	private readonly Func<EntityId, bool> _isAlive;
	private readonly List<ControlPointStateChanged> _stateChanged = new();
	private readonly List<ControlPointCaptured> _captured = new();
	private readonly List<ControlPointNeutralized> _neutralized = new();
	private readonly List<ControlPointTransferRejected> _rejected = new();

	/// <param name="ownership">The ownership authority (M9-03).</param>
	/// <param name="isValidTeam">Team validity; null accepts any non-negative team.</param>
	/// <param name="isAlive">Entity liveness; null treats every entity as alive. Stale entities are ignored.</param>
	public ControlPoints(IControlPointOwnership ownership, Func<int, bool>? isValidTeam = null, Func<EntityId, bool>? isAlive = null)
	{
		_ownership = ownership ?? throw new ArgumentNullException(nameof(ownership));
		_isValidTeam = isValidTeam ?? (team => team >= 0);
		_isAlive = isAlive ?? (_ => true);
	}

	public int Count => _points.Count;

	public IReadOnlyList<ControlPointStateChanged> StateEvents => _stateChanged;
	public IReadOnlyList<ControlPointCaptured> CapturedEvents => _captured;
	public IReadOnlyList<ControlPointNeutralized> NeutralizedEvents => _neutralized;
	public IReadOnlyList<ControlPointTransferRejected> RejectedEvents => _rejected;

	/// <summary>Registers a point. False when the id is taken or the policy is invalid.</summary>
	public bool Add(ControlPointId id, ControlPointPolicy policy, PlanePointF position = default, EntityId anchor = default)
	{
		if (policy == null || policy.Validate() != null || _points.ContainsKey(id.Value))
		{
			return false;
		}
		var point = new Point { Id = id, Policy = policy, Position = position, Anchor = anchor };
		Reconcile(point);
		point.State = Resting(point);
		_points.Add(id.Value, point);
		return true;
	}

	public bool Remove(ControlPointId id) => _points.Remove(id.Value);

	public bool Contains(ControlPointId id) => _points.ContainsKey(id.Value);

	/// <summary>Registered ids in ascending order.</summary>
	public IEnumerable<ControlPointId> Ids()
	{
		foreach (var key in _points.Keys)
		{
			yield return new ControlPointId(key);
		}
	}

	public bool TryGetState(ControlPointId id, out ControlPointState state)
	{
		if (_points.TryGetValue(id.Value, out var point))
		{
			state = point.State;
			return true;
		}
		state = ControlPointState.Neutral;
		return false;
	}

	public int Progress(ControlPointId id) => _points.TryGetValue(id.Value, out var p) ? p.Progress : 0;

	/// <summary>The team whose progress <see cref="Progress"/> measures on a neutral point, or the authority's owner on an owned one.</summary>
	public int Capturer(ControlPointId id)
	{
		if (!_points.TryGetValue(id.Value, out var p))
		{
			return IControlPointOwnership.NoOwner;
		}
		var owner = _ownership.OwnerOf(id);
		return owner != IControlPointOwnership.NoOwner ? owner : p.Capturer;
	}

	public int Owner(ControlPointId id) => _points.ContainsKey(id.Value) ? _ownership.OwnerOf(id) : IControlPointOwnership.NoOwner;

	/// <summary>Counts every progress or state change; lets a consumer skip points that did not move.</summary>
	public long Revision(ControlPointId id) => _points.TryGetValue(id.Value, out var p) ? p.Revision : 0;

	public EntityId Anchor(ControlPointId id) => _points.TryGetValue(id.Value, out var p) ? p.Anchor : EntityId.Invalid;

	public PlanePointF Position(ControlPointId id) => _points.TryGetValue(id.Value, out var p) ? p.Position : default;

	public ControlPointPolicy? Policy(ControlPointId id) => _points.TryGetValue(id.Value, out var p) ? p.Policy : null;

	/// <summary>Freezes (or releases) progress and ownership. Emits a state transition when the state changes.</summary>
	public bool SetLocked(ControlPointId id, bool locked, long tick) => Flag(id, tick, p => p.Locked = locked);

	/// <summary>Removes (or restores) the point from evaluation. Emits a state transition when the state changes.</summary>
	public bool SetDisabled(ControlPointId id, bool disabled, long tick) => Flag(id, tick, p => p.Disabled = disabled);

	/// <summary>Clears buffered events once the host has delivered them.</summary>
	public void ClearEvents()
	{
		_stateChanged.Clear();
		_captured.Clear();
		_neutralized.Clear();
		_rejected.Clear();
	}

	/// <summary>
	/// Advances every registered point by one simulation tick from one presence snapshot. Presence for
	/// unknown points, invalid teams and stale entities is ignored; points without presence still
	/// decay. Input order does not matter.
	/// </summary>
	public void Evaluate(long tick, IReadOnlyList<ControlPointPresence> presence)
	{
		// An entity reported under two teams in one point is ambiguous and ignored (order-independent).
		var ambiguous = new HashSet<(int Point, ulong Entity)>();
		var firstTeam = new Dictionary<(int Point, ulong Entity), int>();
		for (var i = 0; i < presence.Count; i++)
		{
			var sample = presence[i];
			if (!Eligible(sample))
			{
				continue; // an ineligible sample never makes a valid one ambiguous
			}
			var key = (sample.Point.Value, sample.Entity.Packed);
			if (!firstTeam.TryAdd(key, sample.Team) && firstTeam[key] != sample.Team)
			{
				ambiguous.Add(key);
			}
		}

		// point -> team -> distinct live entities. Sorted containers make the result order-independent.
		var seen = new Dictionary<int, SortedDictionary<int, HashSet<ulong>>>();
		for (var i = 0; i < presence.Count; i++)
		{
			var sample = presence[i];
			if (!Eligible(sample) || ambiguous.Contains((sample.Point.Value, sample.Entity.Packed)))
			{
				continue;
			}
			if (!seen.TryGetValue(sample.Point.Value, out var teams))
			{
				teams = new SortedDictionary<int, HashSet<ulong>>();
				seen[sample.Point.Value] = teams;
			}
			if (!teams.TryGetValue(sample.Team, out var units))
			{
				units = new HashSet<ulong>();
				teams[sample.Team] = units;
			}
			units.Add(sample.Entity.Packed);
		}

		// A snapshot: an ownership listener may add or remove points while a transfer commits. A point
		// removed before its turn is skipped; one added during the pass is evaluated from the next tick.
		var order = new List<Point>(_points.Values);
		foreach (var point in order)
		{
			if (!_points.TryGetValue(point.Id.Value, out var current) || !ReferenceEquals(current, point))
			{
				continue;
			}
			Reconcile(point);
			if (point.Disabled)
			{
				continue;
			}
			seen.TryGetValue(point.Id.Value, out var teams);
			Step(point, tick, teams);
		}
	}

	private bool Eligible(ControlPointPresence sample) =>
		_points.ContainsKey(sample.Point.Value) && sample.Entity.IsValid && _isValidTeam(sample.Team) && _isAlive(sample.Entity);

	private bool Flag(ControlPointId id, long tick, Action<Point> set)
	{
		if (!_points.TryGetValue(id.Value, out var point))
		{
			return false;
		}
		set(point);
		if (point.Locked || point.Disabled)
		{
			point.Contested = false; // a stale contest must not come back on unlock
		}
		Reconcile(point);
		Transition(point, point.Disabled ? ControlPointState.Disabled : point.Locked ? ControlPointState.Locked : point.Contested ? ControlPointState.Contested : Resting(point), tick);
		return true;
	}

	/// <summary>
	/// Brings progress in line with an owner the authority changed outside this module (or one that
	/// already existed at registration): an owned point rests at the threshold, a neutral one at zero.
	/// </summary>
	private void Reconcile(Point point)
	{
		var owner = _ownership.OwnerOf(point.Id);
		if (owner == point.LastOwner)
		{
			return;
		}
		point.LastOwner = owner;
		point.Capturer = owner;
		point.Progress = owner == IControlPointOwnership.NoOwner ? 0 : point.Policy.CaptureThreshold;
		point.Revision++;
	}

	private ControlPointState Resting(Point point) =>
		_ownership.OwnerOf(point.Id) == IControlPointOwnership.NoOwner ? ControlPointState.Neutral : ControlPointState.Owned;

	private void Step(Point point, long tick, SortedDictionary<int, HashSet<ulong>>? teams)
	{
		if (point.Locked)
		{
			return;
		}

		// Teams that meet the minimum presence, ascending by team id.
		var present = new List<(int Team, int Units)>();
		if (teams != null)
		{
			foreach (var pair in teams)
			{
				if (pair.Value.Count >= point.Policy.MinPresence)
				{
					present.Add((pair.Key, pair.Value.Count));
				}
			}
		}

		point.TransferAttempted = false;
		var contested = present.Count > 1;
		point.Contested = contested;
		if (!contested)
		{
			if (present.Count == 1)
			{
				Advance(point, tick, present[0].Team, present[0].Units);
			}
			else
			{
				Decay(point);
			}
		}
		if (!point.TransferAttempted)
		{
			point.RejectPending = false;
		}
		// A listener of the transfer may have locked or disabled the point; keep that state.
		Transition(point, point.Disabled ? ControlPointState.Disabled : point.Locked ? ControlPointState.Locked : contested ? ControlPointState.Contested : Resting(point), tick);
	}

	private void Advance(Point point, long tick, int team, int units)
	{
		var policy = point.Policy;
		var owner = _ownership.OwnerOf(point.Id);
		if (owner == team)
		{
			SetProgress(point, (int)Math.Min(policy.CaptureThreshold, point.Progress + policy.Scaled(policy.CaptureRate, units)));
			return;
		}
		if (owner != IControlPointOwnership.NoOwner)
		{
			SetProgress(point, (int)Math.Max(0, point.Progress - policy.Scaled(policy.NeutralizeRate, units)));
			if (point.Progress == 0)
			{
				Transfer(point, tick, IControlPointOwnership.NoOwner, owner, team);
			}
			return;
		}

		// Neutral: progress belongs to one capturer; a different team undoes it before building its own.
		if (point.Progress == 0 || point.Capturer == IControlPointOwnership.NoOwner)
		{
			point.Capturer = team;
		}
		if (point.Capturer == team)
		{
			SetProgress(point, (int)Math.Min(policy.CaptureThreshold, point.Progress + policy.Scaled(policy.CaptureRate, units)));
			if (point.Progress >= policy.CaptureThreshold)
			{
				Transfer(point, tick, team, IControlPointOwnership.NoOwner, team);
			}
			return;
		}
		SetProgress(point, (int)Math.Max(0, point.Progress - policy.Scaled(policy.CaptureRate, units)));
		if (point.Progress == 0)
		{
			point.Capturer = team;
		}
	}

	private void Decay(Point point)
	{
		var owner = _ownership.OwnerOf(point.Id);
		var decay = point.Policy.DecayRate;
		if (decay == 0)
		{
			return;
		}
		if (owner != IControlPointOwnership.NoOwner)
		{
			SetProgress(point, (int)Math.Min((long)point.Policy.CaptureThreshold, (long)point.Progress + decay));
		}
		else
		{
			SetProgress(point, Math.Max(0, point.Progress - decay));
			if (point.Progress == 0)
			{
				point.Capturer = IControlPointOwnership.NoOwner;
			}
		}
	}

	/// <summary>Commits a transfer; on a refusal progress stays at its extreme and the transfer retries next tick.</summary>
	private void Transfer(Point point, long tick, int newOwner, int previous, int actor)
	{
		point.TransferAttempted = true;
		if (!_ownership.TryTransfer(point.Id, newOwner, tick, out var reason))
		{
			// One diagnostic per refusal streak; the retry itself continues every tick.
			if (!point.RejectPending)
			{
				point.RejectPending = true;
				_rejected.Add(new ControlPointTransferRejected(point.Id, newOwner, reason, tick));
			}
			return;
		}
		point.RejectPending = false;
		point.LastOwner = newOwner;
		if (newOwner == IControlPointOwnership.NoOwner)
		{
			point.Capturer = actor;
			SetProgress(point, 0);
			_neutralized.Add(new ControlPointNeutralized(point.Id, previous, tick));
		}
		else
		{
			point.Capturer = newOwner;
			SetProgress(point, point.Policy.CaptureThreshold);
			_captured.Add(new ControlPointCaptured(point.Id, newOwner, previous, tick));
		}
		point.Revision++;
	}

	private void SetProgress(Point point, int value)
	{
		if (value != point.Progress)
		{
			point.Progress = value;
			point.Revision++;
		}
	}

	private void Transition(Point point, ControlPointState to, long tick)
	{
		if (point.State == to)
		{
			return;
		}
		_stateChanged.Add(new ControlPointStateChanged(point.Id, point.State, to, tick));
		point.State = to;
		point.Revision++;
	}
}

/// <summary>A float point on the simulation plane (a control point's world position).</summary>
public readonly record struct PlanePointF(float X, float Y);

/// <summary>
/// The optional region-query adapter: builds the presence snapshot for <see cref="ControlPoints"/> from an
/// <see cref="ISpatialIndex"/> (C-10) in one batched query, so the host never scans the scene tree. It
/// answers "who is inside each point's radius"; it models discrete points, not regions or influence.
/// </summary>
public static class SpatialPresenceAdapter
{
	/// <param name="teamOf">Team of an entity (packed id); a negative result is skipped as ineligible.</param>
	public static List<ControlPointPresence> Gather(ControlPoints points, ISpatialIndex index, Func<long, int> teamOf)
	{
		var ids = new List<ControlPointId>();
		var xs = new List<float>();
		var ys = new List<float>();
		var radii = new List<float>();
		foreach (var id in points.Ids())
		{
			var position = points.Position(id);
			ids.Add(id);
			xs.Add(position.X);
			ys.Add(position.Y);
			radii.Add(points.Policy(id)!.Radius);
		}

		var presence = new List<ControlPointPresence>();
		if (ids.Count == 0)
		{
			return presence;
		}
		var result = index.QueryBatch(xs.ToArray(), ys.ToArray(), radii.ToArray(), ReadOnlySpan<long>.Empty);
		var needed = 0;
		for (var i = 0; i < ids.Count; i++)
		{
			if (result.Truncated(i))
			{
				needed = Math.Max(needed, result.Totals[i]);
			}
		}
		if (needed > 0)
		{
			// A capped query drops the farthest units and could hide a contesting team: re-query with a
			// cap that fits every row, then restore the host's cap.
			var cap = index.MaxResults;
			try
			{
				index.MaxResults = needed;
				result = index.QueryBatch(xs.ToArray(), ys.ToArray(), radii.ToArray(), ReadOnlySpan<long>.Empty);
			}
			finally
			{
				index.MaxResults = cap;
			}
		}
		for (var i = 0; i < ids.Count; i++)
		{
			foreach (var packed in result.For(i))
			{
				var team = teamOf(packed);
				if (team >= 0)
				{
					presence.Add(new ControlPointPresence(ids[i], EntityId.FromGodot(packed), team));
				}
			}
		}
		return presence;
	}
}
