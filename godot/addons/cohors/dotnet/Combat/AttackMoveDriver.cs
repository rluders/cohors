namespace RTSFramework.Combat;

using System;
using System.Collections.Generic;
using RTSFramework.Core;
using RTSFramework.Movement;
using RTSFramework.Simulation;

/// <summary>One unit's acquisition result for a tick of <see cref="AttackMoveDriver.Step"/>: the host fires on <see cref="StanceAction.Attack"/>.</summary>
public readonly record struct AttackMoveDecision(EntityId Unit, UnitOrderMode Mode, StanceDecision Decision);

/// <summary>
/// Order-driven target acquisition for simulated units (#340): attack-move and hold position on top of
/// <see cref="TargetAcquisition"/>. Once per tick, after <see cref="SimulationWorld.Step"/> and after the host refreshed
/// the acquisition's target source and spatial index, <see cref="Step"/> reads each tracked unit's active order and
/// sets its <see cref="UnitStanceState.OrderMode"/> from it (AttackMove, Hold, or None for anything else), updates
/// acquisition, and turns the decisions of attack-moving units into world commands, submitted as one batch:
/// <list type="bullet">
/// <item><see cref="StanceAction.Attack"/>: <see cref="SimCommandKind.Engage"/> at the unit's position (stand and fire).</item>
/// <item><see cref="StanceAction.Chase"/>: Engage at the target, again when the target moves more than
/// <see cref="RepathDistance"/> from the last engage point.</item>
/// <item><see cref="StanceAction.Idle"/> while engaged: <see cref="SimCommandKind.Resume"/>, so the route goes on from
/// where the unit stands.</item>
/// </list>
/// The commands go through <see cref="SimulationWorld.SubmitCommands"/>, so the command log records them and a replay
/// repeats the engagements without running acquisition. Units are visited in packed <see cref="EntityId"/> order; no
/// clocks, no randomness. Damage is the host's: <see cref="Step"/> returns every decision, and an Attack decision names
/// the target in range. Units without an order keep their stance decisions, which this driver does not act on.
/// Not thread-safe; the simulation thread owns it.
/// </summary>
public sealed class AttackMoveDriver
{
	private sealed class Unit
	{
		public Unit(UnitStanceState state, AttackProfile profile)
		{
			State = state;
			Profile = profile;
		}

		public UnitStanceState State { get; }
		public AttackProfile Profile { get; set; }
		/// <summary>The active order the last Engage suspended (0: not engaged).</summary>
		public ulong EngagedOrder;
		public Vec2 EngagedAt;
	}

	/// <summary>Default distance a chased target moves before the chase is planned again, in world units.</summary>
	public const float DefaultRepathDistance = 1f;

	private readonly SimulationWorld _world;
	private readonly TargetAcquisition _acquisition;
	private readonly SortedDictionary<ulong, Unit> _units = new();
	private readonly List<OrderInfo> _orders = new();
	private readonly List<AttackMoveDecision> _decisions = new();
	private readonly List<SimCommand> _commands = new();

	public AttackMoveDriver(SimulationWorld world, TargetAcquisition acquisition)
	{
		_world = world ?? throw new ArgumentNullException(nameof(world));
		_acquisition = acquisition ?? throw new ArgumentNullException(nameof(acquisition));
	}

	/// <summary>A chased target that moved farther than this from the last engage point is engaged again.</summary>
	public float RepathDistance { get; set; } = DefaultRepathDistance;

	public int UnitCount => _units.Count;

	/// <summary>
	/// Tracks <paramref name="unit"/> with its weapon <paramref name="profile"/> and its acquisition state (a new
	/// aggressive one when null). Tracking it again replaces the profile and keeps the state unless one is given.
	/// Returns the state the driver uses.
	/// </summary>
	public UnitStanceState Track(EntityId unit, in AttackProfile profile, UnitStanceState? state = null)
	{
		if (state != null && state.Unit != unit)
		{
			throw new ArgumentException("the state belongs to another unit", nameof(state));
		}
		if (_units.TryGetValue(unit.Packed, out var known) && state == null)
		{
			known.Profile = profile;
			return known.State;
		}
		var tracked = new Unit(state ?? new UnitStanceState(unit), profile);
		_units[unit.Packed] = tracked;
		return tracked.State;
	}

	public bool Untrack(EntityId unit) => _units.Remove(unit.Packed);

	public UnitStanceState? GetState(EntityId unit) => _units.TryGetValue(unit.Packed, out var tracked) ? tracked.State : null;

	/// <summary>True while the unit's active attack-move is suspended by an engagement this driver submitted.</summary>
	public bool IsEngaged(EntityId unit) => _units.TryGetValue(unit.Packed, out var tracked) && tracked.EngagedOrder != 0;

	/// <summary>
	/// Advances every tracked live unit by one tick (see the class summary) and submits the engagement commands as one
	/// batch, applied by the next world step. Returns this tick's decisions, valid until the next call. A stale unit is
	/// skipped and keeps its state.
	/// </summary>
	public IReadOnlyList<AttackMoveDecision> Step()
	{
		_decisions.Clear();
		_commands.Clear();
		var tick = _world.Tick;
		foreach (var unit in _units.Values)
		{
			var id = unit.State.Unit;
			_orders.Clear();
			if (!_world.TryGetOrders(id, _orders) || !_world.TryGetPosition(id, out var ground) || !_world.TryGetTeam(id, out var team))
			{
				continue;
			}
			_world.TryGetHeight(id, out var height);
			var active = _orders.Count > 0 && _orders[0].State == OrderState.Active ? _orders[0] : default;
			unit.State.OrderMode = active.Kind switch
			{
				SimCommandKind.AttackMove => UnitOrderMode.AttackMove,
				SimCommandKind.Hold => UnitOrderMode.Hold,
				_ => UnitOrderMode.None,
			};
			if (unit.EngagedOrder != 0 && unit.EngagedOrder != active.OrderId)
			{
				unit.EngagedOrder = 0; // the engaged order ended or was replaced; the world dropped the engagement with it
			}
			var decision = _acquisition.Update(unit.State, new AttackerState(ground, height, team), unit.Profile, tick);
			_decisions.Add(new AttackMoveDecision(id, unit.State.OrderMode, decision));
			if (unit.State.OrderMode == UnitOrderMode.AttackMove)
			{
				Engage(unit, active.OrderId, ground, decision);
			}
		}
		if (_commands.Count > 0)
		{
			_world.SubmitCommands(_commands.ToArray());
		}
		return _decisions;
	}

	private void Engage(Unit unit, ulong order, Vec2 ground, in StanceDecision decision)
	{
		var id = unit.State.Unit;
		switch (decision.Action)
		{
			case StanceAction.Attack:
				// Stand where it is; already standing (engaged and not chasing farther) needs no new command.
				if (unit.EngagedOrder == 0 || (unit.EngagedAt - ground).Length > RepathDistance)
				{
					Submit(unit, order, SimCommand.Engage(new[] { id }, ground), ground);
				}
				break;
			case StanceAction.Chase:
				if (unit.EngagedOrder == 0 || (unit.EngagedAt - decision.MoveTo).Length > RepathDistance)
				{
					Submit(unit, order, SimCommand.Engage(new[] { id }, decision.MoveTo), decision.MoveTo);
				}
				break;
			default:
				if (unit.EngagedOrder != 0)
				{
					unit.EngagedOrder = 0;
					_commands.Add(SimCommand.Resume(new[] { id }));
				}
				break;
		}
	}

	private void Submit(Unit unit, ulong order, SimCommand command, Vec2 at)
	{
		unit.EngagedOrder = order;
		unit.EngagedAt = at;
		_commands.Add(command);
	}
}
