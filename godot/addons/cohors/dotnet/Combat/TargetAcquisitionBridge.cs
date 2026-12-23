#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
namespace RTSFramework.Combat;

using System;
using System.Collections.Generic;
using Godot;
using Godot.Collections;
using RTSFramework.Core;
using RTSFramework.Movement;
using RTSFramework.Spatial;
using RTSFramework.Vision;

/// <summary>
/// GDScript-facing handle on one <see cref="TargetAcquisition"/> (#339) and the stance state of every unit it
/// drives. The host pushes the live entities as data once per tick (<see cref="set_targets"/>, the same table as
/// <c>AreaDamageBridge.set_targets</c>; it also fills the bridge's spatial hash), then calls <see cref="step"/>
/// once for all units: one boundary crossing per tick, never one per unit (ADR-009). Nothing here holds a Node.
/// </summary>
/// <remarks>
/// <para>Stances and actions are the ints of <c>UnitStances.Stance</c> / <c>UnitStances.Action</c> (GDScript),
/// which mirror <see cref="UnitStance"/> and <see cref="StanceAction"/>.</para>
/// <para>Visibility fails closed: until <see cref="set_vision"/> or <see cref="reveal_all"/> is called no team sees
/// anything, so nothing is acquired. A unit's position and team are its own row of the target table; a unit
/// missing from the table (dead, contained) is skipped by <see cref="step"/> and keeps its state.</para>
/// </remarks>
[GlobalClass]
public partial class TargetAcquisitionBridge : RefCounted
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
	}

	private readonly AreaTargetTable _targets = new();
	private readonly SpatialHash _index = new();
	private readonly SortedDictionary<ulong, Unit> _units = new();
	private readonly ChangeableVisibility _visibility = new();
	private readonly TargetAcquisition _acquisition;
	private long[] _ids = System.Array.Empty<long>();
	private float[] _xs = System.Array.Empty<float>();
	private float[] _ys = System.Array.Empty<float>();

	private sealed class ChangeableVisibility : ITeamVisibility
	{
		public ITeamVisibility Inner = TeamVisibility.None;

		public bool IsVisible(int team, EntityId target) => Inner.IsVisible(team, target);
	}

	public TargetAcquisitionBridge()
	{
		_acquisition = new TargetAcquisition(_index, _targets, _visibility);
	}

	/// <summary>Units driven by this bridge.</summary>
	public int unit_count => _units.Count;

	/// <summary>Spatial scans run so far (a diagnostic: scans happen on scan ticks only).</summary>
	public long get_scan_count() => _acquisition.ScanCount;

	/// <summary>Ticks between the scans of a unit without a target (>= 1; default 10).</summary>
	public int scan_interval
	{
		get => _acquisition.ScanIntervalTicks;
		set
		{
			if (value < 1)
			{
				GD.PushError("TargetAcquisitionBridge: scan_interval must be at least 1.");
				return;
			}
			_acquisition.ScanIntervalTicks = value;
		}
	}

	/// <summary>Targets are filtered by what <paramref name="vision"/> shows the attacker's team (its last <c>compute</c>).</summary>
	public void set_vision(VisionGrid vision)
	{
		if (vision == null)
		{
			GD.PushError("TargetAcquisitionBridge.set_vision: no VisionGrid; nothing is visible.");
			_visibility.Inner = TeamVisibility.None;
			return;
		}
		_visibility.Inner = new VisionBackendVisibility(vision.Backend);
	}

	/// <summary>Every team sees every entity: for scenes without fog of war.</summary>
	public void reveal_all() => _visibility.Inner = TeamVisibility.All;

	/// <summary>
	/// Replaces the target table: parallel arrays of ids, ground positions (2D x,y; 3D x,z), teams and
	/// <c>TargetLayers</c> ids of the live entities. A missing team is -1 and a missing layer ground.
	/// </summary>
	public void set_targets(long[] ids, Vector2[] ground, int[] teams, int[] layers)
	{
		_targets.Clear();
		_index.Clear();
		int n = Math.Min(ids.Length, ground.Length);
		if (_ids.Length < n)
		{
			_ids = new long[n];
			_xs = new float[n];
			_ys = new float[n];
		}
		for (int i = 0; i < n; i++)
		{
			var team = i < teams.Length ? teams[i] : AreaDamage.NoTeam;
			var layer = i < layers.Length ? TargetLayer.FromGodot(layers[i]) : TargetLayer.Ground;
			_targets.Set(EntityId.FromGodot(ids[i]), new TargetState(new Vec2(ground[i].X, ground[i].Y), 0f, team, true, true, layer));
			_ids[i] = ids[i];
			_xs[i] = ground[i].X;
			_ys[i] = ground[i].Y;
		}
		_index.SetPositions(_ids.AsSpan(0, n), _xs.AsSpan(0, n), _ys.AsSpan(0, n));
	}

	/// <summary>
	/// Adds or reconfigures a unit. <paramref name="settings"/>: <c>stance</c> (int, <c>UnitStances.Stance</c>;
	/// default aggressive), <c>range</c> (weapon range, required), <c>target_layers</c> (int mask; default all),
	/// <c>acquisition_radius</c> (0 = weapon range), <c>leash</c>, <c>defensive_leash</c> and
	/// <c>return_tolerance</c> (world units). Returns false and reports with <c>push_error</c> on a bad dictionary.
	/// Reconfiguring keeps the unit's anchor and target.
	/// </summary>
	public bool set_unit(long id, Dictionary settings)
	{
		var entity = EntityId.FromGodot(id);
		if (!entity.IsValid || settings == null || !settings.TryGetValue("range", out var range)
			|| range.VariantType is not (Variant.Type.Float or Variant.Type.Int))
		{
			GD.PushError("TargetAcquisitionBridge.set_unit: needs a valid id and a numeric \"range\".");
			return false;
		}
		if (!TryStance(Get(settings, "stance", (int)UnitStance.Aggressive).AsInt64(), out var stance))
		{
			return false;
		}
		var profile = new AttackProfile(range.AsSingle(), 0, 0f,
			TargetLayers: TargetLayer.MaskFromGodot(Get(settings, "target_layers", (long)TargetLayerMask.All).AsInt64()));
		if (!_units.TryGetValue(entity.Packed, out var unit))
		{
			unit = new Unit(new UnitStanceState(entity, stance), profile);
			_units[entity.Packed] = unit;
		}
		unit.Profile = profile;
		unit.State.Stance = stance;
		unit.State.AcquisitionRadius = Get(settings, "acquisition_radius", 0f).AsSingle();
		unit.State.Leash = Get(settings, "leash", 0f).AsSingle();
		unit.State.DefensiveLeash = Get(settings, "defensive_leash", 0f).AsSingle();
		unit.State.ReturnTolerance = Get(settings, "return_tolerance", UnitStanceState.DefaultReturnTolerance).AsSingle();
		return true;
	}

	public bool remove_unit(long id) => _units.Remove(EntityId.FromGodot(id).Packed);

	public bool has_unit(long id) => _units.ContainsKey(EntityId.FromGodot(id).Packed);

	/// <summary>Changes a unit's stance (dropping its target). False for an unknown unit or stance.</summary>
	public bool set_stance(long id, int stance)
	{
		if (!TryUnit(id, out var unit) || !TryStance(stance, out var value))
		{
			return false;
		}
		unit.State.Stance = value;
		return true;
	}

	/// <summary>The unit's stance, or -1 for an unknown unit.</summary>
	public int get_stance(long id) => TryUnit(id, out var unit) ? (int)unit.State.Stance : -1;

	/// <summary>
	/// Sets the order a unit carries out (#340), <c>UnitStances.Order</c>: <c>NONE</c> (the stance decides),
	/// <c>ATTACK_MOVE</c> (acquire aggressively, leash from where the unit left its route, Idle means "go on with the
	/// route") or <c>HOLD</c> (hold until the next order). A change drops the target and the anchor. False for an
	/// unknown unit or mode.
	/// </summary>
	public bool set_order_mode(long id, int mode)
	{
		if (!TryUnit(id, out var unit))
		{
			return false;
		}
		if (mode is < 0 or > (int)UnitOrderMode.Hold)
		{
			GD.PushError($"TargetAcquisitionBridge: unknown order mode {mode} (UnitStances.Order: 0-2).");
			return false;
		}
		unit.State.OrderMode = (UnitOrderMode)(byte)mode;
		return true;
	}

	/// <summary>The unit's order mode (<c>UnitStances.Order</c>), or -1 for an unknown unit.</summary>
	public int get_order_mode(long id) => TryUnit(id, out var unit) ? (int)unit.State.OrderMode : -1;

	/// <summary>The unit's current target, or <c>EntityId.INVALID</c>.</summary>
	public long get_target(long id) => TryUnit(id, out var unit) ? unit.State.Target.ToGodot() : EntityId.Invalid.ToGodot();

	/// <summary>Where the unit guards and returns to; call it when an order ends.</summary>
	public bool set_anchor(long id, Vector2 ground)
	{
		if (!TryUnit(id, out var unit))
		{
			return false;
		}
		unit.State.SetAnchor(new Vec2(ground.X, ground.Y));
		return true;
	}

	/// <summary>The unit's anchor (Vector2.ZERO when it has none yet).</summary>
	public Vector2 get_anchor(long id) =>
		TryUnit(id, out var unit) && unit.State.HasAnchor ? new Vector2(unit.State.Anchor.X, unit.State.Anchor.Y) : Vector2.Zero;

	/// <summary>Reports that <paramref name="attacker"/> hit unit <paramref name="id"/>: it returns fire on the next step (see <see cref="UnitStanceState.NotifyAttacked"/>).</summary>
	public bool notify_attacked(long id, long attacker)
	{
		if (!TryUnit(id, out var unit))
		{
			return false;
		}
		unit.State.NotifyAttacked(EntityId.FromGodot(attacker));
		return true;
	}

	/// <summary>Drops the unit's target, for example when an explicit order takes over.</summary>
	public bool clear_target(long id)
	{
		if (!TryUnit(id, out var unit))
		{
			return false;
		}
		unit.State.ClearTarget();
		return true;
	}

	/// <summary>
	/// Advances every unit in the target table by one tick, in packed <c>EntityId</c> order, and returns parallel
	/// arrays: <c>ids</c> (PackedInt64Array), <c>targets</c> (PackedInt64Array, <c>EntityId.INVALID</c> for none),
	/// <c>actions</c> (PackedInt32Array, <c>UnitStances.Action</c>) and <c>move_to</c> (PackedVector2Array: the
	/// target's or the anchor's ground position for chase and return, the unit's own otherwise).
	/// </summary>
	public Dictionary step(long tick)
	{
		var ids = new List<long>(_units.Count);
		var targets = new List<long>(_units.Count);
		var actions = new List<int>(_units.Count);
		var moves = new List<Vector2>(_units.Count);
		foreach (var unit in _units.Values)
		{
			if (!_targets.TryGetTarget(unit.State.Unit, out var self))
			{
				continue;
			}
			var decision = _acquisition.Update(unit.State, new AttackerState(self.Ground, self.Height, self.Team), unit.Profile,
				unchecked((ulong)tick));
			ids.Add(unit.State.Unit.ToGodot());
			targets.Add(decision.Target.ToGodot());
			actions.Add((int)decision.Action);
			moves.Add(new Vector2(decision.MoveTo.X, decision.MoveTo.Y));
		}
		return new Dictionary
		{
			["ids"] = ids.ToArray(),
			["targets"] = targets.ToArray(),
			["actions"] = actions.ToArray(),
			["move_to"] = moves.ToArray(),
		};
	}

	private bool TryUnit(long id, out Unit unit) => _units.TryGetValue(EntityId.FromGodot(id).Packed, out unit!);

	private static bool TryStance(long value, out UnitStance stance)
	{
		if (value is < 0 or > (long)UnitStance.Passive)
		{
			GD.PushError($"TargetAcquisitionBridge: unknown stance {value} (UnitStances.Stance: 0-3).");
			stance = default;
			return false;
		}
		stance = (UnitStance)(byte)value;
		return true;
	}

	private static Variant Get(Dictionary dictionary, string key, Variant fallback) =>
		dictionary.TryGetValue(key, out var value) ? value : fallback;
}
