namespace RTSFramework.Simulation;

using System;
using System.Collections.Generic;
using System.Diagnostics;
using RTSFramework.Core;
using RTSFramework.Movement;
using RTSFramework.Navigation.Grid;
using RTSFramework.Spatial;

/// <summary>
/// The simulation facade (C-12, M4-01): creates units, accepts batched commands, advances one fixed
/// tick per <see cref="Step"/>, and exposes a snapshot. It is plain C#: no Godot types, no SceneTree
/// or Node, no clock. The time step is <see cref="StepSeconds"/> every time; the host owns frame time
/// (<see cref="FixedStepAccumulator"/>, <c>SimulationDriver</c>). Services (navigation) are injected
/// through <see cref="SimulationConfig"/>.
///
/// Pipeline of one step, in order, each stage timed in <see cref="LastTimings"/>:
/// <list type="number">
/// <item>Commands: the batches submitted since the previous step are applied, in submission order.</item>
/// <item>Navigation intent: each new move order becomes a path (C-07 grid pathfinder when navigation
/// is injected, a straight line otherwise). Orders of one step are searched as one batch by the injected path kernel
/// (the C++ pathfinder of M2-09) when there is one, else one by one by the C# <see cref="GridPathfinder"/>.</item>
/// <item>Steering: path cursor per unit, neighbours from the spatial index (one batch query, no all-pairs
/// loop), then desired velocity per unit by the C++ kernels (M3-05) when loaded, else the C#
/// <see cref="SteeringPipeline"/> (C-09).</item>
/// <item>Movement: integration of velocity and position (<see cref="MovementIntegrator"/>), then the height
/// (#350): ground and water units take the navigation grid's elevation under them (0 without a grid or off it),
/// air units keep the constant altitude of their <see cref="SimUnitProfile"/>.</item>
/// <item>Post-step: arrival clean-up and the tick counter.</item>
/// </list>
/// Commands submitted during a step (or between steps) wait for the next step, so a batch is visible
/// at the start of the next step and never mid-step: at most one tick of latency. Units are processed in
/// creation order, which keeps results stable. Storage is the simplest that fits (arrays); M4-02 replaces it with SoA storage. Combat and vision stages plug in later.
/// </summary>
public sealed class SimulationWorld
{
	private struct Unit
	{
		public uint Generation;
		public Vec2 Position;
		public Vec2 Velocity;
		public Vec2 Facing;
		public Vec2[]? Path;
		public int Cursor;
		public bool HasIntent;
		public Vec2 IntentTarget;
		/// <summary>The unit's persistent orders (M8-02); null until it receives its first order.</summary>
		public OrderQueue? Orders;
		/// <summary>The active order's path search found no route; the order fails at the end of the step.</summary>
		public bool PathFailed;
		/// <summary>The active AttackMove is suspended by an Engage (#340): the unit walks to the engage point and the order does not end.</summary>
		public bool Engaged;
		/// <summary>The owner: a team id, or -1 for neutral (M9-03). Not part of the state hash; no stage reads it.</summary>
		public int Team;
		/// <summary>How the unit keeps its height (#350); fixed at creation.</summary>
		public SimUnitProfile Profile;
		/// <summary>Elevation above the simulation plane (3D y), after the last movement stage.</summary>
		public float Height;
	}

	private readonly SimulationConfig _config;
	private readonly GridPathfinder _pathfinder = new();
	private readonly SpatialHash _spatial;
	private long[] _spatialIds = new long[16];
	private float[] _spatialXs = new float[16];
	private float[] _spatialYs = new float[16];
	private readonly long[] _queryBuffer;
	private long[] _rectBuffer = new long[16];
	private List<SimCommand> _pending = new();
	private List<SimCommand> _applying = new();
	private Unit[] _units = new Unit[16];
	private EntityId[] _ids = new EntityId[16];
	private Vec2[] _positions = new Vec2[16];
	private Vec2[] _velocities = new Vec2[16];
	private float[] _heights = new float[16];
	private Vec2[] _desired = new Vec2[16];
	private SteeringNeighbor[] _neighbors = new SteeringNeighbor[64];
	private readonly ISteeringKernel? _steeringKernel;
	private readonly IPathKernel? _pathKernel;
	private long[] _steerIds = new long[16];
	private Vec2[] _steerPositions = new Vec2[16];
	private Vec2[] _steerVelocities = new Vec2[16];
	private Vec2[] _steerTargets = new Vec2[16];
	private byte[] _steerModes = new byte[16];
	private int[] _steerIndices = new int[16];
	private readonly StageTimings _lastTimings = new();
	private readonly StageTimings _totalTimings = new();
	private bool _stepping;
	private readonly SimRandom _random;
	private ulong _nextOrderId = 1;
	private ulong _commandSequence;
	private readonly Queue<OrderEvent> _orderEvents = new();

	public SimulationWorld(SimulationConfig? config = null)
	{
		_config = config ?? new SimulationConfig();
		var errors = _config.Steering.Validate();
		if (errors.Count > 0)
		{
			throw new ArgumentException("invalid steering configuration: " + string.Join("; ", errors), nameof(config));
		}
		if (!(_config.TickRate > 0.0) || !double.IsFinite(_config.TickRate))
		{
			throw new ArgumentException("tick rate must be a positive finite number", nameof(config));
		}
		StepSeconds = 1.0 / _config.TickRate;
		_random = new SimRandom(_config.Seed);
		if (!(_config.SpatialCellSize > 0f) || !float.IsFinite(_config.SpatialCellSize))
		{
			throw new ArgumentException("spatial cell size must be a positive finite number", nameof(config));
		}
		if (_config.MaxQueryResults < 1)
		{
			throw new ArgumentException("max query results must be at least 1", nameof(config));
		}
		_spatial = new SpatialHash(_config.SpatialCellSize, _config.MaxQueryResults);
		_queryBuffer = new long[_config.MaxQueryResults];
		if (_config.MaxBufferedOrderEvents < 1)
		{
			throw new ArgumentException("max buffered order events must be at least 1", nameof(config));
		}
		_firstIndex = _config.FirstIndex;
		_steeringKernel = _config.SteeringKernel;
		_pathKernel = _config.Navigation == null ? null : _config.PathKernel;
	}

	/// <summary>True when desired velocities come from an injected kernel (the C++ steering of M3-05) instead of the C# pipeline.</summary>
	public bool UsesSteeringKernel => _steeringKernel != null;

	/// <summary>True when move orders are searched by an injected kernel (the C++ pathfinder of M2-09) instead of the C# one.</summary>
	public bool UsesPathKernel => _pathKernel != null;

	/// <summary>
	/// Optional command log (M4-07). When set, every <see cref="SubmitCommands"/> batch is recorded with
	/// the tick it was submitted at, keeping batch boundaries. Not a snapshot of units: creation is replayed
	/// by the caller (see <see cref="SimulationReplay"/>).
	/// </summary>
	public CommandLog? Log { get; set; }

	/// <summary>
	/// The world-owned RNG. Simulation code draws from here only, in a fixed order (command order, unit
	/// index order); never from a global random function. Callers must not draw from it outside the simulation: an unlogged
	/// draw shifts later Wander targets and replay cannot reproduce it.
	/// </summary>
	public SimRandom Random => _random;

	/// <summary>A hash of position, height, facing and live ids at this tick (see <see cref="StateHasher"/>).</summary>
	public ulong ComputeStateHash()
	{
		var hasher = new StateHasher();
		hasher.Add(Tick);
		hasher.Add((uint)UnitCount);
		for (var i = 0; i < UnitCount; i++)
		{
			hasher.Add(_ids[i].Packed);
			hasher.Add(_units[i].Position);
			hasher.Add(_units[i].Height);
			hasher.Add(_units[i].Facing);
		}
		return hasher.Value;
	}

	private readonly uint _firstIndex;

	/// <summary>
	/// The read side of the world's spatial index (C-10): every unit at its position after the last step.
	/// Rebuilt once per step, in one batch. Never mutate it from outside the world.
	/// </summary>
	public ISpatialIndex SpatialIndex => _spatial;

	/// <summary>The fixed time step of every <see cref="Step"/>, in seconds.</summary>
	public double StepSeconds { get; }

	/// <summary>Steps completed so far.</summary>
	public ulong Tick { get; private set; }

	public int UnitCount { get; private set; }

	/// <summary>Recipients rejected so far: an unknown or stale unit (counted per recipient), or an invalid order.</summary>
	public long RejectedCommands { get; private set; }

	/// <summary>Move orders that found no path (blocked or unreachable target, or over the search budget).</summary>
	public long UnroutableCommands { get; private set; }

	/// <summary>Order events dropped because <see cref="SimulationConfig.MaxBufferedOrderEvents"/> were waiting undrained.</summary>
	public long DroppedOrderEvents { get; private set; }

	/// <summary>
	/// Moves the order lifecycle events recorded since the last call into <paramref name="into"/> (appended, in
	/// the order they happened) and clears the buffer. Events carry the tick of the step that produced them.
	/// </summary>
	public int DrainOrderEvents(List<OrderEvent> into)
	{
		var count = _orderEvents.Count;
		into.AddRange(_orderEvents);
		_orderEvents.Clear();
		return count;
	}

	/// <summary>
	/// The unit's orders as of the last step boundary or command stage: the active one first, then the pending
	/// ones in execution order. Appends to <paramref name="into"/>; false for an unknown or stale ID. A unit with
	/// no orders is live and yields none.
	/// </summary>
	public bool TryGetOrders(EntityId id, List<OrderInfo> into)
	{
		if (!TrySlot(id, out var slot))
		{
			return false;
		}
		if (_units[slot].Orders is { } queue)
		{
			if (queue.HasActive)
			{
				into.Add(Describe(queue.Active, OrderState.Active));
			}
			for (var i = 0; i < queue.PendingCount; i++)
			{
				into.Add(Describe(queue.PendingAt(i), OrderState.Queued));
			}
		}
		return true;
	}

	private static OrderInfo Describe(Order order, OrderState state) =>
		new(order.Id, order.Sequence, order.Kind, state, order.Target, order.Radius);

	/// <summary>Per-stage time of the last step.</summary>
	public StageTimings LastTimings => _lastTimings;

	/// <summary>Per-stage time summed over every step.</summary>
	public StageTimings TotalTimings => _totalTimings;

	/// <summary>Creates one ground unit per position, standing still. Not allowed during a step.</summary>
	public EntityId[] CreateUnits(ReadOnlySpan<Vec2> positions) => CreateUnits(positions, ReadOnlySpan<SimUnitProfile>.Empty);

	/// <summary>
	/// Creates one unit per position, standing still, with the height profile of the same index (#350); an empty
	/// <paramref name="profiles"/> makes every unit ground. A ground or water unit starts at the surface height under
	/// it, an air unit at its altitude. The batch is rejected whole when the sizes differ or a profile is invalid.
	/// Not allowed during a step.
	/// </summary>
	public EntityId[] CreateUnits(ReadOnlySpan<Vec2> positions, ReadOnlySpan<SimUnitProfile> profiles)
	{
		if (_stepping)
		{
			throw new InvalidOperationException("units cannot be created during a step");
		}
		if (profiles.Length != 0 && profiles.Length != positions.Length)
		{
			throw new ArgumentException("profiles must be empty or hold one entry per position", nameof(profiles));
		}
		foreach (var profile in profiles)
		{
			if (!profile.IsValid)
			{
				throw new ArgumentException($"invalid unit profile {profile}", nameof(profiles));
			}
		}
		// The last usable index is EntityId.MaxIndex (InvalidIndex is reserved): reject the whole batch up front.
		if ((ulong)_firstIndex + (ulong)UnitCount + (ulong)positions.Length - 1UL > EntityId.MaxIndex && positions.Length > 0)
		{
			throw new InvalidOperationException("the entity ID range is exhausted");
		}
		var created = new EntityId[positions.Length];
		Reserve(UnitCount + positions.Length);
		for (var i = 0; i < positions.Length; i++)
		{
			var index = UnitCount++;
			var profile = profiles.Length == 0 ? SimUnitProfile.Ground : profiles[i];
			var height = HeightAt(profile, positions[i]);
			_units[index] = new Unit
			{
				Generation = EntityId.FirstGeneration, Position = positions[i], Facing = new Vec2(1f, 0f),
				Profile = profile, Height = height,
			};
			created[i] = new EntityId(_firstIndex + (uint)index, EntityId.FirstGeneration);
			_ids[index] = created[i];
			_positions[index] = positions[i];
			_velocities[index] = Vec2.Zero;
			_heights[index] = height;
		}
		SyncSpatial(UnitCount - positions.Length);
		return created;
	}

	/// <summary>Queues a batch; it is applied by the next step's command stage. Call it from the simulation thread, between steps (not from inside a step or another thread): the log records the current tick, which is the step that applies the batch.</summary>
	public void SubmitCommands(ReadOnlySpan<SimCommand> commands)
	{
		Log?.Record(Tick, commands);
		foreach (var command in commands)
		{
			_pending.Add(command);
		}
	}

	/// <summary>Advances the world by exactly one fixed step.</summary>
	public void Step()
	{
		if (_stepping)
		{
			throw new InvalidOperationException("Step is not re-entrant");
		}
		_stepping = true;
		try
		{
			var dt = (float)StepSeconds;
			Run(SimStage.Commands, ApplyCommands);
			Run(SimStage.NavigationIntent, PlanPaths);
			Run(SimStage.Steering, Steer);
			Run(SimStage.Movement, () => Integrate(dt));
			Run(SimStage.PostStep, PostStep);
			_totalTimings.Add(_lastTimings);
		}
		finally
		{
			_stepping = false;
		}
	}

	/// <summary>A temporary view of the current state; see <see cref="SimulationSnapshot"/>.</summary>
	public SimulationSnapshot GetSnapshot() => new(Tick, UnitCount, _ids, _positions, _velocities, _heights);

	/// <summary>The current position of a unit, or false for an unknown or stale id.</summary>
	public bool TryGetPosition(EntityId id, out Vec2 position)
	{
		if (TrySlot(id, out var slot))
		{
			position = _units[slot].Position;
			return true;
		}
		position = Vec2.Zero;
		return false;
	}

	/// <summary>The current height of a unit (elevation above the plane, 3D y), or false for an unknown or stale id.</summary>
	public bool TryGetHeight(EntityId id, out float height)
	{
		if (TrySlot(id, out var slot))
		{
			height = _units[slot].Height;
			return true;
		}
		height = 0f;
		return false;
	}

	private void Run(SimStage stage, Action body)
	{
		var start = Stopwatch.GetTimestamp();
		body();
		_lastTimings.Set(stage, Stopwatch.GetTimestamp() - start);
	}

	/// <summary>The owner of a unit (a team id, or -1 for neutral), or false for an unknown or stale id. New units belong to team 0.</summary>
	public bool TryGetTeam(EntityId id, out int team)
	{
		if (TrySlot(id, out var slot))
		{
			team = _units[slot].Team;
			return true;
		}
		team = 0;
		return false;
	}

	/// <summary>
	/// Changes a unit's owner (M9-03; the OwnershipService calls it at a tick boundary). Returns false for an
	/// unknown or stale id, a value below -1, and while a step runs, so no stage sees two owners in one step.
	/// </summary>
	public bool SetTeam(EntityId id, int team)
	{
		if (_stepping || team < -1 || !TrySlot(id, out var slot))
		{
			return false;
		}
		_units[slot].Team = team;
		return true;
	}

	/// <summary>True when <paramref name="id"/> names a live unit of this world (the world's read view for validation).</summary>
	public bool Contains(EntityId id) => TrySlot(id, out _);

	private bool TrySlot(EntityId id, out int slot)
	{
		slot = 0;
		if (!id.IsValid || id.Index < _firstIndex)
		{
			return false;
		}
		var offset = id.Index - _firstIndex;
		if (offset >= (uint)UnitCount || _units[offset].Generation != id.Generation)
		{
			return false;
		}
		slot = (int)offset;
		return true;
	}

	/// <summary>
	/// The live units inside the closed rectangle, from the spatial index, in the index's distance order
	/// from the rectangle centre (deterministic). Returns false when the rectangle holds more units than
	/// <see cref="MaxQueryResults"/> allows; <paramref name="found"/> then holds the nearest ones.
	/// </summary>
	public bool QueryRect(Vec2 min, Vec2 max, List<EntityId> found, out int total)
	{
		found.Clear();
		total = 0;
		if (!(min.X <= max.X && min.Y <= max.Y) || !float.IsFinite(min.X + min.Y + max.X + max.Y))
		{
			return true;
		}
		var cx = (min.X + max.X) * 0.5f;
		var cy = (min.Y + max.Y) * 0.5f;
		var hx = (max.X - min.X) * 0.5f;
		var hy = (max.Y - min.Y) * 0.5f;
		// A circle that covers the rectangle, then an exact rectangle test on each candidate.
		var radius = MathF.Sqrt(hx * hx + hy * hy) * 1.0001f + 1e-3f;
		// The cap applies to the rectangle's own members, not to the covering circle's candidates: lift the
		// index cap for this one query, filter, then truncate the nearest-first matches.
		var all = Math.Max(UnitCount, 1);
		if (_rectBuffer.Length < all)
		{
			_rectBuffer = new long[Math.Max(all, _rectBuffer.Length * 2)];
		}
		var indexCap = _spatial.MaxResults;
		_spatial.MaxResults = all;
		int written;
		try
		{
			_spatial.QueryRadius(cx, cy, radius, 0, _rectBuffer, out written);
		}
		finally
		{
			_spatial.MaxResults = indexCap;
		}
		var matches = 0;
		for (var i = 0; i < written; i++)
		{
			var id = EntityId.FromGodot(_rectBuffer[i]);
			if (!TrySlot(id, out var slot))
			{
				continue;
			}
			var p = _units[slot].Position;
			if (p.X >= min.X && p.X <= max.X && p.Y >= min.Y && p.Y <= max.Y)
			{
				matches++;
				if (found.Count < indexCap)
				{
					found.Add(id);
				}
			}
		}
		total = matches;
		return matches <= indexCap;
	}

	/// <summary>Result cap of a spatial query: the world can hold no more units than this in one selection query.</summary>
	public int MaxQueryResults => _spatial.MaxResults;

	/// <summary>
	/// The live units within <paramref name="radius"/> of a point, nearest first, at most <paramref name="max"/>.
	/// </summary>
	public int QueryCircle(Vec2 center, float radius, int max, List<EntityId> found)
	{
		found.Clear();
		if (!float.IsFinite(center.X + center.Y + radius) || radius < 0f)
		{
			return 0;
		}
		var candidates = _spatial.QueryRadius(center.X, center.Y, radius, 0, _queryBuffer, out var written);
		for (var i = 0; i < written && found.Count < max; i++)
		{
			var id = EntityId.FromGodot(_queryBuffer[i]);
			if (TrySlot(id, out _))
			{
				found.Add(id);
			}
		}
		return candidates;
	}

	private void SyncSpatial(int start)
	{
		var count = UnitCount - start;
		if (count <= 0)
		{
			return;
		}
		if (_spatialIds.Length < count)
		{
			var size = Math.Max(count, _spatialIds.Length * 2);
			_spatialIds = new long[size];
			_spatialXs = new float[size];
			_spatialYs = new float[size];
		}
		for (var i = 0; i < count; i++)
		{
			_spatialIds[i] = _ids[start + i].ToGodot();
			_spatialXs[i] = _units[start + i].Position.X;
			_spatialYs[i] = _units[start + i].Position.Y;
		}
		_spatial.SetPositions(_spatialIds.AsSpan(0, count), _spatialXs.AsSpan(0, count), _spatialYs.AsSpan(0, count));
	}

	private void ApplyCommands()
	{
		(_applying, _pending) = (_pending, _applying);
		_pending.Clear();
		foreach (var command in _applying)
		{
			var sequence = _commandSequence++;
			var recipients = command.Recipients ?? Array.Empty<EntityId>();
			var finiteTarget = float.IsFinite(command.Target.X) && float.IsFinite(command.Target.Y);
			var validPolicy = command.Policy <= OrderPolicy.Interrupt;
			var valid = command.Kind switch
			{
				SimCommandKind.Move => finiteTarget && validPolicy,
				SimCommandKind.Wander => finiteTarget && validPolicy && float.IsFinite(command.Radius) && command.Radius >= 0f,
				SimCommandKind.AttackMove => finiteTarget && validPolicy,
				SimCommandKind.Hold => validPolicy,
				SimCommandKind.Engage => finiteTarget,
				SimCommandKind.Stop or SimCommandKind.Resume => true,
				_ => false,
			};
			if (!valid)
			{
				RejectedCommands += Math.Max(recipients.Length, 1);
				foreach (var recipient in recipients)
				{
					Emit(OrderEventKind.Rejected, recipient, 0, sequence, command.Kind, OrderReasons.InvalidOrder);
				}
				continue;
			}
			foreach (var recipient in recipients)
			{
				// Each recipient stands alone: a stale ID is counted and skipped, the others still apply.
				if (!TrySlot(recipient, out var slot))
				{
					RejectedCommands++;
					Emit(OrderEventKind.Rejected, recipient, 0, sequence, command.Kind, OrderReasons.StaleRecipient);
					continue;
				}
				ref var unit = ref _units[slot];
				switch (command.Kind)
				{
					case SimCommandKind.Stop:
						CancelActive(ref unit, recipient, OrderReasons.Stopped);
						CancelPending(ref unit, recipient, OrderReasons.Stopped);
						Halt(ref unit);
						break;
					case SimCommandKind.Engage:
						if (unit.Orders is not { HasActive: true } engaged || engaged.Active.Kind != SimCommandKind.AttackMove)
						{
							RejectedCommands++;
							Emit(OrderEventKind.Rejected, recipient, 0, sequence, command.Kind, OrderReasons.NotAttackMoving);
							break;
						}
						unit.Engaged = true;
						unit.PathFailed = false;
						unit.HasIntent = true;
						unit.IntentTarget = command.Target;
						break;
					case SimCommandKind.Resume:
						if (unit.Engaged && unit.Orders is { HasActive: true } resumed)
						{
							// The route goes on from where the engagement left the unit, not from where it left the route.
							unit.Engaged = false;
							unit.PathFailed = false;
							unit.HasIntent = true;
							unit.IntentTarget = resumed.Active.Target;
						}
						break;
					default:
						ApplyOrder(ref unit, recipient, command, sequence);
						break;
				}
			}
		}
		_applying.Clear();
	}

	/// <summary>Queue transitions of one Move, Wander, AttackMove or Hold for one live unit, by policy (see <see cref="OrderPolicy"/>).</summary>
	private void ApplyOrder(ref Unit unit, EntityId id, SimCommand command, ulong sequence)
	{
		var queue = unit.Orders ??= new OrderQueue();
		if (command.Policy == OrderPolicy.Append && queue.HasActive)
		{
			var pending = new Order(_nextOrderId, sequence, command.Kind, command.Target, command.Radius);
			if (!queue.TryEnqueue(pending, _config.MaxQueuedOrders))
			{
				RejectedCommands++;
				Emit(OrderEventKind.Rejected, id, 0, sequence, command.Kind, OrderReasons.QueueFull);
				return;
			}
			_nextOrderId++;
			Emit(OrderEventKind.Queued, id, pending.Id, sequence, command.Kind, OrderReasons.None);
			return;
		}
		if (command.Policy == OrderPolicy.Replace)
		{
			CancelActive(ref unit, id, OrderReasons.Replaced);
			CancelPending(ref unit, id, OrderReasons.Replaced);
		}
		else if (command.Policy == OrderPolicy.Interrupt)
		{
			CancelActive(ref unit, id, OrderReasons.Interrupted);
		}
		Start(ref unit, id, new Order(_nextOrderId++, sequence, command.Kind, command.Target, command.Radius));
	}

	/// <summary>
	/// Makes <paramref name="order"/> the unit's active order and hands it to the movement executor: the
	/// order becomes a path intent that the next navigation stage plans. A Wander draws its point here, at
	/// activation, from the world RNG, so the draw order follows command and queue order.
	/// </summary>
	private void Start(ref Unit unit, EntityId id, Order order)
	{
		unit.Orders!.Activate(order);
		unit.Engaged = false;
		if (order.Kind == SimCommandKind.Hold)
		{
			// Hold has no movement: the unit decelerates where it stands and the order stays active.
			Halt(ref unit);
		}
		else
		{
			unit.PathFailed = false;
			unit.HasIntent = true;
			unit.IntentTarget = order.Kind == SimCommandKind.Wander ? order.Target + _random.NextInDisc(order.Radius) : order.Target;
		}
		Emit(OrderEventKind.Started, id, order.Id, order.Sequence, order.Kind, OrderReasons.None);
	}

	// Drops the unit's movement: no intent, no path; it decelerates in the steering stage.
	private static void Halt(ref Unit unit)
	{
		unit.Engaged = false;
		unit.HasIntent = false;
		unit.PathFailed = false;
		unit.Path = null;
		unit.Cursor = 0;
	}

	private void CancelActive(ref Unit unit, EntityId id, string reason)
	{
		if (unit.Orders is { HasActive: true } queue)
		{
			Emit(OrderEventKind.Cancelled, id, queue.Active.Id, queue.Active.Sequence, queue.Active.Kind, reason);
			queue.ClearActive();
		}
		unit.Engaged = false;
	}

	private void CancelPending(ref Unit unit, EntityId id, string reason)
	{
		if (unit.Orders is not { } queue)
		{
			return;
		}
		while (queue.TryDequeue(out var order))
		{
			Emit(OrderEventKind.Cancelled, id, order.Id, order.Sequence, order.Kind, reason);
		}
	}

	/// <summary>
	/// Ends the active order of unit <paramref name="index"/> and advances its queue: the next pending order
	/// starts (taking effect in the next step's navigation stage), unless a failure under
	/// <see cref="OrderFailurePolicy.StopQueue"/> cancels the rest.
	/// </summary>
	private void FinishActive(int index, OrderEventKind outcome, string reason)
	{
		ref var unit = ref _units[index];
		var queue = unit.Orders!;
		var id = _ids[index];
		var order = queue.Active;
		Emit(outcome, id, order.Id, order.Sequence, order.Kind, reason);
		queue.ClearActive();
		unit.PathFailed = false;
		if (outcome == OrderEventKind.Failed && _config.OrderFailure == OrderFailurePolicy.StopQueue)
		{
			CancelPending(ref unit, id, OrderReasons.QueueStopped);
			return;
		}
		if (queue.TryDequeue(out var next))
		{
			Start(ref unit, id, next);
		}
	}

	private void Emit(OrderEventKind kind, EntityId entity, ulong orderId, ulong sequence, SimCommandKind command, string reason)
	{
		if (_orderEvents.Count >= _config.MaxBufferedOrderEvents)
		{
			// Keep the latest: a game that never drains must not lose every current event.
			_orderEvents.Dequeue();
			DroppedOrderEvents++;
		}
		_orderEvents.Enqueue(new OrderEvent(Tick, kind, entity, orderId, sequence, command, reason));
	}

	private void PlanPaths()
	{
		var nav = _config.Navigation;
		if (nav != null && _pathKernel != null)
		{
			PlanPathsBatched(nav, _pathKernel);
			return;
		}
		for (var i = 0; i < UnitCount; i++)
		{
			ref var unit = ref _units[i];
			if (!unit.HasIntent)
			{
				continue;
			}
			unit.HasIntent = false;
			SetPath(ref unit, FindPath(unit.Position, unit.IntentTarget));
		}
	}

	/// <summary>All of the step's move orders as one kernel batch; results are applied in unit order.</summary>
	private void PlanPathsBatched(NavigationWorld nav, IPathKernel kernel)
	{
		var queries = new List<(CellCoord Start, CellCoord Goal)>();
		var slots = new List<int>();
		for (var i = 0; i < UnitCount; i++)
		{
			if (_units[i].HasIntent)
			{
				queries.Add((nav.WorldToCell(_units[i].Position.X, _units[i].Position.Y),
					nav.WorldToCell(_units[i].IntentTarget.X, _units[i].IntentTarget.Y)));
				slots.Add(i);
			}
		}
		if (queries.Count == 0)
		{
			return;
		}
		var results = kernel.FindMany(nav, System.Runtime.InteropServices.CollectionsMarshal.AsSpan(queries), _config.PathBudget);
		for (var k = 0; k < slots.Count; k++)
		{
			ref var unit = ref _units[slots[k]];
			unit.HasIntent = false;
			SetPath(ref unit, results[k].Found ? ToWorldPath(nav, results[k], unit.IntentTarget) : null);
		}
	}

	private void SetPath(ref Unit unit, Vec2[]? path)
	{
		unit.Path = path;
		unit.PathFailed = path == null;
		if (path == null)
		{
			UnroutableCommands++;
		}
		unit.Cursor = 0;
	}

	private Vec2[]? FindPath(Vec2 from, Vec2 to)
	{
		var nav = _config.Navigation;
		if (nav == null)
		{
			return new[] { to };
		}
		var result = _pathfinder.Find(nav, nav.WorldToCell(from.X, from.Y), nav.WorldToCell(to.X, to.Y),
			GridSearchAlgorithm.AStar, DiagonalPolicy.NoCornerCutting, _config.PathBudget);
		return result.Found ? ToWorldPath(nav, result, to) : null;
	}

	private static Vec2[] ToWorldPath(NavigationWorld nav, GridPathResult result, Vec2 to)
	{
		var cells = result.Cells;
		var skip = cells.Length > 1 ? 1 : 0;
		var path = new Vec2[cells.Length - skip];
		for (var i = skip; i < cells.Length; i++)
		{
			var (x, y) = nav.CellToWorld(cells[i]);
			path[i - skip] = new Vec2(x, y);
		}
		path[^1] = to;
		return path;
	}

	private void Steer()
	{
		var config = _config.Steering;
		var count = UnitCount;
		EnsureSteerBuffers(count);
		for (var i = 0; i < count; i++)
		{
			ref var unit = ref _units[i];
			var target = Vec2.Zero;
			var mode = TargetMode.None;
			if (unit.Path is { } path)
			{
				unit.Cursor = PathCursor.Advance(path, unit.Cursor, unit.Position, config.WaypointTolerance);
				mode = PathCursor.ModeAt(path.Length, unit.Cursor);
				target = path[unit.Cursor];
			}
			_steerTargets[i] = target;
			_steerModes[i] = (byte)mode;
		}
		var rows = config.SeparationWeight > 0f && count > 1 ? QueryNeighborRows(config.SeparationRadius) : null;
		if (_steeringKernel != null)
		{
			SteerWithKernel(_steeringKernel, rows);
			return;
		}
		for (var i = 0; i < count; i++)
		{
			ref var unit = ref _units[i];
			var found = 0;
			if (rows != null)
			{
				var row = rows.For(i);
				if (_neighbors.Length < row.Length)
				{
					Array.Resize(ref _neighbors, Math.Max(row.Length, _neighbors.Length * 2));
				}
				foreach (var id in row)
				{
					var j = SlotOf(id);
					_neighbors[found++] = new SteeringNeighbor(_units[j].Position, j);
				}
			}
			_desired[i] = SteeringPipeline.DesiredVelocity(unit.Position, unit.Velocity, i,
				_steerTargets[i], (TargetMode)_steerModes[i],
				_neighbors.AsSpan(0, found), ReadOnlySpan<SteeringObstacle>.Empty, config);
		}
	}

	private int SlotOf(long packedId) => (int)(EntityId.FromGodot(packedId).Index - _firstIndex);

	/// <summary>
	/// Every unit's neighbours within the separation radius, from the world's spatial index in one batch
	/// (self excluded, nearest first). The index cap is lifted for the call so a dense crowd is never truncated.
	/// </summary>
	private SpatialBatchResult QueryNeighborRows(float radius)
	{
		var count = UnitCount;
		for (var i = 0; i < count; i++)
		{
			_steerIds[i] = _ids[i].ToGodot();
		}
		var indexCap = _spatial.MaxResults;
		_spatial.MaxResults = Math.Max(count, indexCap);
		try
		{
			return _spatial.QueryNeighbors(_steerIds.AsSpan(0, count), radius);
		}
		finally
		{
			_spatial.MaxResults = indexCap;
		}
	}

	private void SteerWithKernel(ISteeringKernel kernel, SpatialBatchResult? rows)
	{
		var count = UnitCount;
		for (var i = 0; i < count; i++)
		{
			_steerPositions[i] = _units[i].Position;
			_steerVelocities[i] = _units[i].Velocity;
		}
		var offsets = rows?.Offsets ?? new int[count + 1];
		var total = rows?.Ids.Length ?? 0;
		if (_steerIndices.Length < total)
		{
			_steerIndices = new int[Math.Max(total, _steerIndices.Length * 2)];
		}
		for (var k = 0; k < total; k++)
		{
			_steerIndices[k] = SlotOf(rows!.Ids[k]);
		}
		kernel.Compute(_steerPositions.AsSpan(0, count), _steerVelocities.AsSpan(0, count), _steerTargets.AsSpan(0, count),
			_steerModes.AsSpan(0, count), offsets, _steerIndices.AsSpan(0, total), _desired.AsSpan(0, count));
	}

	private void EnsureSteerBuffers(int count)
	{
		if (_steerIds.Length >= count)
		{
			return;
		}
		var size = Math.Max(count, _steerIds.Length * 2);
		_steerIds = new long[size];
		_steerPositions = new Vec2[size];
		_steerVelocities = new Vec2[size];
		_steerTargets = new Vec2[size];
		_steerModes = new byte[size];
	}

	private void Integrate(float dt)
	{
		for (var i = 0; i < UnitCount; i++)
		{
			ref var unit = ref _units[i];
			var r = MovementIntegrator.Step(unit.Position, unit.Velocity, unit.Facing, _desired[i], _config.Steering, dt);
			var before = unit.Position;
			var position = ClampToWalkable(before, r.Position);
			unit.Position = position;
			// A clamped unit's velocity is the step it really made (as MovementSystem does).
			unit.Velocity = position == r.Position ? r.Velocity : (position - before) * (1f / dt);
			unit.Facing = r.Facing;
			if (unit.Profile.Domain != SimDomain.Air)
			{
				unit.Height = SurfaceHeight(position);
			}
		}
	}

	/// <summary>The height a unit of <paramref name="profile"/> has at <paramref name="position"/>.</summary>
	private float HeightAt(SimUnitProfile profile, Vec2 position) =>
		profile.Domain == SimDomain.Air ? profile.Altitude : SurfaceHeight(position);

	/// <summary>The navigation grid's elevation under <paramref name="position"/>; 0 without a grid or outside it.</summary>
	private float SurfaceHeight(Vec2 position)
	{
		var nav = _config.Navigation;
		return nav == null ? 0f : nav.GetCell(nav.WorldToCell(position.X, position.Y)).Elevation;
	}

	/// <summary>
	/// Keeps a step on walkable ground, the clamp_moves rule (C-07, M3-02) in pure C#: the straight step
	/// when every sample (every half cell) is walkable, else a slide along x only, then along y only,
	/// else the start. A start already off walkable ground is not held, so a unit can leave a cell
	/// that was blocked under it. Without navigation the step is kept.
	/// </summary>
	private Vec2 ClampToWalkable(Vec2 from, Vec2 to)
	{
		var nav = _config.Navigation;
		if (nav == null || to == from)
		{
			return to;
		}
		if (StepIsWalkable(nav, from, to) || !PointIsWalkable(nav, from))
		{
			return to;
		}
		var alongX = new Vec2(to.X, from.Y);
		if (StepIsWalkable(nav, from, alongX))
		{
			return alongX;
		}
		var alongY = new Vec2(from.X, to.Y);
		return StepIsWalkable(nav, from, alongY) ? alongY : from;
	}

	private static bool PointIsWalkable(NavigationWorld nav, Vec2 point) => nav.IsWalkable(nav.WorldToCell(point.X, point.Y));

	private static bool StepIsWalkable(NavigationWorld nav, Vec2 from, Vec2 to)
	{
		var spacing = Math.Max(0.001f, nav.CellSize * 0.5f);
		var samples = Math.Max(1, (int)Math.Ceiling((to - from).Length / spacing));
		for (var k = 1; k <= samples; k++)
		{
			var t = (float)k / samples;
			if (!PointIsWalkable(nav, new Vec2(from.X + (to.X - from.X) * t, from.Y + (to.Y - from.Y) * t)))
			{
				return false;
			}
		}
		return true;
	}

	private void PostStep()
	{
		var config = _config.Steering;
		for (var i = 0; i < UnitCount; i++)
		{
			ref var unit = ref _units[i];
			if (unit.Path is { } path && unit.Cursor == path.Length - 1
				&& (path[^1] - unit.Position).Length <= Math.Max(config.ArrivalTolerance, Vec2.Epsilon))
			{
				unit.Path = null;
			}
			_positions[i] = unit.Position;
			_velocities[i] = unit.Velocity;
			_heights[i] = unit.Height;
		}
		// Orders end after every unit has moved, in unit order. A started order has been planned by now
		// (HasIntent is cleared), so no path means it either arrived or found no route. A hold lasts until the
		// next order: it completes only when an order waits behind it. An engaged attack-move never ends here:
		// the engagement owns the unit's movement until it resumes.
		for (var i = 0; i < UnitCount; i++)
		{
			ref var unit = ref _units[i];
			if (unit.Orders is { HasActive: true } active && active.Active.Kind == SimCommandKind.Hold)
			{
				if (active.PendingCount > 0)
				{
					FinishActive(i, OrderEventKind.Completed, OrderReasons.None);
				}
			}
			else if (unit.Orders is { HasActive: true } && !unit.Engaged && !unit.HasIntent && unit.Path == null)
			{
				if (unit.PathFailed)
				{
					FinishActive(i, OrderEventKind.Failed, OrderReasons.Unroutable);
				}
				else
				{
					FinishActive(i, OrderEventKind.Completed, OrderReasons.None);
				}
			}
		}
		SyncSpatial(0);
		Tick++;
	}

	private void Reserve(int capacity)
	{
		if (capacity <= _units.Length)
		{
			return;
		}
		var size = Math.Max(capacity, _units.Length * 2);
		Array.Resize(ref _units, size);
		Array.Resize(ref _ids, size);
		Array.Resize(ref _positions, size);
		Array.Resize(ref _velocities, size);
		Array.Resize(ref _heights, size);
		Array.Resize(ref _desired, size);
	}
}
