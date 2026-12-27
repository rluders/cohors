#pragma warning disable IDE1006 // Method, property and signal names are snake_case so GDScript can use them.
namespace Cohors.Combat;

using System;
using System.Collections.Generic;
using Godot;
using Cohors.Core;
using Cohors.Gameplay;
using NumVector3 = System.Numerics.Vector3;

/// <summary>
/// GDScript-facing handle on one <see cref="SuppressionField"/> (#453): suppression from incoming fire, a value
/// from 0 to 1 per tracked entity. Tracking is opt-in (<see cref="track"/>); the host pushes positions as data
/// (<see cref="set_positions"/>, simulation space: <c>Vector3(x, height, z)</c>, 2D passes <c>(x, 0, y)</c>) and
/// steps it on its fixed tick (<see cref="step"/>). Fire arrives from weapons (<c>AttackComponent.suppression</c>,
/// <c>ProjectileData.suppression</c> through <see cref="ProjectileSimulationBridge.set_suppression"/>) or from
/// <see cref="report_shot"/> and <see cref="report_impact"/>.
/// <para>
/// Each threshold (<see cref="add_threshold"/>) can name a status effect of the <see cref="StatusEffectBridge"/>
/// given to <see cref="set_status_effects"/>: it is applied when an entity enters the threshold and removed when it
/// leaves it (recovery, <see cref="untrack"/> or <see cref="entities_destroyed"/>), so the game decides what being
/// suppressed means. Give such effects a duration of 0 (until removed). The effect is applied or removed first, then
/// <c>threshold_entered</c> or <c>threshold_exited</c> is emitted, except from a status effect signal handler (below).
/// A call made from a handler runs at once; the signals it causes follow the current ones. Only the instance
/// suppression started (or replaced) is removed: an effect that was already on the entity (refreshed, or a rejected
/// stack) belongs to the game and stays.
/// </para>
/// <para>
/// When fire is reported (or the bridge stepped, or an entity untracked) from a <see cref="StatusEffectBridge"/>
/// signal handler, that bridge queues the effect change, so the order flips: <c>threshold_entered</c> is emitted
/// before the effect starts, and <c>threshold_exited</c> while the effect is still active. The queued changes run
/// once the status effect handlers return: an effect is removed at once if the entity left the threshold before it
/// started, and kept if the entity also entered it again. A <see cref="StatusEffectBridge.configure"/> ends the
/// effects held through that bridge; suppression then removes nothing of the new configuration.
/// </para>
/// </summary>
[GlobalClass]
public partial class SuppressionBridge : RefCounted
{
	/// <summary><c>entity</c> reached the threshold named <c>threshold</c>.</summary>
	[Signal] public delegate void threshold_enteredEventHandler(long entity, StringName threshold);
	/// <summary><c>entity</c> left the threshold named <c>threshold</c>: it recovered, or it was untracked (death).</summary>
	[Signal] public delegate void threshold_exitedEventHandler(long entity, StringName threshold);

	private sealed class CallableModifier : ISuppressionHitModifier
	{
		public Callable Callable;

		public float Multiplier(EntityId entity, in FireReport report) =>
			Callable.Call(entity.ToGodot(), report.Source.ToGodot(),
				new Vector3(report.Impact.X, report.Impact.Y, report.Impact.Z)).AsSingle();
	}

	// Lets the projectile bridge hand its reports over and still get the signals out.
	private sealed class Sink : ISuppressionSink
	{
		public SuppressionBridge Owner = null!;

		public void Report(in FireReport report) => Owner.Submit(report);
	}

	private readonly SuppressionField _field = new();
	private readonly CallableModifier _modifier = new();
	private readonly Sink _sink = new();
	private readonly List<StringName> _names = new();
	private readonly List<string> _effectIds = new();
	// The effect suppression holds for an entity in a threshold, with the bridge it was applied through and that
	// bridge's configuration (a configuration starts its instance IDs again). Instance 0 while that bridge has the
	// application queued.
	private sealed class Held
	{
		public StatusEffectBridge Bridge = null!;
		public int Generation;
		public long Instance;

		public bool SameBridge(Held other) => ReferenceEquals(Bridge, other.Bridge) && Generation == other.Generation;

		// Removes an instance of this record's bridge, unless the bridge was configured again since (the instance
		// ended then, and its ID may name another effect now).
		public void Remove(long instance)
		{
			if (instance != 0 && Bridge.Generation == Generation)
			{
				Bridge.remove(instance);
			}
		}
	}

	private readonly Dictionary<(EntityId, int), Held> _held = new();
	private StatusEffectBridge? _effects;
	private bool _dispatching;

	public SuppressionBridge()
	{
		_sink.Owner = this;
	}

	internal ISuppressionSink AsSink => _sink;

	/// <summary>Tracked entities.</summary>
	public int tracked_count => _field.Count;

	/// <summary>Seconds without fire before the value starts to fall (>= 0; 2 by default).</summary>
	public float recovery_delay
	{
		get => _field.RecoveryDelay;
		set
		{
			if (!float.IsFinite(value) || value < 0f)
			{
				GD.PushError("SuppressionBridge: recovery_delay must be finite and >= 0.");
				return;
			}
			_field.RecoveryDelay = value;
		}
	}

	/// <summary>How much the value falls per second once it recovers (>= 0; 0.25 by default).</summary>
	public float recovery_rate
	{
		get => _field.RecoveryRate;
		set
		{
			if (!float.IsFinite(value) || value < 0f)
			{
				GD.PushError("SuppressionBridge: recovery_rate must be finite and >= 0.");
				return;
			}
			_field.RecoveryRate = value;
		}
	}

	/// <summary>Fire from an entity's own team suppresses it too. Off by default: only enemy fire counts.</summary>
	public bool friendly_fire
	{
		get => _field.CountsFriendlyFire;
		set => _field.CountsFriendlyFire = value;
	}

	/// <summary>
	/// Adds a threshold named <paramref name="name"/>: entered at <paramref name="enter"/> (0 &lt; enter &lt;= 1) or above,
	/// left at <paramref name="exit"/> (0 &lt;= exit &lt; enter) or below. <paramref name="effect"/> is the id of a
	/// status effect to hold while an entity is in it, or "" for none. Returns false (with <c>push_error</c>) for a bad
	/// or duplicate threshold, and for an effect another threshold already holds (one instance cannot be held twice).
	/// </summary>
	public bool add_threshold(StringName name, float enter, float exit, string effect)
	{
		effect ??= "";
		if (effect.Length > 0 && _effectIds.Contains(effect))
		{
			GD.PushError($"SuppressionBridge.add_threshold: the effect \"{effect}\" is already held by another threshold.");
			return false;
		}
		try
		{
			_field.AddThreshold(name.ToString(), enter, exit);
		}
		catch (Exception e) when (e is ArgumentException or InvalidOperationException)
		{
			GD.PushError($"SuppressionBridge.add_threshold: {e.Message}");
			return false;
		}
		_names.Add(name);
		_effectIds.Add(effect);
		return true;
	}

	/// <summary>The threshold names, in the order they were added.</summary>
	public Godot.Collections.Array<StringName> get_threshold_names() => new(_names);

	/// <summary>
	/// Where threshold effects are applied; null applies none (the signals still fire). An effect already held is
	/// removed through the bridge that applied it, even after this changes.
	/// </summary>
	public void set_status_effects(StatusEffectBridge effects) => _effects = effects;

	/// <summary>
	/// The game's per-hit multiplier, for example cover: <c>func(entity: int, source: int, impact: Vector3) -> float</c>,
	/// called once for each entity a report reaches. 0 or less leaves the entity untouched. It must be a bound method
	/// (<c>cover.suppression_multiplier</c>): a GDScript lambda does not survive being kept on the C# side, so it is
	/// refused (<c>push_error</c>, false) and the previous multiplier stays.
	/// </summary>
	public bool set_hit_multiplier(Callable multiplier)
	{
		if (multiplier.Target is null || multiplier.Method.IsEmpty)
		{
			GD.PushError("SuppressionBridge.set_hit_multiplier: the multiplier must be a bound method (object.method), not a lambda.");
			return false;
		}
		_modifier.Callable = multiplier;
		_field.HitModifier = _modifier;
		return true;
	}

	/// <summary>Drops the hit multiplier: every hit counts in full.</summary>
	public void clear_hit_multiplier() => _field.HitModifier = null;

	/// <summary>
	/// Starts tracking <paramref name="id"/> at 0 on <paramref name="team"/> (-1 for none). <paramref name="resistance"/>
	/// multiplies every hit: 1 in full, 0 never suppressed (vehicles, buildings). False for an invalid or tracked id,
	/// or a negative resistance.
	/// </summary>
	public bool track(long id, int team, float resistance) => _field.Track(EntityId.FromGodot(id), team, resistance);

	/// <summary>Stops tracking <paramref name="id"/>: it leaves its thresholds (effects removed, signals emitted).</summary>
	public bool untrack(long id)
	{
		bool removed = _field.Untrack(EntityId.FromGodot(id));
		Flush();
		return removed;
	}

	/// <summary>The entities died: each tracked one is untracked, in <c>EntityId</c> order. Returns how many were tracked.</summary>
	public int entities_destroyed(long[] ids)
	{
		var sorted = new EntityId[ids.Length];
		for (int i = 0; i < ids.Length; i++)
		{
			sorted[i] = EntityId.FromGodot(ids[i]);
		}
		Array.Sort(sorted, (a, b) => a.Packed.CompareTo(b.Packed));
		int count = 0;
		foreach (var id in sorted)
		{
			if (_field.Untrack(id))
			{
				count++;
			}
		}
		Flush();
		return count;
	}

	public bool is_tracked(long id) => _field.IsTracked(EntityId.FromGodot(id));

	public bool set_resistance(long id, float resistance) => _field.SetResistance(EntityId.FromGodot(id), resistance);

	public float get_resistance(long id) => _field.ResistanceOf(EntityId.FromGodot(id));

	/// <summary>Moves tracked entities: parallel arrays of ids and positions. Untracked ids are skipped.</summary>
	public void set_positions(long[] ids, Vector3[] positions)
	{
		int n = Math.Min(ids.Length, positions.Length);
		for (int i = 0; i < n; i++)
		{
			var p = positions[i];
			_field.SetPosition(EntityId.FromGodot(ids[i]), new NumVector3(p.X, p.Y, p.Z));
		}
	}

	/// <summary>
	/// A shot from <paramref name="source"/> on <paramref name="sourceTeam"/> (-1 for none) at <paramref name="target"/>,
	/// landing at <paramref name="impact"/>: the target and every entity within <paramref name="radius"/> of the impact
	/// gain <paramref name="amount"/>, scaled by resistance and the hit multiplier. Returns how many it suppressed.
	/// </summary>
	public int report_shot(long source, int sourceTeam, long target, Vector3 impact, float amount, float radius) =>
		Submit(new FireReport(EntityId.FromGodot(source), sourceTeam, EntityId.FromGodot(target),
			new NumVector3(impact.X, impact.Y, impact.Z), amount, radius));

	/// <summary>Like <see cref="report_shot"/> with no target: a miss, an impact on the ground or a blast.</summary>
	public int report_impact(long source, int sourceTeam, Vector3 impact, float amount, float radius) =>
		report_shot(source, sourceTeam, EntityId.Invalid.ToGodot(), impact, amount, radius);

	/// <summary>Advances recovery by <paramref name="dt"/> seconds; call it on the fixed tick.</summary>
	public void step(double dt)
	{
		_field.Step((float)dt);
		Flush();
	}

	/// <summary>The suppression of <paramref name="id"/>, 0 to 1 (0 when untracked): the HUD read.</summary>
	public float get_suppression(long id) => _field.ValueOf(EntityId.FromGodot(id));

	/// <summary>Whether <paramref name="id"/> is in the threshold named <paramref name="threshold"/>.</summary>
	public bool is_in(long id, StringName threshold) => _field.IsIn(EntityId.FromGodot(id), _names.IndexOf(threshold));

	/// <summary>The thresholds <paramref name="id"/> is in, in the order they were added.</summary>
	public Godot.Collections.Array<StringName> get_thresholds(long id)
	{
		var result = new Godot.Collections.Array<StringName>();
		var entity = EntityId.FromGodot(id);
		for (int t = 0; t < _names.Count; t++)
		{
			if (_field.IsIn(entity, t))
			{
				result.Add(_names[t]);
			}
		}
		return result;
	}

	private int Submit(in FireReport report)
	{
		int affected = _field.Apply(report);
		Flush();
		return affected;
	}

	// Applies or removes each threshold's effect, then emits its signal, in event order. A handler's own calls add
	// events to the same list; the running loop reaches them.
	private void Flush()
	{
		if (_dispatching)
		{
			return;
		}
		_dispatching = true;
		try
		{
			for (int i = 0; i < _field.Events.Count; i++)
			{
				var e = _field.Events[i];
				if (e.Entered)
				{
					ApplyEffect(e.Entity, e.Threshold);
					EmitSignal(SignalName.threshold_entered, e.Entity.ToGodot(), _names[e.Threshold]);
				}
				else
				{
					RemoveEffect(e.Entity, e.Threshold);
					EmitSignal(SignalName.threshold_exited, e.Entity.ToGodot(), _names[e.Threshold]);
				}
			}
		}
		finally
		{
			_field.ClearEvents();
			_dispatching = false;
		}
	}

	private void ApplyEffect(EntityId entity, int threshold)
	{
		string effect = _effectIds[threshold];
		var bridge = _effects;
		if (bridge == null || effect.Length == 0)
		{
			return;
		}
		var key = (entity, threshold);
		var held = new Held { Bridge = bridge, Generation = bridge.Generation };
		_held[key] = held;
		bridge.ApplyThen(effect, entity.ToGodot(), EntityId.Invalid.ToGodot(), result => Applied(key, held, effect, result));
	}

	// The application ran (at once, or later when it was queued). The entity may have left the threshold and entered
	// it again before a queued application ran: the newer record for the key then takes over the instance this one
	// started, since its own application finds the effect already there.
	private void Applied((EntityId Entity, int Threshold) key, Held held, string effect, Godot.Collections.Dictionary result)
	{
		string outcome = result["outcome"].AsString();
		long instance = result.TryGetValue("instance", out var value) ? value.AsInt64() : 0;
		bool started = instance != 0 && outcome is ("Started" or "Replaced");
		bool current = _held.TryGetValue(key, out var now) && ReferenceEquals(now, held);
		if (!started)
		{
			// Refreshed or RejectedStacking: the effect is already on the entity, put there by the game, or by an
			// earlier entry whose instance this record took over; either way it stays as it is.
			if (current && held.Instance == 0)
			{
				_held.Remove(key);
			}
			if (outcome is not ("Refreshed" or "RejectedStacking"))
			{
				GD.PushWarning($"SuppressionBridge: status effect \"{effect}\" was not applied to {key.Entity}: {outcome}.");
			}
			return;
		}
		if (current)
		{
			if (held.Instance != instance)
			{
				held.Remove(held.Instance);  // the one taken over from an earlier entry; this application started another
			}
			held.Instance = instance;
		}
		else if (now != null && now.Instance == 0 && now.SameBridge(held))
		{
			now.Instance = instance;  // queued, and the entity left the threshold and entered it again before it ran
		}
		else
		{
			held.Remove(instance);  // queued, and the entity left the threshold before it ran
		}
	}

	private void RemoveEffect(EntityId entity, int threshold)
	{
		if (_held.Remove((entity, threshold), out var held))
		{
			held.Remove(held.Instance);
		}
	}
}
