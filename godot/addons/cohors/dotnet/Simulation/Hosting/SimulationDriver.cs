#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using Godot;
using RTSFramework.Core;
using RTSFramework.Simulation.Hosting;
using RTSFramework.Movement;
using RTSFramework.Simulation;
using RTSFramework.Navigation.Grid;

namespace RTSFramework.Simulation.Hosting;

/// <summary>
/// The Node that hosts a <see cref="SimulationWorld"/> (C-12, M4-01) and the only place that knows
/// frame time: <c>_Process</c> feeds the delta to a <see cref="FixedStepAccumulator"/> and runs the
/// world that many fixed steps. The world itself never touches the SceneTree.
///
/// GDScript surface (batches only, ADR-009): <see cref="create_units"/> takes a PackedVector2Array
/// (3D callers pass x, z) and returns packed EntityIds; <see cref="submit_moves"/> and
/// <see cref="submit_stops"/> take packed ids; <see cref="get_snapshot"/> returns
/// a Dictionary of packed arrays. Catch-up is capped (<see cref="MaxCatchUpSteps"/>) and reported
/// through <see cref="get_last_dropped_steps"/>, <see cref="get_total_dropped_steps"/> and the
/// <c>stepped</c> signal.
/// </summary>
[GlobalClass]
public partial class SimulationDriver : Node
{
	[Signal]
	public delegate void steppedEventHandler(long tick, int stepsRun, int droppedSteps);

	private SimulationWorld? _world;
	private SimulationConfig? _config;
	private FixedStepAccumulator? _accumulator;

	private double _tickRate = FixedStepAccumulator.DefaultTickRate;

	/// <summary>
	/// Fixed steps per second. Setting it before units exist rebuilds a lazily created world and accumulator
	/// so both use the new rate; a world bound by <see cref="Use"/> or holding units keeps its own rate.
	/// </summary>
	[Export(PropertyHint.Range, "1,240,1")]
	public double TickRate
	{
		get => _tickRate;
		set
		{
			_tickRate = value;
			if (_config == null && _world != null && _world.UnitCount == 0 && _world.Tick == 0)
			{
				_world = null;
				_accumulator = null;
			}
		}
	}
	[Export(PropertyHint.Range, "1,30,1")] public int MaxCatchUpSteps { get; set; } = FixedStepAccumulator.DefaultMaxCatchUpSteps;

	/// <summary>Stops the automatic stepping from <c>_Process</c>; <see cref="step_once"/> still works.</summary>
	[Export] public bool Paused { get; set; }

	/// <summary>
	/// Index of the first unit ID (<see cref="SimulationConfig.FirstIndex"/>), set before the world is
	/// created. The default keeps simulated crowds clear of the EntityRegistry's Node entity IDs.
	/// </summary>
	[Export] public long FirstIndex { get; set; } = 0x10000000;

	public SimulationWorld World => _world ??= CreateWorld(null);

	public FixedStepAccumulator Accumulator => _accumulator ??= new FixedStepAccumulator(1.0 / World.StepSeconds, MaxCatchUpSteps);

	/// <summary>Replaces the world (before units exist) with one using <paramref name="config"/>; the tick rate comes from the config.</summary>
	public void Use(SimulationConfig config)
	{
		_config = config;
		_world = CreateWorld(config);
		_accumulator = new FixedStepAccumulator(config.TickRate, MaxCatchUpSteps);
	}

	/// <summary>Binds a MovementProfile (or any Resource with its properties) as the steering configuration.</summary>
	public bool prepare(Resource? profile)
	{
		if (profile == null)
		{
			return false;
		}
		var steering = MovementBackend.ConfigFrom(profile);
		if (steering.Validate().Count > 0)
		{
			return false;
		}
		Use(new SimulationConfig { TickRate = TickRate, Steering = steering, FirstIndex = (uint)FirstIndex });
		return true;
	}

	/// <summary>
	/// Gives the world a grid for path queries (M4-09): <paramref name="blocked"/> holds one byte per cell, row
	/// by row (non-zero is a wall). Keeps the steering configuration bound by <see cref="prepare"/>; call it
	/// before <see cref="create_units"/>. A size that does not match the grid returns false and changes nothing.
	/// </summary>
	public bool prepare_navigation(int widthCells, int heightCells, float cellSize, byte[] blocked)
	{
		if (widthCells < 1 || heightCells < 1 || cellSize <= 0f || blocked.Length != (long)widthCells * heightCells)
		{
			GD.PushError($"SimulationDriver.prepare_navigation: {blocked.Length} cells do not fit a {widthCells} x {heightCells} grid");
			return false;
		}
		var nav = new NavigationWorld(widthCells, heightCells, cellSize, 16);
		for (var i = 0; i < blocked.Length; i++)
		{
			if (blocked[i] != 0)
			{
				nav.SetBlocked(new CellCoord(i % widthCells, i / widthCells), true);
			}
		}
		var baseConfig = _config ?? new SimulationConfig { TickRate = TickRate, FirstIndex = (uint)FirstIndex };
		Use(baseConfig with { Navigation = nav });
		return true;
	}

	/// <summary>True when the world runs the C++ steering kernel (the extension is loaded).</summary>
	public bool get_native_steering() => World.UsesSteeringKernel;

	/// <summary>True when the world runs the C++ pathfinder.</summary>
	public bool get_native_paths() => World.UsesPathKernel;

	public override void _Process(double delta)
	{
		if (Paused)
		{
			return;
		}
		var steps = Accumulator.Advance(delta);
		for (var i = 0; i < steps; i++)
		{
			World.Step();
		}
		if (steps > 0 || Accumulator.LastDroppedSteps > 0)
		{
			EmitSignal(SignalName.stepped, (long)World.Tick, steps, Accumulator.LastDroppedSteps);
		}
	}

	/// <summary>Runs exactly one world step, regardless of frame time.</summary>
	public void step_once() => World.Step();

	public long get_tick() => (long)World.Tick;
	public int get_unit_count() => World.UnitCount;
	/// <summary>Seconds per fixed step of the world; the accumulator uses the same value.</summary>
	public double get_step_seconds() => World.StepSeconds;
	public double get_alpha() => Accumulator.Alpha;
	public int get_last_dropped_steps() => Accumulator.LastDroppedSteps;
	public long get_total_dropped_steps() => Accumulator.TotalDroppedSteps;
	public long get_rejected_commands() => World.RejectedCommands;

	/// <summary>The last step's time in milliseconds, one entry per stage in pipeline order.</summary>
	public double[] get_stage_milliseconds()
	{
		var result = new double[StageTimings.StageCount];
		for (var i = 0; i < result.Length; i++)
		{
			result[i] = World.LastTimings.Milliseconds((SimStage)i);
		}
		return result;
	}

	/// <summary>
	/// Creates one unit per position (simulation plane) in the movement domain <paramref name="domain"/> (a
	/// <c>NavigationProfile.domain</c> id: "air", "water", anything else is ground). Air units fly at the constant
	/// <paramref name="altitude"/>; ground and water units follow the surface (#350). A non-finite altitude creates
	/// nothing and pushes an error.
	/// </summary>
	public long[] create_units(Vector2[] positions, StringName domain, float altitude)
	{
		var profile = new SimUnitProfile(SimUnitProfile.DomainOf(domain), altitude);
		if (!profile.IsValid)
		{
			GD.PushError($"SimulationDriver.create_units: altitude must be finite (is {altitude})");
			return Array.Empty<long>();
		}
		var points = new Vec2[positions.Length];
		var profiles = new SimUnitProfile[positions.Length];
		for (var i = 0; i < points.Length; i++)
		{
			points[i] = new Vec2(positions[i].X, positions[i].Y);
			profiles[i] = profile;
		}
		var ids = World.CreateUnits(points, profiles);
		var result = new long[ids.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			result[i] = ids[i].ToGodot();
		}
		return result;
	}

	/// <summary>One move order per id/target pair. Mismatched sizes submit nothing and push an error.</summary>
	public bool submit_moves(long[] ids, Vector2[] targets)
	{
		if (ids.Length != targets.Length)
		{
			GD.PushError($"SimulationDriver.submit_moves: {ids.Length} ids but {targets.Length} targets");
			return false;
		}
		var commands = new SimCommand[ids.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			commands[i] = SimCommand.Move(EntityId.FromGodot(ids[i]), new Vec2(targets[i].X, targets[i].Y));
		}
		World.SubmitCommands(commands);
		return true;
	}

	public void submit_stops(long[] ids)
	{
		var commands = new SimCommand[ids.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			commands[i] = SimCommand.Stop(EntityId.FromGodot(ids[i]));
		}
		World.SubmitCommands(commands);
	}

	/// <summary>
	/// Submits many orders in one call (M4-06). Order <c>k</c> sends <c>targets[k]</c> to the recipients
	/// <c>ids[offsets[k] .. offsets[k + 1])</c>, so a selection-wide order is one entry with all its IDs and
	/// a per-slot formation order is one entry per slot. <paramref name="offsets"/> has one more entry than
	/// <paramref name="targets"/>, starts at 0, never decreases, and ends at <c>ids.Length</c>. A malformed
	/// batch submits nothing and returns false. Returns true when the whole batch was queued; stale IDs are
	/// dropped by the world per recipient (see <see cref="get_rejected_commands"/>).
	/// <paramref name="policies"/> holds one <see cref="OrderPolicy"/> value per order (0 Replace, 1 Append,
	/// 2 Interrupt, M8-02); an undefined value is rejected by the world as an invalid order, never turned into Replace; empty means Replace for all, any other length submits nothing and returns false.
	/// <paramref name="kinds"/> holds one <see cref="SimCommandKind"/> value per order (#340): Move (1), AttackMove (4) or
	/// Hold (5, its target is unused); empty means Move for all. Another value or another length submits nothing and
	/// returns false.
	/// </summary>
	public bool submit_move_orders(long[] ids, int[] offsets, Vector2[] targets, int[] policies, int[] kinds)
	{
		if (!ValidRows(nameof(submit_move_orders), ids.Length, offsets, targets.Length))
		{
			return false;
		}
		if (policies.Length != 0 && policies.Length != targets.Length)
		{
			GD.PushError($"SimulationDriver.submit_move_orders: {policies.Length} policies for {targets.Length} orders");
			return false;
		}
		if (kinds.Length != 0 && kinds.Length != targets.Length)
		{
			GD.PushError($"SimulationDriver.submit_move_orders: {kinds.Length} kinds for {targets.Length} orders");
			return false;
		}
		foreach (var kind in kinds)
		{
			if (kind is not ((int)SimCommandKind.Move or (int)SimCommandKind.AttackMove or (int)SimCommandKind.Hold))
			{
				GD.PushError($"SimulationDriver.submit_move_orders: kind {kind} is not Move (1), AttackMove (4) or Hold (5)");
				return false;
			}
		}
		var commands = new SimCommand[targets.Length];
		for (var k = 0; k < commands.Length; k++)
		{
			var policy = policies.Length == 0 ? OrderPolicy.Replace : (OrderPolicy)(policies[k] is >= 0 and <= 254 ? (byte)policies[k] : (byte)255);
			var kind = kinds.Length == 0 ? SimCommandKind.Move : (SimCommandKind)(byte)kinds[k];
			var target = kind == SimCommandKind.Hold ? Vec2.Zero : new Vec2(targets[k].X, targets[k].Y);
			commands[k] = new SimCommand(kind, Recipients(ids, offsets[k], offsets[k + 1]), target, 0f, policy);
		}
		World.SubmitCommands(commands);
		return true;
	}

	/// <summary>
	/// The unit's orders, the active one first and then the pending ones in execution order (M8-02); empty for
	/// a stale ID or a unit without orders. Each entry: <c>order_id</c>, <c>sequence</c>, <c>kind</c> (a
	/// <see cref="SimCommandKind"/> value), <c>state</c> (an <see cref="OrderState"/> value) and <c>target</c>.
	/// </summary>
	public Godot.Collections.Array<Godot.Collections.Dictionary> get_orders(long id)
	{
		var result = new Godot.Collections.Array<Godot.Collections.Dictionary>();
		_orders.Clear();
		if (World.TryGetOrders(EntityId.FromGodot(id), _orders))
		{
			foreach (var order in _orders)
			{
				result.Add(new Godot.Collections.Dictionary
				{
					["order_id"] = (long)order.OrderId,
					["sequence"] = (long)order.Sequence,
					["kind"] = (int)order.Kind,
					["state"] = (int)order.State,
					["target"] = new Vector2(order.Target.X, order.Target.Y),
				});
			}
		}
		return result;
	}

	/// <summary>
	/// Takes the order lifecycle events recorded since the last call, as parallel arrays (one entry per
	/// event, in order): <c>ticks</c>, <c>kinds</c> (<see cref="OrderEventKind"/>), <c>entities</c>,
	/// <c>order_ids</c>, <c>sequences</c>, <c>commands</c> (<see cref="SimCommandKind"/>) and <c>reasons</c>.
	/// </summary>
	public Godot.Collections.Dictionary drain_order_events()
	{
		_events.Clear();
		World.DrainOrderEvents(_events);
		var n = _events.Count;
		var ticks = new long[n];
		var kinds = new int[n];
		var entities = new long[n];
		var orderIds = new long[n];
		var sequences = new long[n];
		var commands = new int[n];
		var reasons = new string[n];
		for (var i = 0; i < n; i++)
		{
			var e = _events[i];
			ticks[i] = (long)e.Tick;
			kinds[i] = (int)e.Kind;
			entities[i] = e.Entity.ToGodot();
			orderIds[i] = (long)e.OrderId;
			sequences[i] = (long)e.Sequence;
			commands[i] = (int)e.Command;
			reasons[i] = e.Reason;
		}
		return new Godot.Collections.Dictionary
		{
			["ticks"] = ticks, ["kinds"] = kinds, ["entities"] = entities, ["order_ids"] = orderIds,
			["sequences"] = sequences, ["commands"] = commands, ["reasons"] = reasons,
		};
	}

	private readonly System.Collections.Generic.List<OrderInfo> _orders = new();
	private readonly System.Collections.Generic.List<OrderEvent> _events = new();

	/// <summary>One stop order per row, shaped like <see cref="submit_move_orders"/> without targets.</summary>
	public bool submit_stop_orders(long[] ids, int[] offsets)
	{
		var rows = offsets.Length - 1;
		if (!ValidRows(nameof(submit_stop_orders), ids.Length, offsets, rows))
		{
			return false;
		}
		var commands = new SimCommand[rows];
		for (var k = 0; k < rows; k++)
		{
			commands[k] = SimCommand.Stop(Recipients(ids, offsets[k], offsets[k + 1]));
		}
		World.SubmitCommands(commands);
		return true;
	}

	/// <summary>
	/// Engagements of attack-moving units (#340), shaped like <see cref="submit_move_orders"/> without policies: row
	/// <c>k</c> suspends the active AttackMove of its recipients and walks them to <c>targets[k]</c> (the enemy to
	/// chase, or the unit's own position to stand and fire). See <see cref="SimCommandKind.Engage"/>.
	/// </summary>
	public bool submit_engage_orders(long[] ids, int[] offsets, Vector2[] targets)
	{
		if (!ValidRows(nameof(submit_engage_orders), ids.Length, offsets, targets.Length))
		{
			return false;
		}
		var commands = new SimCommand[targets.Length];
		for (var k = 0; k < commands.Length; k++)
		{
			commands[k] = SimCommand.Engage(Recipients(ids, offsets[k], offsets[k + 1]), new Vec2(targets[k].X, targets[k].Y));
		}
		World.SubmitCommands(commands);
		return true;
	}

	/// <summary>Ends the engagements of the recipients (#340): their attack-move routes go on from where they stand. One row per resume, like <see cref="submit_stop_orders"/>.</summary>
	public bool submit_resume_orders(long[] ids, int[] offsets)
	{
		var rows = offsets.Length - 1;
		if (!ValidRows(nameof(submit_resume_orders), ids.Length, offsets, rows))
		{
			return false;
		}
		var commands = new SimCommand[rows];
		for (var k = 0; k < rows; k++)
		{
			commands[k] = SimCommand.Resume(Recipients(ids, offsets[k], offsets[k + 1]));
		}
		World.SubmitCommands(commands);
		return true;
	}

	/// <summary>True when <paramref name="id"/> is a live unit of this world (the read view for validation).</summary>
	public bool contains(long id) => World.Contains(EntityId.FromGodot(id));

	/// <summary>The unit's owner (a team id, -1 for neutral), or -2 for an unknown or stale id. Units start in team 0.</summary>
	public long get_team(long id) => World.TryGetTeam(EntityId.FromGodot(id), out var team) ? team : -2;

	/// <summary>
	/// Sets the unit's owner (M9-03). Games go through the GDScript <c>OwnershipService</c>, which validates the
	/// change and calls this at the tick boundary. False for a stale id, an owner outside -1..65534 and while a
	/// step runs; nothing changes then.
	/// </summary>
	public bool set_team(long id, long team) =>
		team is >= -1 and <= 0xFFFE && World.SetTeam(EntityId.FromGodot(id), (int)team);

	/// <summary>The IDs of <paramref name="ids"/> that are live units, in the given order; one call for a whole selection.</summary>
	public long[] filter_live(long[] ids)
	{
		var live = new System.Collections.Generic.List<long>(ids.Length);
		foreach (var id in ids)
		{
			if (World.Contains(EntityId.FromGodot(id)))
			{
				live.Add(id);
			}
		}
		return live.ToArray();
	}

	/// <summary>Positions of <paramref name="ids"/>, one per id in order; <c>Vector2.Inf</c> for an unknown or stale id.</summary>
	public Vector2[] get_positions(long[] ids)
	{
		var result = new Vector2[ids.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			result[i] = get_position(ids[i]);
		}
		return result;
	}

	/// <summary>The unit's simulation-plane position, or <c>Vector2.Inf</c> for an unknown or stale id.</summary>
	public Vector2 get_position(long id) =>
		World.TryGetPosition(EntityId.FromGodot(id), out var p) ? new Vector2(p.X, p.Y) : Vector2.Inf;

	/// <summary>
	/// IDs of the live units inside the closed rectangle (simulation plane; 3D uses x, z), from the spatial
	/// index. A rectangle holding more units than the query cap returns the nearest ones and
	/// <see cref="get_last_query_truncated"/> is true.
	/// </summary>
	public long[] query_rect(Rect2 rect)
	{
		var min = new Vec2(rect.Position.X, rect.Position.Y);
		var max = new Vec2(rect.End.X, rect.End.Y);
		_lastQueryTruncated = !World.QueryRect(min, max, _found, out _);
		return ToGodot(_found);
	}

	/// <summary>IDs of live units within <paramref name="radius"/> of <paramref name="center"/>, nearest first, at most <paramref name="max"/>.</summary>
	public long[] query_circle(Vector2 center, float radius, int max)
	{
		var total = World.QueryCircle(new Vec2(center.X, center.Y), radius, max, _found);
		_lastQueryTruncated = total > _found.Count;
		return ToGodot(_found);
	}

	public bool get_last_query_truncated() => _lastQueryTruncated;

	private readonly System.Collections.Generic.List<EntityId> _found = new();
	private bool _lastQueryTruncated;

	private static long[] ToGodot(System.Collections.Generic.List<EntityId> ids)
	{
		var result = new long[ids.Count];
		for (var i = 0; i < result.Length; i++)
		{
			result[i] = ids[i].ToGodot();
		}
		return result;
	}

	private static EntityId[] Recipients(long[] ids, int from, int to)
	{
		var recipients = new EntityId[to - from];
		for (var i = 0; i < recipients.Length; i++)
		{
			recipients[i] = EntityId.FromGodot(ids[from + i]);
		}
		return recipients;
	}

	private static bool ValidRows(string method, int idCount, int[] offsets, int rows)
	{
		var ok = offsets.Length == rows + 1 && offsets.Length > 0 && offsets[0] == 0 && offsets[^1] == idCount;
		for (var k = 1; ok && k < offsets.Length; k++)
		{
			ok = offsets[k] >= offsets[k - 1];
		}
		if (!ok)
		{
			GD.PushError($"SimulationDriver.{method}: offsets must start at 0, not decrease, end at the id count ({idCount}) and hold one more entry than there are orders ({rows})");
		}
		return ok;
	}

	/// <summary>
	/// A copy of the current state as a Dictionary of packed arrays (<c>tick</c>, <c>ids</c>, <c>positions</c>,
	/// <c>velocities</c>, <c>heights</c>), independent of later steps. It is plain data on purpose: the facade wraps it in a
	/// GDScript <c>SimulationSnapshot</c>, so no managed RefCounted is constructed per call (#207).
	/// </summary>
	public Godot.Collections.Dictionary get_snapshot()
	{
		var snapshot = World.GetSnapshot();
		var ids = new long[snapshot.Count];
		var positions = new Vector2[snapshot.Count];
		var velocities = new Vector2[snapshot.Count];
		var heights = new float[snapshot.Count];
		for (var i = 0; i < snapshot.Count; i++)
		{
			ids[i] = snapshot.Ids[i].ToGodot();
			positions[i] = new Vector2(snapshot.Positions[i].X, snapshot.Positions[i].Y);
			velocities[i] = new Vector2(snapshot.Velocities[i].X, snapshot.Velocities[i].Y);
			heights[i] = snapshot.Heights[i];
		}
		return new Godot.Collections.Dictionary
		{
			["tick"] = (long)snapshot.Tick,
			["ids"] = ids,
			["positions"] = positions,
			["velocities"] = velocities,
			["heights"] = heights,
		};
	}

	private SimulationWorld CreateWorld(SimulationConfig? config) =>
		new(NativeSimulationKernels.Apply(config ?? new SimulationConfig { TickRate = TickRate, FirstIndex = (uint)FirstIndex }));
}
