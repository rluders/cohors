namespace Cohors.Combat;

using Godot;
using Godot.Collections;
using Cohors.Core;
using Cohors.Movement;

/// <summary>
/// GDScript-facing handle on one <see cref="AreaDamage"/> (#341). The host pushes the target table as data
/// (<see cref="set_targets"/>, usually once per tick) and calls <see cref="apply"/>; damage leaves through the
/// <c>damage_sink</c> callable, the same shape as the projectile one:
/// <c>func(target: int, amount: int, source: int, damage_type: StringName) -> int</c> returning the health
/// removed (a <c>DamageableComponent.apply_damage</c> with <c>DamageSource.AREA</c>). Nothing here holds a Node.
/// </summary>
/// <remarks>
/// The area dictionary (<see cref="apply"/>, <c>ProjectileData</c> blasts): <c>radius</c> (float, required),
/// <c>falloff</c> (<c>"none"</c>, <c>"linear"</c> or <c>"curve"</c>; default none), <c>curve</c>
/// (<c>PackedFloat32Array</c> of multipliers from the centre to the edge, for <c>"curve"</c>), <c>teams</c>
/// (<c>"enemies"</c> or <c>"all"</c>; default enemies), <c>target_layers</c> (int mask, default all) and
/// <c>max_targets</c> (int, 0 = unlimited). Distances are measured to the nearest point of each target's extent
/// (<see cref="set_target_extents"/>, #447). An invalid dictionary is reported with <c>push_error</c> and hits nothing.
/// Calling <see cref="apply"/> from inside the damage sink is refused (<c>push_error</c>): defer chained explosions.
/// </remarks>
[GlobalClass]
public partial class AreaDamageBridge : RefCounted
{
	private sealed class CallableSink : IProjectileDamageSink
	{
		public Callable Callable;
		public bool IsSet;
		public readonly System.Collections.Generic.List<StringName> TypeNames = new() { new StringName("") };

		public int Apply(in DamageRequest request)
		{
			if (!IsSet)
			{
				return 0;
			}
			return Callable.Call(request.Target.ToGodot(), request.Amount, request.Attacker.ToGodot(),
				TypeNames[request.Type.Value]).AsInt32();
		}
	}

	private readonly AreaTargetTable _targets = new();
	private readonly System.Collections.Generic.List<EntityId> _ids = new();
	private readonly CallableSink _sink = new();
	private readonly AreaDamage _area;
	private readonly System.Collections.Generic.Dictionary<StringName, DamageTypeId> _typeIds = new();
	private bool _applying;

	public AreaDamageBridge()
	{
		_area = new AreaDamage(_targets, _sink);
	}

	/// <summary>Live targets in the table.</summary>
	public int count => _targets.Count;

	/// <summary>
	/// Where damage goes: <c>func(target: int, amount: int, source: int, damage_type: StringName) -> int</c>, the
	/// health removed. It must be a bound method (<c>damage_system.apply_damage</c>): a GDScript lambda, or a callable
	/// without a valid object, cannot be called later, so it is refused (<c>push_error</c>, false) and the previous
	/// sink stays (#492).
	/// </summary>
	public bool set_damage_sink(Callable sink)
	{
		if (!BoundCallable.Check(sink, "AreaDamageBridge.set_damage_sink", "damage sink", "damage_system.apply_damage"))
		{
			return false;
		}
		_sink.Callable = sink;
		_sink.IsSet = true;
		return true;
	}

	/// <summary>
	/// Replaces the target table: parallel arrays of ids, ground positions (2D x,y; 3D x,z), teams,
	/// <c>TargetLayers</c> ids and heights (3D y, #353). A missing team is -1, a missing layer ground and a missing
	/// height 0 (2D passes an empty array); an id not in the table is not hit. Every target is a point until
	/// <see cref="set_target_extents"/> gives it an extent.
	/// </summary>
	public void set_targets(long[] ids, Vector2[] ground, int[] teams, int[] layers, float[] heights)
	{
		_targets.Clear();
		_ids.Clear();
		int n = System.Math.Min(ids.Length, ground.Length);
		for (int i = 0; i < n; i++)
		{
			var team = i < teams.Length ? teams[i] : AreaDamage.NoTeam;
			var layer = i < layers.Length ? TargetLayer.FromGodot(layers[i]) : TargetLayer.Ground;
			var height = i < heights.Length ? heights[i] : 0f;
			var id = EntityId.FromGodot(ids[i]);
			_targets.Set(id, new TargetState(new Vec2(ground[i].X, ground[i].Y), height, team, true, true, layer));
			_ids.Add(id);
		}
	}

	/// <summary>
	/// Gives the targets of the last <see cref="set_targets"/> their extents (#447), parallel to its ids, as
	/// <c>TargetAcquisitionBridge.set_target_extents</c> does: <paramref name="radii"/> (a unit's radius) and
	/// <paramref name="sizes"/> (a footprint rectangle, full width and depth, aligned with the ground axes), in world
	/// units (<c>TargetExtents.radius_of</c> / <c>size_of</c>). The radius check, the falloff, the cap and the reported
	/// distance then use the distance to the nearest point of each extent, 0 inside it; this covers the blasts of a
	/// <see cref="ProjectileSimulationBridge"/> routed here. Missing entries are points; <see cref="set_targets"/>
	/// resets every extent, so call this after it on every step.
	/// </summary>
	public void set_target_extents(float[] radii, Vector2[] sizes)
	{
		for (int i = 0; i < _ids.Count; i++)
		{
			var id = _ids[i];
			if (!_targets.TryGetTarget(id, out var state))
			{
				continue;
			}
			var extent = AttackBridge.Extent(i < radii.Length ? radii[i] : 0f, i < sizes.Length ? sizes[i] : Vector2.Zero);
			_targets.Set(id, state with { Extent = extent });
		}
	}

	/// <summary>
	/// Applies <paramref name="damage"/> raw damage of <paramref name="damageType"/> (&amp;"" = untyped) around
	/// <paramref name="center"/> at <paramref name="height"/> (3D y; 0 in 2D), shaped by <paramref name="area"/> (see the
	/// class remarks); distances are 3D, so a blast at ground level does not reach a target high above it. Returns the hits in
	/// application order (<see cref="EntityId"/> order): dictionaries with <c>target</c>, <c>distance</c>,
	/// <c>raw</c> (after falloff) and <c>applied</c>.
	/// </summary>
	public Array<Dictionary> apply(long source, int sourceTeam, Vector2 center, float height, int damage, StringName damageType,
		Dictionary area)
	{
		if (!TryParseArea(area, out var effect))
		{
			return new Array<Dictionary>();
		}
		return Apply(new AreaDamageRequest(EntityId.FromGodot(source), sourceTeam, new Vec2(center.X, center.Y), damage,
			TypeIdOf(damageType), effect, height));
	}

	/// <summary>The projectile bridge's blasts: <paramref name="request"/> with its damage type given by name.</summary>
	internal AreaDamageResult ApplyNamed(in AreaDamageRequest request, StringName damageType)
	{
		var hits = Apply(request with { DamageType = TypeIdOf(damageType) });
		int total = 0;
		foreach (var hit in hits)
		{
			total += hit["applied"].AsInt32();
		}
		return new AreaDamageResult(hits.Count, total);
	}

	private Array<Dictionary> Apply(in AreaDamageRequest request)
	{
		var result = new Array<Dictionary>();
		if (_applying)
		{
			// The hits of a nested call would interleave with this one's; a sink that chains an explosion defers it.
			GD.PushError("AreaDamageBridge: apply was called from its own damage sink; defer chained area damage (call_deferred).");
			return result;
		}
		_applying = true;
		try
		{
			_area.Apply(request);
			foreach (var hit in _area.HitEvents)
			{
				result.Add(new Dictionary
				{
					["target"] = hit.Target.ToGodot(),
					["distance"] = hit.Distance,
					["raw"] = hit.Raw,
					["applied"] = hit.Applied,
				});
			}
		}
		finally
		{
			_area.ClearEvents();
			_applying = false;
		}
		return result;
	}

	/// <summary>Reads an area dictionary; reports a bad one with <c>push_error</c>.</summary>
	internal static bool TryParseArea(Dictionary area, out AreaEffect effect)
	{
		effect = default;
		if (area == null || !area.TryGetValue("radius", out var radiusValue)
			|| radiusValue.VariantType is not (Variant.Type.Float or Variant.Type.Int))
		{
			GD.PushError("AreaDamageBridge: the area needs a numeric \"radius\".");
			return false;
		}
		var falloff = Get(area, "falloff", "none").AsString() switch
		{
			"none" => (AreaFalloff?)AreaFalloff.None,
			"linear" => AreaFalloff.Linear,
			"curve" => AreaFalloff.Curve,
			_ => null,
		};
		if (falloff == null)
		{
			GD.PushError($"AreaDamageBridge: unknown falloff \"{area["falloff"]}\" (none, linear, curve).");
			return false;
		}
		AreaFalloffCurve? curve = null;
		if (falloff == AreaFalloff.Curve)
		{
			var samples = Get(area, "curve", new float[0]).AsFloat32Array();
			try
			{
				curve = new AreaFalloffCurve(samples);
			}
			catch (System.ArgumentException e)
			{
				GD.PushError($"AreaDamageBridge: bad falloff curve: {e.Message}");
				return false;
			}
		}
		var teams = Get(area, "teams", "enemies").AsString() switch
		{
			"enemies" => (AreaTeamFilter?)AreaTeamFilter.EnemiesOnly,
			"all" => AreaTeamFilter.All,
			_ => null,
		};
		if (teams == null)
		{
			GD.PushError($"AreaDamageBridge: unknown teams \"{area["teams"]}\" (enemies, all).");
			return false;
		}
		effect = new AreaEffect(
			radiusValue.AsSingle(),
			falloff.Value,
			curve,
			teams.Value,
			TargetLayer.MaskFromGodot(Get(area, "target_layers", (long)TargetLayerMask.All).AsInt64()),
			Get(area, "max_targets", 0).AsInt32());
		return true;
	}

	private static Variant Get(Dictionary dictionary, string key, Variant fallback) =>
		dictionary.TryGetValue(key, out var value) ? value : fallback;

	// Names become small ids in first-seen order; the sink maps them back. Only this bridge reads them.
	private DamageTypeId TypeIdOf(StringName name)
	{
		if (name == null || name.IsEmpty)
		{
			return DamageTypeId.Untyped;
		}
		if (!_typeIds.TryGetValue(name, out var id))
		{
			if (_sink.TypeNames.Count > ushort.MaxValue)
			{
				GD.PushWarning($"AreaDamageBridge: too many damage type names; \"{name}\" is untyped.");
				return DamageTypeId.Untyped;
			}
			id = new DamageTypeId((ushort)_sink.TypeNames.Count);
			_sink.TypeNames.Add(name);
			_typeIds[name] = id;
		}
		return id;
	}
}
