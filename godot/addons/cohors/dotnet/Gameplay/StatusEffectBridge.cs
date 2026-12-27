#pragma warning disable IDE1006 // Method and signal names are snake_case so GDScript can use them.
namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using Godot;
using Godot.Collections;
using Cohors.Attributes;
using Cohors.Core;

/// <summary>
/// GDScript-facing handle on one <see cref="StatusEffectSystem"/> (#389). Definitions are
/// <see cref="StatusEffectData"/> resources; modifiers go through an <see cref="AttributeSetEffectSink"/> into the
/// attribute set of the <see cref="AttributeBridge"/> given to <see cref="configure"/>, so every ending removes
/// them. C# owns stacking, timing, ordering and clean removal; GDScript reads effects as Dictionaries and listens to
/// the lifecycle signals.
/// <para>
/// Signals are emitted after the call that caused them has committed its state (modifiers already set or removed).
/// A request made from a signal handler (<see cref="apply"/>, <see cref="remove"/>, <see cref="dispel"/>,
/// <see cref="entities_destroyed"/>) is queued and runs after the current signals, in request order, as
/// <see cref="EffectContext"/> requests do in C#; it returns <c>Queued</c> (apply) or false / 0.
/// <see cref="tick"/> and <see cref="configure"/> are refused from a handler. While <see cref="configure"/> ends the
/// effects of an earlier configuration, requests from the handlers of those endings are dropped, not queued.
/// </para>
/// Entities are alive until <see cref="entities_destroyed"/> names them; entity IDs are generational, so a reused
/// index with a new generation is a new entity.
/// </summary>
[GlobalClass]
public partial class StatusEffectBridge : RefCounted
{
	/// <summary>A new instance started; <c>effect</c> is its Dictionary (see <see cref="get_effects"/>).</summary>
	[Signal] public delegate void effect_startedEventHandler(Dictionary effect);
	/// <summary>A later application refreshed the duration or added a stack.</summary>
	[Signal] public delegate void effect_refreshedEventHandler(Dictionary effect);
	/// <summary>A periodic effect reached one of its periods (start tick + k * period, the expiry tick included).</summary>
	[Signal] public delegate void effect_periodicEventHandler(Dictionary effect);
	/// <summary>An instance ended, exactly once. <c>reason</c>: Expired, Removed, Dispelled, TargetDestroyed, SourceDestroyed or Replaced.</summary>
	[Signal] public delegate void effect_endedEventHandler(Dictionary effect, string reason);

	private const int MaxTags = 64;
	private const int MaxDispatchRounds = 1024;
	private const string ClearingReason = "the bridge is being configured again; the effects of the old configuration are ending";

	private AttributeBridge? _attributes;
	private AttributeSet? _set;
	private StatusEffectSystem? _system;
	private readonly HashSet<EntityId> _destroyed = new();
	private readonly System.Collections.Generic.Dictionary<string, EffectDefinitionId> _ids = new();
	private readonly List<string> _names = new();
	private readonly System.Collections.Generic.Dictionary<string, int> _tagBits = new();
	private readonly List<EffectEvent> _events = new();
	private readonly List<Action> _pending = new();
	private bool _dispatching;
	private bool _clearing;

	/// <summary>
	/// Which configuration the bridge is on: it changes with every <see cref="configure"/>. A new configuration starts
	/// its instance IDs again, so an owner holding an instance (the suppression bridge, #453) checks it first.
	/// </summary>
	internal int Generation { get; private set; }

	/// <summary>
	/// Binds the bridge to the attribute set of <paramref name="attributes"/> (configure that bridge first) and starts
	/// empty: no definitions, no effects, tick 0. Effects of an earlier configuration are removed first, with their
	/// modifiers, and each emits <see cref="effect_ended"/> (reason Removed); what a handler requests then is dropped
	/// (<see cref="apply"/> returns <c>NotConfigured</c>), so no effect of the old configuration outlives it and the
	/// attribute set holds no modifier of this bridge afterwards. Returns "" or the reason it was refused.
	/// </summary>
	public string configure(AttributeBridge attributes)
	{
		if (_dispatching)
		{
			return "configure cannot be called from a status effect signal handler";
		}
		var set = attributes?.Set;
		if (set == null)
		{
			return "the AttributeBridge is not configured";
		}
		if (_system != null)
		{
			var all = _system.SnapshotAll();
			var ids = new EffectInstanceId[all.Length];
			for (var i = 0; i < all.Length; i++)
			{
				ids[i] = all[i].Instance;
			}
			_system.RemoveBatch(ids);
			_clearing = true;
			try
			{
				Flush();
			}
			finally
			{
				_clearing = false;
			}
		}
		_attributes = attributes;
		_set = set;
		_system = new StatusEffectSystem(new AttributeSetEffectSink(set), IsAlive);
		Generation++;
		_destroyed.Clear();
		_ids.Clear();
		_names.Clear();
		_tagBits.Clear();
		_events.Clear();
		return "";
	}

	public bool is_configured() => _system != null;

	/// <summary>
	/// Registers <paramref name="data"/> under its <c>Id</c>. Returns "" or a readable reason; a refused definition
	/// registers nothing.
	/// </summary>
	public string register_effect(StatusEffectData data)
	{
		if (data == null)
		{
			return "no StatusEffectData given";
		}
		if (_system == null || _set == null)
		{
			return "configure the bridge with an AttributeBridge before registering effects";
		}
		var name = data.Id ?? "";
		if (name.Length == 0)
		{
			return "the effect needs an id";
		}
		if (_ids.ContainsKey(name))
		{
			return $"effect '{name}' is already registered";
		}
		if (!TryParseStacking(data.Stacking, out var stacking))
		{
			return $"effect '{name}': stacking must be one of {StatusEffectData.StackingNames.Replace(",", ", ")}";
		}
		var newTags = new List<string>();
		ulong mask = 0;
		foreach (var tag in data.Tags ?? System.Array.Empty<string>())
		{
			if (string.IsNullOrEmpty(tag))
			{
				return $"effect '{name}': a tag is empty";
			}
			if (!_tagBits.TryGetValue(tag, out var bit))
			{
				var index = newTags.IndexOf(tag);
				if (index < 0)
				{
					index = newTags.Count;
					newTags.Add(tag);
				}
				bit = _tagBits.Count + index;
				if (bit >= MaxTags)
				{
					return $"effect '{name}': a bridge holds at most {MaxTags} tag names";
				}
			}
			mask |= 1UL << bit;
		}
		var modifiers = new EffectModifier[data.Modifiers?.Count ?? 0];
		for (var i = 0; i < modifiers.Length; i++)
		{
			var error = TryReadModifier(data.Modifiers![i], out modifiers[i]);
			if (error != null)
			{
				return $"effect '{name}': modifier {i}: {error}";
			}
		}
		var definition = new EffectDefinition
		{
			Id = new EffectDefinitionId(_names.Count),
			Stacking = stacking,
			DurationTicks = data.DurationTicks,
			PeriodTicks = data.PeriodTicks,
			MaxStacks = data.MaxStacks,
			OnSourceDestroyed = data.RemoveWhenSourceDestroyed ? SourceDestroyedPolicy.Remove : SourceDestroyedPolicy.Keep,
			Dispellable = data.Dispellable,
			Tags = mask,
			EmitPeriodicEvents = data.PeriodTicks > 0,
			Modifiers = modifiers,
		};
		var invalid = definition.Validate();
		if (invalid != null)
		{
			return $"effect '{name}': {invalid}";
		}
		_system.Register(definition);
		_ids[name] = definition.Id;
		_names.Add(name);
		foreach (var tag in newTags)
		{
			_tagBits[tag] = _tagBits.Count;
		}
		return "";
	}

	public bool has_definition(string effectId) => _ids.ContainsKey(effectId);

	/// <summary>
	/// Applies <paramref name="effectId"/> from <paramref name="source"/> (EntityId.INVALID for none) to
	/// <paramref name="target"/> at the current tick. Returns <c>{outcome, instance, reason}</c>: outcome is Started,
	/// Refreshed, Replaced, RejectedStacking, RejectedInvalidEntity, UnknownDefinition, NotConfigured, or Queued from a
	/// signal handler; instance is the instance started or changed (0 for none); reason is "" when applied.
	/// </summary>
	public Dictionary apply(string effectId, long target, long source)
	{
		if (_clearing)
		{
			return ApplyResult("NotConfigured", 0, ClearingReason);
		}
		if (_dispatching)
		{
			_pending.Add(() => ApplyCore(effectId, target, source));
			return ApplyResult("Queued", 0, "");
		}
		var result = ApplyCore(effectId, target, source);
		Flush();
		return result;
	}

	/// <summary>
	/// <see cref="apply"/> for a C# owner that holds what it applies (the suppression bridge, #453): runs
	/// <paramref name="done"/> with the result once the application has run, at once (before its signals), or, from a
	/// signal handler, when the queued request runs.
	/// </summary>
	internal void ApplyThen(string effectId, long target, long source, Action<Dictionary> done)
	{
		if (_clearing)
		{
			done(ApplyResult("NotConfigured", 0, ClearingReason));
			return;
		}
		if (_dispatching)
		{
			_pending.Add(() => done(ApplyCore(effectId, target, source)));
			return;
		}
		done(ApplyCore(effectId, target, source));
		Flush();
	}

	/// <summary>Removes one instance, whatever its dispel policy. False when it is not active (or the call was queued).</summary>
	public bool remove(long instance)
	{
		if (_clearing)
		{
			return false;
		}
		if (_dispatching)
		{
			_pending.Add(() => RemoveCore(instance));
			return false;
		}
		var removed = RemoveCore(instance);
		Flush();
		return removed;
	}

	/// <summary>Removes the dispellable effects on <paramref name="target"/> that carry any of <paramref name="tags"/>, in application order. Returns the count.</summary>
	public int dispel(long target, string[] tags)
	{
		if (_clearing)
		{
			return 0;
		}
		if (_dispatching)
		{
			_pending.Add(() => DispelCore(target, tags));
			return 0;
		}
		var count = DispelCore(target, tags);
		Flush();
		return count;
	}

	/// <summary>
	/// The entities are gone: every effect on them ends (TargetDestroyed), and every effect they sourced whose data
	/// says <c>RemoveWhenSourceDestroyed</c> (SourceDestroyed). Later applications to or from them are refused.
	/// Returns how many effects ended.
	/// </summary>
	public int entities_destroyed(long[] entities)
	{
		if (_clearing)
		{
			return 0;
		}
		if (_dispatching)
		{
			_pending.Add(() => DestroyCore(entities));
			return 0;
		}
		var count = DestroyCore(entities);
		Flush();
		return count;
	}

	/// <summary>
	/// Advances to <paramref name="tick"/>, one tick at a time: on each, periodic signals, then expirations, then the
	/// requests their handlers made. A tick at or before <see cref="get_current_tick"/> does nothing.
	/// </summary>
	public void tick(long tick)
	{
		if (_dispatching)
		{
			GD.PushError("StatusEffectBridge.tick cannot be called from a status effect signal handler");
			return;
		}
		if (_system == null)
		{
			return;
		}
		for (var t = _system.CurrentTick + 1; t <= tick; t++)
		{
			_system.Tick(t);
			Flush();
		}
	}

	/// <summary>The last tick processed; applications made now start at it.</summary>
	public long get_current_tick() => _system?.CurrentTick ?? 0;

	public int get_active_count() => _system?.ActiveCount ?? 0;

	/// <summary>
	/// The active effects on <paramref name="target"/> in application order, each a Dictionary: instance, effect (the
	/// id), target, source, start_tick, expires_at_tick and next_period_tick (-1 for none), remaining_ticks (-1 for
	/// no expiry) and stacks.
	/// </summary>
	public Array<Dictionary> get_effects(long target)
	{
		var list = new Array<Dictionary>();
		if (_system == null)
		{
			return list;
		}
		foreach (var snapshot in _system.SnapshotsOf(EntityId.FromGodot(target)))
		{
			list.Add(ToDictionary(snapshot));
		}
		return list;
	}

	/// <summary>One active instance as in <see cref="get_effects"/>, or an empty Dictionary.</summary>
	public Dictionary get_effect(long instance) =>
		_system != null && _system.TryGetSnapshot(new EffectInstanceId(unchecked((ulong)instance)), out var snapshot)
			? ToDictionary(snapshot)
			: new Dictionary();

	/// <summary>Whether <paramref name="target"/> has an active instance of <paramref name="effectId"/>.</summary>
	public bool has_effect(long target, string effectId)
	{
		if (_system == null || !_ids.TryGetValue(effectId, out var id))
		{
			return false;
		}
		foreach (var snapshot in _system.SnapshotsOf(EntityId.FromGodot(target)))
		{
			if (snapshot.Definition == id)
			{
				return true;
			}
		}
		return false;
	}

	// ---- Core operations (no signals) ----------------------------------------------------------------------

	private Dictionary ApplyCore(string effectId, long target, long source)
	{
		var unavailable = Unavailable();
		if (unavailable != null)
		{
			return ApplyResult("NotConfigured", 0, unavailable);
		}
		if (!_ids.TryGetValue(effectId, out var id))
		{
			return ApplyResult(nameof(EffectApplyOutcome.UnknownDefinition), 0, $"no effect '{effectId}' is registered");
		}
		var result = _system!.Apply(new EffectApplication(id, EntityId.FromGodot(source), EntityId.FromGodot(target)));
		var reason = result.Outcome switch
		{
			EffectApplyOutcome.RejectedStacking => $"'{effectId}' is already on the target and its stacking rejects another",
			EffectApplyOutcome.RejectedInvalidEntity => "the target or the source is invalid or destroyed",
			_ => "",
		};
		return ApplyResult(result.Outcome.ToString(), unchecked((long)result.Instance.Value), reason);
	}

	private bool RemoveCore(long instance) =>
		Unavailable() == null && _system!.Remove(new EffectInstanceId(unchecked((ulong)instance)));

	private int DispelCore(long target, string[] tags)
	{
		if (Unavailable() != null)
		{
			return 0;
		}
		ulong mask = 0;
		foreach (var tag in tags ?? System.Array.Empty<string>())
		{
			if (tag != null && _tagBits.TryGetValue(tag, out var bit))
			{
				mask |= 1UL << bit;
			}
		}
		return mask == 0 ? 0 : _system!.Dispel(EntityId.FromGodot(target), mask);
	}

	private int DestroyCore(long[] entities)
	{
		var ids = new EntityId[entities?.Length ?? 0];
		for (var i = 0; i < ids.Length; i++)
		{
			ids[i] = EntityId.FromGodot(entities![i]);
			_destroyed.Add(ids[i]);
		}
		return _system == null || _set == null || !ReferenceEquals(_attributes?.Set, _set) ? 0 : _system.OnEntitiesDestroyed(ids);
	}

	/// <summary>null when effects can change, else why not: the sink writes into the set this bridge was configured with.</summary>
	private string? Unavailable()
	{
		if (_system == null)
		{
			return "configure the bridge with an AttributeBridge first";
		}
		if (!ReferenceEquals(_attributes?.Set, _set))
		{
			return "the AttributeBridge was configured again; configure this bridge again";
		}
		return null;
	}

	private bool IsAlive(EntityId id) => id.IsValid && !_destroyed.Contains(id);

	// ---- Signals -------------------------------------------------------------------------------------------

	/// <summary>
	/// Emits the committed transitions, then runs the requests their handlers queued, and repeats until both are
	/// empty. A runaway chain of requests is reported and dropped instead of looping forever.
	/// </summary>
	private void Flush()
	{
		if (_system == null)
		{
			return;
		}
		_dispatching = true;
		try
		{
			for (var round = 0; ; round++)
			{
				_system.DrainEvents(_events);
				if (_events.Count == 0 && _pending.Count == 0)
				{
					return;
				}
				if (round >= MaxDispatchRounds)
				{
					GD.PushError($"StatusEffectBridge: signal handlers kept requesting effects for {MaxDispatchRounds} rounds; possible cycle, {_pending.Count} requests dropped");
					_pending.Clear();
					_events.Clear();
					return;
				}
				var events = _events.ToArray();
				_events.Clear();
				foreach (var e in events)
				{
					Emit(e);
				}
				var requests = _pending.ToArray();
				_pending.Clear();
				foreach (var request in requests)
				{
					request();
				}
			}
		}
		finally
		{
			_dispatching = false;
		}
	}

	private void Emit(in EffectEvent e)
	{
		var effect = ToDictionary(e.Snapshot);
		switch (e.Kind)
		{
			case EffectEventKind.Started:
				EmitSignal(SignalName.effect_started, effect);
				break;
			case EffectEventKind.Refreshed:
				EmitSignal(SignalName.effect_refreshed, effect);
				break;
			case EffectEventKind.Periodic:
				EmitSignal(SignalName.effect_periodic, effect);
				break;
			case EffectEventKind.Ended:
				EmitSignal(SignalName.effect_ended, effect, e.Reason.ToString());
				break;
		}
	}

	// ---- Data ----------------------------------------------------------------------------------------------

	private Dictionary ToDictionary(in EffectSnapshot s)
	{
		var now = _system?.CurrentTick ?? 0;
		return new Dictionary
		{
			["instance"] = unchecked((long)s.Instance.Value),
			["effect"] = s.Definition.Value >= 0 && s.Definition.Value < _names.Count ? _names[s.Definition.Value] : "",
			["target"] = s.Target.ToGodot(),
			["source"] = s.Source.ToGodot(),
			["start_tick"] = s.StartTick,
			["expires_at_tick"] = s.ExpiresAtTick == StatusEffectSystem.NoExpiry ? -1L : s.ExpiresAtTick,
			["next_period_tick"] = s.NextPeriodTick == StatusEffectSystem.NoExpiry ? -1L : s.NextPeriodTick,
			["remaining_ticks"] = s.ExpiresAtTick == StatusEffectSystem.NoExpiry ? -1L : Math.Max(s.ExpiresAtTick - now, 0L),
			["stacks"] = s.Stacks,
		};
	}

	private static Dictionary ApplyResult(string outcome, long instance, string reason) =>
		new() { ["outcome"] = outcome, ["instance"] = instance, ["reason"] = reason };

	private static bool TryParseStacking(string? name, out StackingPolicy policy)
	{
		policy = name switch
		{
			"independent" => StackingPolicy.Independent,
			"refresh_duration" => StackingPolicy.RefreshDuration,
			"replace" => StackingPolicy.Replace,
			"bounded_stack" => StackingPolicy.BoundedStack,
			"reject" => StackingPolicy.Reject,
			_ => 0,
		};
		return policy != 0;
	}

	private string? TryReadModifier(Dictionary d, out EffectModifier modifier)
	{
		modifier = default;
		if (d == null)
		{
			return "is empty";
		}
		if (!d.TryGetValue("attribute", out var key) || key.VariantType is not (Variant.Type.String or Variant.Type.StringName))
		{
			return "needs an 'attribute' key naming an attribute";
		}
		if (!_set!.Registry.TryGetId(key.AsString(), out var attribute))
		{
			return $"unknown attribute '{key.AsString()}'";
		}
		var op = d.TryGetValue("op", out var opValue) && opValue.VariantType == Variant.Type.Int ? opValue.AsInt32() : -1;
		if (op is < 0 or > (int)ModifierOp.Override)
		{
			return "'op' must be 0 (add), 1 (multiply) or 2 (override)";
		}
		if (!d.TryGetValue("value", out var value) || value.VariantType is not (Variant.Type.Float or Variant.Type.Int)
			|| !float.IsFinite(value.AsSingle()))
		{
			return "'value' must be a finite number";
		}
		var priority = 0;
		if (d.TryGetValue("priority", out var p))
		{
			if (p.VariantType != Variant.Type.Int)
			{
				return "'priority' must be an int";
			}
			priority = p.AsInt32();
		}
		modifier = new EffectModifier(attribute.Value, op, value.AsSingle(), priority);
		return null;
	}
}
