namespace Cohors.Combat;

using System;
using System.Collections.Generic;
using System.Numerics;
using System.Runtime.ExceptionServices;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Simulation;

/// <summary>
/// Reads where a projectile's target is and which <see cref="TargetLayer"/> it is on (#338). Positions are
/// simulation space: X and Z are the ground plane, Y is height (the same axes the presentation adapters use; 0 in
/// 2D). Returns false when the target is dead or gone. Backed by a snapshot or a plain table, never by a Node, so
/// the simulation stays Node-free.
/// </summary>
public interface IProjectileTargetView
{
	bool TryGetTarget(EntityId target, out Vector3 position, out TargetLayer layer);
}

/// <summary>
/// Where a hit goes: the damage model (C-16). Receives one <see cref="DamageSourceKind.Projectile"/>
/// request (raw damage and type of the spec) and returns the health actually removed. The projectile never
/// touches health itself; the host wires this to a <see cref="DamageSystem"/> (which implements it and
/// resolves the request once) or to a Node entity's component.
/// </summary>
public interface IProjectileDamageSink
{
	int Apply(in DamageRequest request);
}

/// <summary>How a projectile ended.</summary>
public enum ProjectileOutcome
{
	/// <summary>Reached the target; damage was handed to the sink (the area sink for a blast).</summary>
	Hit = 0,

	/// <summary>Lifetime ran out before reaching the target; no damage.</summary>
	Timeout = 1,

	/// <summary>The target died or disappeared in flight; no damage.</summary>
	TargetLost = 2,

	/// <summary>The target is on a layer outside <see cref="ProjectileSpec.TargetLayers"/> (#338); no damage.</summary>
	TargetLayer = 3,
}

/// <summary>
/// An effect for presentation: a projectile ended at <see cref="Position"/> (hit, timeout, lost or refused layer).
/// <see cref="Applied"/> is the health removed; for a blast, the total over every target it hit.
/// </summary>
public readonly record struct ProjectileEvent(
	ProjectileOutcome Outcome,
	EntityId Projectile,
	EntityId Source,
	EntityId Target,
	Vector3 Position,
	int Applied);

/// <summary>One live projectile as presentation reads it: this tick and the previous one, for interpolation.</summary>
public readonly record struct ProjectileState(
	EntityId Id,
	Vector3 Position,
	Vector3 PreviousPosition,
	float Facing,
	EntityId Source,
	EntityId Target);

/// <summary>
/// The projectile simulation (C-16, M6-03): spawn, travel, hit test, timeout and resolution through the
/// damage sink. Pure managed code: no Godot types and no Node references, so 2D and 3D share it and the
/// visual only follows <see cref="States"/>. Hits resolve in 3D (#353): a projectile carries a height, and it
/// hits when the segment it moved along this step comes within <see cref="ProjectileSpec.HitRadius"/> of the
/// target's position, height included, so a shot can reach an aircraft at altitude or pass under it, and an
/// arcing shell hits where its arc comes down, not where it crosses the target on the ground. A 2D world keeps
/// every height at 0 and resolves on the plane. Deterministic: no clocks, no randomness.
/// Any number of projectiles may share one target <see cref="EntityId"/>; the target is only a key into
/// the <see cref="IProjectileTargetView"/>. A projectile whose spec has a <see cref="ProjectileSpec.Blast"/>
/// hands its hit to the <see cref="IAreaDamageSink"/> (#341) instead: area damage centred on the impact point
/// (the target's position, height included), sparing the source's team unless the blast hits all teams. The
/// area sink measures to the nearest point of each target's extent (#447), so a shell that lands beside a building
/// reaches its wall.
/// A projectile with <see cref="ProjectileSpec.Suppression"/> reports its end to <see cref="Suppression"/> (#453): a
/// hit is a shot at its target, any other ending an impact where it stopped; both after the damage, once every
/// projectile of the step has advanced.
/// </summary>
public sealed class ProjectileSimulation
{
	private sealed class Live
	{
		public EntityId Id;
		public EntityId Source;
		public int SourceTeam;
		public EntityId Target;
		public ProjectileSpec Spec;
		public Vector3 Position;
		public Vector3 Previous;
		public Vector3 Start;
		public float Facing;
		public float Age;
		public float Travelled;
		public bool Ended;  // cancelled, or retired by a step
		public bool Resolving;  // its hit is in the damage sink
	}

	private readonly EntityIdAllocator _ids = new();
	private readonly List<Live> _live = new();
	private readonly List<Live> _batch = new();
	// Each report with the sink that was set when its projectile ended: it goes there, even if the sink changes before
	// the reports are sent.
	private readonly List<(ISuppressionSink Sink, FireReport Report)> _reports = new();
	private readonly List<ProjectileEvent> _events = new();
	private readonly List<ProjectileState> _states = new();
	private readonly IProjectileTargetView _targets;
	private readonly IProjectileDamageSink _damage;
	private readonly IAreaDamageSink? _area;
	private bool _advancing;
	private bool _reporting;

	/// <param name="area">Where blasts go (#341), usually an <see cref="AreaDamage"/> over the same damage sink; null refuses blast specs.</param>
	public ProjectileSimulation(IProjectileTargetView targets, IProjectileDamageSink damage, IAreaDamageSink? area = null)
	{
		_targets = targets ?? throw new ArgumentNullException(nameof(targets));
		_damage = damage ?? throw new ArgumentNullException(nameof(damage));
		_area = area;
	}

	public int Count => _live.Count;

	/// <summary>Where projectiles with <see cref="ProjectileSpec.Suppression"/> report their end (#453); null reports nothing.</summary>
	public ISuppressionSink? Suppression { get; set; }

	/// <summary>Hit, timeout and lost events, in resolution order. The host drains them with <see cref="ClearEvents"/>.</summary>
	public IReadOnlyList<ProjectileEvent> Events => _events;

	/// <summary>Live projectiles in spawn order; rebuilt by every <see cref="Step"/> and <see cref="Spawn"/>.</summary>
	public IReadOnlyList<ProjectileState> States => _states;

	public void ClearEvents() => _events.Clear();

	/// <summary>
	/// Starts a projectile at <paramref name="start"/> aimed at <paramref name="target"/>. Returns its ID.
	/// <paramref name="sourceTeam"/> is the team a blast spares (<see cref="AreaTeamFilter.EnemiesOnly"/>).
	/// </summary>
	/// <exception cref="InvalidOperationException">The spec has a blast and the simulation has no area sink.</exception>
	public EntityId Spawn(in ProjectileSpec spec, Vector3 start, EntityId target, EntityId source, int sourceTeam = AreaDamage.NoTeam)
	{
		if (spec.Blast.IsArea && _area == null)
		{
			throw new InvalidOperationException("a projectile with a blast needs an IAreaDamageSink");
		}
		var live = new Live
		{
			Id = _ids.Allocate(),
			Source = source,
			SourceTeam = sourceTeam,
			Target = target,
			Spec = spec,
			Position = start,
			Previous = start,
			Start = start,
		};
		_live.Add(live);
		_states.Add(new ProjectileState(live.Id, live.Position, live.Previous, live.Facing, live.Source, live.Target));
		return live.Id;
	}

	/// <summary>
	/// Gives a live projectile suppression (#453): <paramref name="amount"/> within <paramref name="radius"/> of where
	/// it ends, fire from <paramref name="sourceTeam"/>. False when it is not live.
	/// </summary>
	public bool SetSuppression(EntityId id, int sourceTeam, float amount, float radius)
	{
		foreach (var p in _live)
		{
			if (p.Id == id)
			{
				p.Spec = p.Spec with { Suppression = amount, SuppressionRadius = radius };
				p.SourceTeam = sourceTeam;
				return true;
			}
		}
		return false;
	}

	/// <summary>Cancels a projectile without damage or event (for example when its owner is removed).</summary>
	public bool Cancel(EntityId id)
	{
		for (int i = 0; i < _live.Count; i++)
		{
			if (_live[i].Id == id)
			{
				_live[i].Ended = true;
				_live.RemoveAt(i);
				_ids.Free(id);
				RebuildStates();
				return true;
			}
		}
		return false;
	}

	/// <summary>
	/// Advances every projectile by <paramref name="dt"/> seconds, in spawn order. Suppression reports are sent after
	/// every projectile has advanced, in the order the projectiles ended. A sink may call back into the simulation
	/// (<see cref="Spawn"/>, <see cref="Cancel"/>, even <see cref="Step"/>): a nested step advances the projectiles live
	/// at that moment and the outer one skips any that ended meanwhile; the reports of a step started from a sink are
	/// sent after the ones already waiting. Each report goes to the <see cref="Suppression"/> sink that was set when its
	/// projectile ended. No report of a projectile that ended is lost: <see cref="States"/> is rebuilt even when a sink
	/// throws, and when the damage sink throws, the reports already waiting stay queued and go out with the next send
	/// (the enclosing step's, when a caller catches the failure of a nested step; otherwise the next
	/// <see cref="Step"/>'s). When a suppression sink throws, the other reports are still sent and the exception is
	/// thrown after them (an <see cref="AggregateException"/> when several throw).
	/// </summary>
	public void Step(float dt)
	{
		// Iterate a snapshot: the damage sink may cancel projectiles (this one or others), spawn them or step again
		// mid-step, which would shift list indexes. Ended ones are flagged and skipped; none is advanced twice by one
		// step or skipped. A step nested in the loop (from the damage sink) gets its own snapshot.
		bool nested = _advancing;
		var batch = nested ? new List<Live>(_live) : _batch;
		if (!nested)
		{
			_batch.Clear();
			_batch.AddRange(_live);
			_advancing = true;
		}
		try
		{
			try
			{
				AdvanceAll(batch, dt);
			}
			finally
			{
				if (!nested)
				{
					_advancing = false;
					_batch.Clear();
				}
			}
			SendReports();
		}
		finally
		{
			RebuildStates();
		}
	}

	private void AdvanceAll(List<Live> batch, float dt)
	{
		foreach (var p in batch)
		{
			if (p.Ended || p.Resolving)
			{
				continue;
			}
			if (Advance(p, dt, out var outcome, out int applied))
			{
				p.Ended = true;
				_events.Add(new ProjectileEvent(outcome, p.Id, p.Source, p.Target, p.Position, applied));
				if (_live.Remove(p))  // false when the sink cancelled it
				{
					_ids.Free(p.Id);
				}
				if (p.Spec.Suppression > 0f && Suppression is { } sink)
				{
					_reports.Add((sink, new FireReport(p.Source, p.SourceTeam,
						outcome == ProjectileOutcome.Hit ? p.Target : EntityId.Invalid, p.Position, p.Spec.Suppression,
						p.Spec.SuppressionRadius)));
				}
			}
		}
	}

	// Sends the reports once no loop is running: a suppression handler may step again, and the running send reaches
	// the reports that step adds. A sink that throws does not stop the others; its exception is thrown at the end.
	private void SendReports()
	{
		if (_advancing || _reporting)
		{
			return;
		}
		_reporting = true;
		List<Exception>? failures = null;
		try
		{
			for (int i = 0; i < _reports.Count; i++)
			{
				var (sink, report) = _reports[i];
				try
				{
					sink.Report(report);
				}
				catch (Exception e)
				{
					(failures ??= new List<Exception>()).Add(e);
				}
			}
		}
		finally
		{
			_reports.Clear();
			_reporting = false;
		}
		if (failures is { Count: 1 })
		{
			ExceptionDispatchInfo.Capture(failures[0]).Throw();
		}
		if (failures != null)
		{
			throw new AggregateException("suppression sinks failed", failures);
		}
	}

	// Returns true when the projectile ended this step.
	private bool Advance(Live p, float dt, out ProjectileOutcome outcome, out int applied)
	{
		applied = 0;
		p.Previous = p.Position;
		p.Age += dt;

		if (!_targets.TryGetTarget(p.Target, out var target, out var layer))
		{
			outcome = ProjectileOutcome.TargetLost;
			return true;
		}
		if (!layer.IsIn(p.Spec.TargetLayers))
		{
			outcome = ProjectileOutcome.TargetLayer;
			return true;
		}

		float dx = target.X - p.Position.X;
		float dz = target.Z - p.Position.Z;
		Vector3 next;
		bool arrived;
		switch (p.Spec.Motion)
		{
			case ProjectileMotion.Instant:
				next = target;
				arrived = true;
				break;
			case ProjectileMotion.Arcing:
				arrived = !AlongArc(p, target, dx, dz, p.Spec.Speed * dt, out next);
				break;
			default:
				arrived = !AlongLine(p.Position, target, p.Spec.Speed * dt, out next);
				break;
		}
		if (dx != 0f || dz != 0f)
		{
			p.Facing = MathF.Atan2(dx, dz);
		}

		float r = p.Spec.HitRadius;
		if (arrived || DistanceSquaredToSegment(target, p.Position, next) <= r * r)
		{
			// The path reached the target this step: snap onto it, so a fast projectile cannot tunnel. A step the
			// sink starts skips it, so it cannot hit twice.
			p.Position = target;
			p.Resolving = true;
			try
			{
				applied = p.Spec.Blast.IsArea
					? _area!.Apply(new AreaDamageRequest(p.Source, p.SourceTeam, new Vec2(target.X, target.Z), p.Spec.Damage,
						p.Spec.DamageType, p.Spec.Blast, target.Y)).Applied
					: _damage.Apply(new DamageRequest(p.Source, p.Target, p.Spec.Damage, p.Spec.DamageType, DamageSourceKind.Projectile));
			}
			finally
			{
				p.Resolving = false;
			}
			outcome = ProjectileOutcome.Hit;
			return true;
		}

		p.Position = next;
		if (p.Spec.Lifetime > 0f && p.Age >= p.Spec.Lifetime)
		{
			outcome = ProjectileOutcome.Timeout;
			return true;
		}
		outcome = default;
		return false;
	}

	// Travelling: a straight 3D step of length `step` towards the target. False when the step reaches it.
	private static bool AlongLine(Vector3 from, Vector3 target, float step, out Vector3 next)
	{
		var delta = target - from;
		float distance = delta.Length();
		if (!(step < distance))
		{
			next = target;
			return false;
		}
		next = from + delta * (step / distance);
		return true;
	}

	// Arcing: a ground-plane step of length `step` towards the target; the height is the launch height blended to
	// the target's height by ground progress, plus the authored parabola. False when the step lands on the target.
	private static bool AlongArc(Live p, Vector3 target, float dx, float dz, float step, out Vector3 next)
	{
		float distance = MathF.Sqrt(dx * dx + dz * dz);
		if (!(step < distance))
		{
			next = target;
			return false;
		}
		float t = step / distance;
		p.Travelled += step;
		float remaining = distance - step;
		float progress = p.Travelled / (p.Travelled + remaining);
		float y = p.Start.Y + (target.Y - p.Start.Y) * progress + p.Spec.ArcHeight * 4f * progress * (1f - progress);
		next = new Vector3(p.Position.X + dx * t, y, p.Position.Z + dz * t);
		return true;
	}

	// Squared 3D distance from `point` to the segment a..b.
	private static float DistanceSquaredToSegment(Vector3 point, Vector3 a, Vector3 b)
	{
		var ab = b - a;
		float length2 = ab.LengthSquared();
		float u = length2 > 0f ? Math.Clamp(Vector3.Dot(point - a, ab) / length2, 0f, 1f) : 0f;
		return Vector3.DistanceSquared(point, a + ab * u);
	}

	private void RebuildStates()
	{
		_states.Clear();
		foreach (var p in _live)
		{
			_states.Add(new ProjectileState(p.Id, p.Position, p.Previous, p.Facing, p.Source, p.Target));
		}
	}
}
