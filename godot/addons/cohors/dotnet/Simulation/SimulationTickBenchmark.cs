#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using System.Diagnostics;
using Godot;
using RTSFramework.Core;
using RTSFramework.Simulation.Hosting;
using RTSFramework.Movement;
using RTSFramework.Navigation.Grid;

namespace RTSFramework.Simulation;

/// <summary>
/// GDScript handle for the <c>simulation_tick</c> benchmark (M4-08): one <see cref="SimulationWorld"/> over a
/// 256 x 128 grid with a wall and one gap, <c>n</c> units, and a snapshot write per tick. A rotating 1/60 of the
/// units receives a new move order each tick (every unit is re-ordered every 2 s at 30 Hz), alternating between
/// the two halves of the map so paths cross the gap. Simulation only: no SceneTree, no rendering.
/// </summary>
public partial class SimulationTickBenchmark : RefCounted
{
	private const int Width = 256;
	private const int Height = 128;
	private const int WallX = 128;
	private const int OrderPeriod = 60;

	private SimulationWorld _world = new();
	private SnapshotBuffer _snapshot = new();
	private EntityId[] _ids = System.Array.Empty<EntityId>();
	private int _round;
	private long _snapshotTicks;

	/// <summary>Use the C++ steering and pathfinder kernels when the extension is loaded (default). False runs the C# code, the "before" case.</summary>
	public bool use_native { get; set; } = true;

	/// <summary>"native" when the world runs both kernels in C++, "mixed", or "managed".</summary>
	public string backend => _world.UsesSteeringKernel && _world.UsesPathKernel ? "native" : _world.UsesSteeringKernel || _world.UsesPathKernel ? "mixed" : "managed";

	public long last_snapshot_ticks => _snapshotTicks;
	public long last_total_ticks => _world.LastTimings.Total + _snapshotTicks;

	/// <summary>Creates the world with <paramref name="count"/> units spread over the left half.</summary>
	public int populate(int count)
	{
		var nav = new NavigationWorld(Width, Height, 1f, 16);
		for (var y = 0; y < Height; y++)
		{
			if (y < 56 || y > 72)
			{
				nav.SetBlocked(new CellCoord(WallX, y), true);
				nav.SetBlocked(new CellCoord(WallX + 1, y), true);
			}
		}
		var config = new SimulationConfig { Navigation = nav };
		_world = new SimulationWorld(use_native ? NativeSimulationKernels.Apply(config) : config);
		// Up to 5,000 units: 80 columns, 1.5-unit spacing (the M4-08 workload, unchanged). 10,000 units do not
		// fit in the left half at that spacing (125 rows of 1.5 > 128), so above 5,000 the block is 120 columns
		// at 1.0-unit spacing; the map, wall, gap and orders are the same (M7-05 reports this).
		var dense = count > 5000;
		var columns = dense ? 120 : 80;
		var spacing = dense ? 1f : 1.5f;
		var positions = new Vec2[count];
		for (var n = 0; n < count; n++)
		{
			positions[n] = new Vec2(2.5f + (n % columns) * spacing, 2.5f + (n / columns) * spacing);
		}
		_ids = _world.CreateUnits(positions);
		_snapshot = new SnapshotBuffer(count);
		_round = 0;
		return _world.UnitCount;
	}

	/// <summary>One tick: orders for 1/60 of the units, a world step, then the snapshot write. Returns the step count.</summary>
	public long step()
	{
		var per = System.Math.Max(1, _ids.Length / OrderPeriod);
		var first = (int)((long)(_world.Tick % OrderPeriod) * per);
		var orders = new SimCommand[System.Math.Min(per, System.Math.Max(0, _ids.Length - first))];
		for (var k = 0; k < orders.Length; k++)
		{
			var u = first + k;
			var right = ((_round + u) & 1) == 0;
			var x = right ? 150f + (u * 7 % 90) : 10f + (u * 7 % 100);
			var y = 4f + (u * 13 % 120);
			orders[k] = SimCommand.Move(_ids[u], new Vec2(x, y));
		}
		if (_world.Tick % OrderPeriod == OrderPeriod - 1)
		{
			_round++;
		}
		_world.SubmitCommands(orders);
		_world.Step();

		var start = Stopwatch.GetTimestamp();
		var view = _world.GetSnapshot();
		_snapshot.BeginTick();
		for (var i = 0; i < view.Count; i++)
		{
			var p = view.Positions[i];
			_snapshot.Set(_ids[i], new SnapshotEntity(p.X, p.Y, 0f, (ushort)(i & 1), 0.5f, 0));
		}
		_snapshot.Commit();
		_snapshotTicks = Stopwatch.GetTimestamp() - start;
		return (long)_world.Tick;
	}

	public long stage_ticks(int stage) => _world.LastTimings[(SimStage)stage];

	public double ticks_to_usec(long ticks) => ticks * 1_000_000.0 / Stopwatch.Frequency;

	public Godot.Collections.Dictionary get_stats() => new()
	{
		["units"] = _world.UnitCount,
		["tick"] = (long)_world.Tick,
		["rejected_commands"] = _world.RejectedCommands,
		["unroutable_commands"] = _world.UnroutableCommands,
	};
}
