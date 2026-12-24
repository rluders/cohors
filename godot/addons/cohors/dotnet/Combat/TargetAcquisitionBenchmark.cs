#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
namespace Cohors.Combat;

using System;
using Godot;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Spatial;

/// <summary>
/// GDScript handle for the <c>target_acquisition</c> benchmark (#339): N units, half blue and half red, scattered
/// at a constant density (one unit per 64 square units), each aggressive with a 30-unit acquisition radius, a
/// 10-unit weapon and a 20-unit leash. Every tick every unit drifts a little, the spatial index takes one
/// position batch, and every unit runs one <see cref="TargetAcquisition.Update"/>; every 25th tick each unit's
/// target dies and is revived next tick, so units re-scan. Visibility is <see cref="TeamVisibility.All"/>.
/// Each call is one batch, so the scenario crosses the language boundary once per phase (ADR-009). Not part
/// of the simulation API.
/// </summary>
public partial class TargetAcquisitionBenchmark : RefCounted
{
	private readonly SpatialHash _index = new(16f, 128);
	private readonly AreaTargetTable _targets = new();
	private TargetAcquisition _acquisition = null!;
	private UnitStanceState[] _units = Array.Empty<UnitStanceState>();
	private long[] _ids = Array.Empty<long>();
	private float[] _xs = Array.Empty<float>();
	private float[] _ys = Array.Empty<float>();
	private int[] _teams = Array.Empty<int>();
	private readonly AttackProfile _weapon = new(10f, 1, 1f);
	private ulong _tick;
	private Random _rng = new(1);

	/// <summary>Builds <paramref name="count"/> units with scan interval <paramref name="scanInterval"/>; returns the unit count.</summary>
	public int populate(int count, int scanInterval, int seed)
	{
		_rng = new Random(seed);
		_index.Clear();
		_targets.Clear();
		_acquisition = new TargetAcquisition(_index, _targets, TeamVisibility.All) { ScanIntervalTicks = scanInterval };
		float side = MathF.Sqrt(count * 64f);
		_units = new UnitStanceState[count];
		_ids = new long[count];
		_xs = new float[count];
		_ys = new float[count];
		_teams = new int[count];
		for (int i = 0; i < count; i++)
		{
			var id = new EntityId((uint)i, 1);
			_ids[i] = id.ToGodot();
			_xs[i] = (float)_rng.NextDouble() * side;
			_ys[i] = (float)_rng.NextDouble() * side;
			_teams[i] = i % 2;
			_units[i] = new UnitStanceState(id, UnitStance.Aggressive) { AcquisitionRadius = 30f, Leash = 20f };
			_targets.Set(id, new TargetState(new Vec2(_xs[i], _ys[i]), 0f, _teams[i], true));
		}
		_index.SetPositions(_ids, _xs, _ys);
		_tick = 0;
		return count;
	}

	/// <summary>Moves every unit a little and pushes one position batch.</summary>
	public void move()
	{
		bool kill = _tick % 25 == 0;
		for (int i = 0; i < _units.Length; i++)
		{
			_xs[i] += (float)(_rng.NextDouble() - 0.5);
			_ys[i] += (float)(_rng.NextDouble() - 0.5);
			_targets.Set(_units[i].Unit, new TargetState(new Vec2(_xs[i], _ys[i]), 0f, _teams[i], true));
		}
		if (kill)
		{
			foreach (var unit in _units)
			{
				if (unit.Target.IsValid && _targets.TryGetTarget(unit.Target, out var state))
				{
					_targets.Set(unit.Target, state with { Alive = false });
				}
			}
		}
		_index.SetPositions(_ids, _xs, _ys);
	}

	/// <summary>One acquisition update of every unit; returns how many hold a target.</summary>
	public int update()
	{
		int engaged = 0;
		for (int i = 0; i < _units.Length; i++)
		{
			_targets.TryGetTarget(_units[i].Unit, out var self);
			var decision = _acquisition.Update(_units[i], new AttackerState(self.Ground, 0f, self.Team), _weapon, _tick);
			if (decision.Target.IsValid)
			{
				engaged++;
			}
		}
		_tick++;
		return engaged;
	}

	public long get_scan_count() => _acquisition.ScanCount;
}
