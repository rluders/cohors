namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using Godot;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Navigation.Grid;
using Cohors.Vision;

/// <summary>
/// Targeting adapter (M9-02): an <see cref="ITargetSource"/> that hides contained entities. A target inside a
/// container is not spatial (<see cref="ContainmentRegistry.IsSpatial"/>), so it resolves as missing
/// (<see cref="AttackFailure.TargetMissing"/>) and cannot be attacked or targeted by an ability until it exits.
/// Every other ID resolves through the wrapped source unchanged.
/// </summary>
public sealed class ContainmentTargetSource : ITargetSource
{
	private readonly ITargetSource _inner;
	private readonly ContainmentRegistry _containment;

	public ContainmentTargetSource(ITargetSource inner, ContainmentRegistry containment)
	{
		_inner = inner ?? throw new ArgumentNullException(nameof(inner));
		_containment = containment ?? throw new ArgumentNullException(nameof(containment));
	}

	public bool TryGetTarget(EntityId id, out TargetState state)
	{
		if (!_containment.IsSpatial(id))
		{
			state = default;
			return false;
		}
		return _inner.TryGetTarget(id, out state);
	}
}

/// <summary>
/// Vision adapter (M9-02): an <see cref="IVisionBackend"/> that keeps contained entities out of the wrapped
/// backend. A contained viewer reveals nothing and a contained target is never seen: viewers and targets that
/// are not spatial are dropped from <see cref="UpdateViewers"/> and <see cref="UpdateTargets"/>, and an entity
/// that entered a container after it was pushed is removed before the next <see cref="Compute"/> (teams that saw
/// it get an <c>EntityHidden</c>). After it exits, the next update pushes it again. The adapter only filters; the
/// host keeps pushing every entity as before.
/// </summary>
public sealed class ContainmentVisionBackend : IVisionBackend
{
	private readonly IVisionBackend _inner;
	private readonly ContainmentRegistry _containment;
	private readonly HashSet<EntityId> _viewers = new();
	private readonly HashSet<EntityId> _targets = new();
	private readonly List<EntityId> _gone = new();
	private VisionViewer[] _viewerBuffer = Array.Empty<VisionViewer>();
	private VisionTarget[] _targetBuffer = Array.Empty<VisionTarget>();

	public ContainmentVisionBackend(IVisionBackend inner, ContainmentRegistry containment)
	{
		_inner = inner ?? throw new ArgumentNullException(nameof(inner));
		_containment = containment ?? throw new ArgumentNullException(nameof(containment));
	}

	public int WidthCells => _inner.WidthCells;
	public int HeightCells => _inner.HeightCells;
	public int TeamCount => _inner.TeamCount;

	public void Configure(NavigationWorld world, int teamCount)
	{
		_viewers.Clear();
		_targets.Clear();
		_inner.Configure(world, teamCount);
	}

	public void SyncBlockers(NavigationWorld world) => _inner.SyncBlockers(world);

	/// <summary>Forwards the spatial viewers; returns how many the wrapped backend accepted (contained viewers are not).</summary>
	public int UpdateViewers(ReadOnlySpan<VisionViewer> viewers)
	{
		if (_viewerBuffer.Length < viewers.Length)
		{
			_viewerBuffer = new VisionViewer[viewers.Length];
		}
		var count = 0;
		foreach (var viewer in viewers)
		{
			if (_containment.IsSpatial(viewer.Id))
			{
				_viewerBuffer[count++] = viewer;
				_viewers.Add(viewer.Id);
			}
			else if (_viewers.Remove(viewer.Id))
			{
				_inner.RemoveViewer(viewer.Id);
			}
		}
		return _inner.UpdateViewers(_viewerBuffer.AsSpan(0, count));
	}

	public bool RemoveViewer(EntityId id)
	{
		_viewers.Remove(id);
		return _inner.RemoveViewer(id);
	}

	/// <summary>Forwards the spatial targets; returns how many the wrapped backend accepted (contained targets are not).</summary>
	public int UpdateTargets(ReadOnlySpan<VisionTarget> targets)
	{
		if (_targetBuffer.Length < targets.Length)
		{
			_targetBuffer = new VisionTarget[targets.Length];
		}
		var count = 0;
		foreach (var target in targets)
		{
			if (_containment.IsSpatial(target.Id))
			{
				_targetBuffer[count++] = target;
				_targets.Add(target.Id);
			}
			else if (_targets.Remove(target.Id))
			{
				_inner.RemoveTarget(target.Id);
			}
		}
		return _inner.UpdateTargets(_targetBuffer.AsSpan(0, count));
	}

	public bool RemoveTarget(EntityId id)
	{
		_targets.Remove(id);
		return _inner.RemoveTarget(id);
	}

	/// <summary>Removes the viewers and targets that entered a container since they were pushed, then computes.</summary>
	public VisionBatch Compute(ulong tick)
	{
		DropContained(_viewers, viewer: true);
		DropContained(_targets, viewer: false);
		return _inner.Compute(tick);
	}

	public bool IsVisible(ushort team, CellCoord cell) => _inner.IsVisible(team, cell);

	public bool IsExplored(ushort team, CellCoord cell) => _inner.IsExplored(team, cell);

	/// <summary>False for a contained entity, even before the next <see cref="Compute"/> removes it.</summary>
	public bool IsEntityVisible(ushort team, EntityId id) => _containment.IsSpatial(id) && _inner.IsEntityVisible(team, id);

	private void DropContained(HashSet<EntityId> pushed, bool viewer)
	{
		_gone.Clear();
		foreach (var id in pushed)
		{
			if (!_containment.IsSpatial(id))
			{
				_gone.Add(id);
			}
		}
		foreach (var id in _gone)
		{
			pushed.Remove(id);
			if (viewer)
			{
				_inner.RemoveViewer(id);
			}
			else
			{
				_inner.RemoveTarget(id);
			}
		}
	}
}

/// <summary>
/// Containment rules anchored at one point (M9-02 host adapters): occupants leave within <see cref="ExitRadius"/>
/// of the anchor, on a position the host accepts (<see cref="IsPassable"/>), and a forced ejection places them on
/// the anchor itself. Distances are straight-line in 3D; 2D hosts pass z = 0. The anchor is read from the host on
/// every check, so a moving container (a transport) unloads around where it is now. Game rules such as who may
/// enter stay host callbacks; the core knows nothing about transports or buildings.
/// </summary>
public abstract class AnchoredContainmentRules : IContainmentRules
{
	public int Capacity { get; init; }
	public abstract OccupantMode OccupantMode { get; init; }
	public ContainerDestroyedOutcome OnContainerDestroyed { get; init; } = ContainerDestroyedOutcome.Eject;

	/// <summary>Largest distance from the anchor at which an occupant may leave. Negative never allows an exit.</summary>
	public float ExitRadius { get; init; }

	/// <summary>Eligibility (ownership, faction, unit kind...); null accepts everyone.</summary>
	public Func<EntityId, EntityId, bool>? Acceptance { get; init; }

	/// <summary>Slots an occupant takes; null is one slot each.</summary>
	public Func<EntityId, EntityId, int>? Slots { get; init; }

	/// <summary>Host placement check (walkable, unoccupied...); null accepts every position.</summary>
	public Func<Vector3, bool>? IsPassable { get; init; }

	/// <summary>The anchor of a container, or null when the host cannot place it (no exit is valid then).</summary>
	protected abstract Vector3? AnchorOf(EntityId container);

	public bool Accepts(EntityId container, EntityId occupant) => Acceptance == null || Acceptance(container, occupant);

	public int SlotsFor(EntityId container, EntityId occupant) => Slots == null ? 1 : Slots(container, occupant);

	public bool ValidateExit(EntityId container, EntityId occupant, Vector3 position)
	{
		var anchor = AnchorOf(container);
		if (!anchor.HasValue || ExitRadius < 0f || !float.IsFinite(position.X) || !float.IsFinite(position.Y) || !float.IsFinite(position.Z))
		{
			return false;
		}
		return anchor.Value.DistanceSquaredTo(position) <= ExitRadius * ExitRadius && (IsPassable == null || IsPassable(position));
	}

	public Vector3? EjectPosition(EntityId container, EntityId occupant) => AnchorOf(container);
}

/// <summary>
/// Transport adapter (M9-02): cargo is <see cref="OccupantMode.Suspended"/> by default (the host skips it in its
/// systems) and unloads within <see cref="AnchoredContainmentRules.ExitRadius"/> of the transport's current
/// position, read through <see cref="Position"/>.
/// </summary>
public sealed class TransportRules : AnchoredContainmentRules
{
	public override OccupantMode OccupantMode { get; init; } = OccupantMode.Suspended;

	/// <summary>The transport's current position, or null when it has none (an unload then fails).</summary>
	public required Func<EntityId, Vector3?> Position { get; init; }

	protected override Vector3? AnchorOf(EntityId container) => Position(container);
}

/// <summary>
/// Building (garrison) adapter (M9-02): garrisoned units stay <see cref="OccupantMode.Active"/> by default (they
/// keep being simulated, for example to fire from inside) and leave within
/// <see cref="AnchoredContainmentRules.ExitRadius"/> of the building's exit point, read through <see cref="ExitPoint"/>.
/// </summary>
public sealed class GarrisonRules : AnchoredContainmentRules
{
	public override OccupantMode OccupantMode { get; init; } = OccupantMode.Active;

	/// <summary>The building's exit point (a door), or null when it has none (an exit then fails).</summary>
	public required Func<EntityId, Vector3?> ExitPoint { get; init; }

	protected override Vector3? AnchorOf(EntityId container) => ExitPoint(container);
}
