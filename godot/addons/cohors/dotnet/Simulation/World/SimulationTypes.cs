namespace RTSFramework.Simulation;

using System;
using RTSFramework.Core;
using RTSFramework.Movement;
using RTSFramework.Navigation.Grid;
using RTSFramework.Spatial;

public enum SimCommandKind : byte
{
	/// <summary>Walk to <see cref="SimCommand.Target"/>.</summary>
	Move = 1,
	/// <summary>Cancel the active order and every pending one, and decelerate.</summary>
	Stop = 2,
	/// <summary>Walk to a random point within <see cref="SimCommand.Radius"/> of the target, drawn from the world RNG (M4-07).</summary>
	Wander = 3,
	/// <summary>
	/// Walk to <see cref="SimCommand.Target"/> like <see cref="Move"/>, engaging enemies met on the way (#340): while it is
	/// the active order, <see cref="Engage"/> suspends it and <see cref="Resume"/> continues it from where the unit stands.
	/// </summary>
	AttackMove = 4,
	/// <summary>
	/// Hold position (#340): stop where the unit stands and keep the order active until the next one. It never completes
	/// on its own; an appended order ends it (completed) and starts. The target is unused.
	/// </summary>
	Hold = 5,
	/// <summary>
	/// Suspend the recipient's active <see cref="AttackMove"/> and walk to <see cref="SimCommand.Target"/> instead (the
	/// engaged enemy to chase, or the unit's own position to stand and fire). The order stays active and does not
	/// complete while engaged; it is not an order and takes no policy. A recipient without an active AttackMove is
	/// rejected (<see cref="OrderReasons.NotAttackMoving"/>).
	/// </summary>
	Engage = 6,
	/// <summary>End an <see cref="Engage"/>: the active AttackMove is planned again from the unit's current position. A no-op for a unit that is not engaged.</summary>
	Resume = 7,
}

/// <summary>
/// The movement domain of a simulated unit, as far as its height is concerned (#350). The values are the
/// framework target-layer ids (<c>TargetLayer</c>, <c>TargetLayers</c> in GDScript): ground 0, water 1, air 2.
/// </summary>
public enum SimDomain : byte
{
	/// <summary>Stays on the surface: its height is the navigation grid's elevation under it (0 without one).</summary>
	Ground = 0,
	/// <summary>Stays on the water surface: like <see cref="Ground"/>, the grid elevation is the surface height.</summary>
	Water = 1,
	/// <summary>Flies at the constant altitude of its <see cref="SimUnitProfile"/>, whatever the ground below.</summary>
	Air = 2,
}

/// <summary>
/// How a unit keeps its height (#350): its <see cref="Domain"/> and, for air, the <see cref="Altitude"/> (elevation
/// above the simulation plane, world units) it holds for its whole life. The default is a ground unit.
/// </summary>
public readonly record struct SimUnitProfile(SimDomain Domain = SimDomain.Ground, float Altitude = 0f)
{
	public static SimUnitProfile Ground => default;
	public static SimUnitProfile Water => new(SimDomain.Water);
	public static SimUnitProfile Air(float altitude) => new(SimDomain.Air, altitude);

	/// <summary>
	/// The domain of a movement domain id (<c>NavigationProfile.domain</c>): "water" and "air" map to their domain,
	/// anything else is ground, as <c>TargetLayers.from_domain</c> does.
	/// </summary>
	public static SimDomain DomainOf(string? domainId) => domainId switch
	{
		"water" => SimDomain.Water,
		"air" => SimDomain.Air,
		_ => SimDomain.Ground,
	};

	/// <summary>True when the domain is known and the altitude is finite.</summary>
	public bool IsValid => Domain <= SimDomain.Air && float.IsFinite(Altitude);
}

/// <summary>
/// One order for a set of recipient units (C-12, M4-06). A selection-wide order carries every selected ID
/// in <see cref="Recipients"/>; a per-slot formation order carries one. Each recipient is validated when
/// the command is applied: a stale or unknown ID is rejected on its own (counted in
/// <see cref="SimulationWorld.RejectedCommands"/>) and never affects the other recipients. The array is
/// read when the command is applied, so callers must not change it after submitting. Targets are
/// ground-plane world units (3D callers use x, z). <see cref="Policy"/> says how a Move, Wander, AttackMove or Hold meets the
/// orders a unit already has (M8-02); Replace, the default, is the immediate order of M4-06.
/// </summary>
public readonly record struct SimCommand(SimCommandKind Kind, EntityId[] Recipients, Vec2 Target, float Radius = 0f,
	OrderPolicy Policy = OrderPolicy.Replace)
{
	public static SimCommand Move(EntityId[] recipients, Vec2 target, OrderPolicy policy = OrderPolicy.Replace) =>
		new(SimCommandKind.Move, recipients, target, 0f, policy);
	public static SimCommand Stop(EntityId[] recipients) => new(SimCommandKind.Stop, recipients, Vec2.Zero);
	public static SimCommand AttackMove(EntityId[] recipients, Vec2 target, OrderPolicy policy = OrderPolicy.Replace) =>
		new(SimCommandKind.AttackMove, recipients, target, 0f, policy);
	public static SimCommand Hold(EntityId[] recipients, OrderPolicy policy = OrderPolicy.Replace) =>
		new(SimCommandKind.Hold, recipients, Vec2.Zero, 0f, policy);
	public static SimCommand Engage(EntityId[] recipients, Vec2 approach) => new(SimCommandKind.Engage, recipients, approach);
	public static SimCommand Resume(EntityId[] recipients) => new(SimCommandKind.Resume, recipients, Vec2.Zero);
	public static SimCommand Wander(EntityId unit, Vec2 center, float radius, OrderPolicy policy = OrderPolicy.Replace) =>
		new(SimCommandKind.Wander, new[] { unit }, center, radius, policy);
	public static SimCommand Move(EntityId unit, Vec2 target, OrderPolicy policy = OrderPolicy.Replace) => Move(new[] { unit }, target, policy);
	public static SimCommand Stop(EntityId unit) => Stop(new[] { unit });
}

/// <summary>
/// World configuration. <see cref="Navigation"/> is injected (C-06): without it, a move order is a
/// straight line to the target. Unit state does not depend on the SceneTree.
/// </summary>
public sealed record SimulationConfig
{
	public double TickRate { get; init; } = FixedStepAccumulator.DefaultTickRate;
	public SteeringConfig Steering { get; init; } = SteeringConfig.Default;
	public NavigationWorld? Navigation { get; init; }
	/// <summary>Search budget for one path query; a query over budget leaves the unit without a path.</summary>
	public int PathBudget { get; init; } = 20_000;
	/// <summary>Seed of the world-owned RNG (M4-07). The same seed and command log reproduce the same run.</summary>
	public ulong Seed { get; init; } = 1;
	/// <summary>
	/// Index of the first unit the world creates. Node entities take their IDs from the EntityRegistry,
	/// which counts up from 0; a host that mixes both gives the world a base above them so an ID names one
	/// entity only (M4-06). Units occupy <c>FirstIndex .. FirstIndex + UnitCount</c>.
	/// </summary>
	public uint FirstIndex { get; init; }
	/// <summary>Cell size of the world's spatial index, in simulation units.</summary>
	public float SpatialCellSize { get; init; } = SpatialHash.DefaultCellSize;
	/// <summary>
	/// Result cap of one spatial query, so the most units one box selection can return. Memory is 8 bytes
	/// per slot. A query that would return more reports it (see <see cref="SimulationWorld.QueryRect"/>).
	/// </summary>
	public int MaxQueryResults { get; init; } = 16_384;
	/// <summary>
	/// Optional batch steering kernel (the C++ one of M3-05, see <c>NativeSimulationKernels</c>). Null runs the C#
	/// <see cref="SteeringPipeline"/>. It must give the results of that pipeline for the same <see cref="Steering"/>.
	/// </summary>
	public ISteeringKernel? SteeringKernel { get; init; }
	/// <summary>Optional batch grid search kernel (the C++ pathfinder of M2-09). Null runs the C# <c>GridPathfinder</c>.</summary>
	public IPathKernel? PathKernel { get; init; }
	/// <summary>Pending orders one unit may hold behind its active one (M8-02). An Append past it is rejected whole; no order is dropped silently.</summary>
	public int MaxQueuedOrders { get; init; } = 8;
	/// <summary>What a failed active order does to the pending ones.</summary>
	public OrderFailurePolicy OrderFailure { get; init; } = OrderFailurePolicy.SkipFailed;
	/// <summary>Order events kept until drained; past it the oldest are dropped (the latest kept) and counted in <see cref="SimulationWorld.DroppedOrderEvents"/>.</summary>
	public int MaxBufferedOrderEvents { get; init; } = 65_536;
}

/// <summary>
/// Batch desired-velocity kernel (M3-05 layout, simulation plane). Row <c>i</c> of the neighbour lists is
/// <c>indices[offsets[i] .. offsets[i + 1])</c>, unit slots excluding <c>i</c>; <c>modes</c> are <see cref="TargetMode"/>.
/// </summary>
public interface ISteeringKernel
{
	void Compute(ReadOnlySpan<Vec2> positions, ReadOnlySpan<Vec2> velocities, ReadOnlySpan<Vec2> targets,
		ReadOnlySpan<byte> modes, int[] offsets, ReadOnlySpan<int> indices, Span<Vec2> desired);
}

/// <summary>Batch grid search kernel: A*, no corner cutting, results in query order (M2-09).</summary>
public interface IPathKernel
{
	GridPathResult[] FindMany(NavigationWorld world, ReadOnlySpan<(CellCoord Start, CellCoord Goal)> queries, int maxExpansions);
}

/// <summary>The pipeline stages, in execution order.</summary>
public enum SimStage
{
	Commands = 0,
	NavigationIntent = 1,
	Steering = 2,
	Movement = 3,
	PostStep = 4,
}

/// <summary>Stopwatch ticks spent per stage (see <see cref="System.Diagnostics.Stopwatch.Frequency"/>).</summary>
public sealed class StageTimings
{
	public const int StageCount = 5;

	private readonly long[] _ticks = new long[StageCount];

	public long this[SimStage stage] => _ticks[(int)stage];

	public long Total
	{
		get
		{
			long sum = 0;
			foreach (var t in _ticks)
			{
				sum += t;
			}
			return sum;
		}
	}

	internal void Set(SimStage stage, long ticks) => _ticks[(int)stage] = ticks;

	internal void Add(StageTimings other)
	{
		for (var i = 0; i < StageCount; i++)
		{
			_ticks[i] += other._ticks[i];
		}
	}

	public double Milliseconds(SimStage stage) => this[stage] * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
}

/// <summary>
/// A temporary read-only view of the world after a step (M4-03 replaces it with the double-buffered
/// snapshot). It aliases the world's arrays: valid only until the next <c>Step</c> or <c>CreateUnits</c>.
/// Entries are in unit creation order. <see cref="Heights"/> are elevations above the plane (3D y).
/// </summary>
public readonly struct SimulationSnapshot
{
	public SimulationSnapshot(ulong tick, int count, EntityId[] ids, Vec2[] positions, Vec2[] velocities, float[] heights)
	{
		Tick = tick;
		Count = count;
		_ids = ids;
		_positions = positions;
		_velocities = velocities;
		_heights = heights;
	}

	private readonly EntityId[] _ids;
	private readonly Vec2[] _positions;
	private readonly Vec2[] _velocities;
	private readonly float[] _heights;

	public ulong Tick { get; }
	public int Count { get; }
	public ReadOnlySpan<EntityId> Ids => _ids.AsSpan(0, Count);
	public ReadOnlySpan<Vec2> Positions => _positions.AsSpan(0, Count);
	public ReadOnlySpan<Vec2> Velocities => _velocities.AsSpan(0, Count);
	public ReadOnlySpan<float> Heights => _heights.AsSpan(0, Count);
}
