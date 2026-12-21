namespace RTSFramework.Gameplay;

using System;
using System.Collections.Generic;
using RTSFramework.Core;

/// <summary>A stable effect definition key (M10-03). The game authors the number and keeps it across versions and saves.</summary>
public readonly record struct EffectDefinitionId(int Value)
{
	public static readonly EffectDefinitionId None = new(-1);
	public bool IsNone => Value < 0;
	public override string ToString() => IsNone ? "none" : Value.ToString();
}

/// <summary>A runtime effect instance's identity: issued in increasing order, never reused. 0 is invalid. Order of IDs is application order.</summary>
public readonly record struct EffectInstanceId(ulong Value)
{
	public static readonly EffectInstanceId Invalid = new(0);
	public bool IsValid => Value != 0;
	public override string ToString() => IsValid ? $"fx{Value}" : "invalid";
}

/// <summary>An instance's lifecycle state. <see cref="Expired"/> and <see cref="Removed"/> are terminal and only ever seen in an end event's snapshot.</summary>
public enum EffectState : byte
{
	Active = 0,
	Expired,
	Removed,
}

/// <summary>What happens when an effect is applied to a target that already has an instance of the same definition. Every definition picks one; there is no default.</summary>
public enum StackingPolicy : byte
{
	/// <summary>Every application is its own instance with its own clock.</summary>
	Independent = 1,
	/// <summary>The existing instance keeps its identity, source and cadence; only its expiry moves to now + duration.</summary>
	RefreshDuration,
	/// <summary>The existing instance ends (<see cref="EffectEndReason.Replaced"/>) and a new instance with the new source starts.</summary>
	Replace,
	/// <summary>One instance counts stacks up to <see cref="EffectDefinition.MaxStacks"/>, each application refreshes the duration. At the cap the duration is still refreshed and the count stays.</summary>
	BoundedStack,
	/// <summary>The new application is rejected; the existing instance is untouched.</summary>
	Reject,
}

/// <summary>What happens to an effect when its source entity is destroyed.</summary>
public enum SourceDestroyedPolicy : byte
{
	/// <summary>The effect stays; the source ID is kept for attribution only.</summary>
	Keep = 0,
	Remove,
}

/// <summary>Why an instance ended.</summary>
public enum EffectEndReason : byte
{
	None = 0,
	/// <summary>The duration ran out.</summary>
	Expired,
	/// <summary>Removed by the host, by <see cref="StatusEffectSystem.Remove"/>.</summary>
	Removed,
	/// <summary>Removed by <see cref="StatusEffectSystem.Dispel"/>.</summary>
	Dispelled,
	/// <summary>The target was destroyed.</summary>
	TargetDestroyed,
	/// <summary>The source was destroyed and the definition says <see cref="SourceDestroyedPolicy.Remove"/>.</summary>
	SourceDestroyed,
	/// <summary>A newer application replaced it under <see cref="StackingPolicy.Replace"/>.</summary>
	Replaced,
}

/// <summary>One modifier an effect contributes while active. The meaning of <see cref="Attribute"/> and <see cref="Op"/> belongs to the sink (M10-01: <c>AttributeId</c> and <c>ModifierOp</c>).</summary>
public readonly record struct EffectModifier(int Attribute, int Op, float Value, int Priority = 0);

/// <summary>
/// The injected capability that owns modifier state (the M10-01 <c>AttributeSet</c> adapter in a game). The effect system
/// never evaluates attributes itself. Implementations key everything by the instance, so removal is idempotent.
/// </summary>
public interface IEffectModifierSink
{
	/// <summary>Replaces every modifier of <paramref name="instance"/> with <paramref name="modifiers"/> applied for <paramref name="stacks"/> stacks on <paramref name="target"/>, expiring at <paramref name="expiresAtTick"/> (<see cref="StatusEffectSystem.NoExpiry"/> = until removed).</summary>
	void Set(EffectInstanceId instance, EntityId target, EntityId source, IReadOnlyList<EffectModifier> modifiers, int stacks, long expiresAtTick);

	/// <summary>Removes every modifier of <paramref name="instance"/>. Removing an unknown instance is a no-op.</summary>
	void Remove(EffectInstanceId instance);
}

/// <summary>Optional host policy: refuses applications (game-specific immunities live here, not in the framework).</summary>
public interface IEffectImmunityPolicy
{
	bool IsImmune(EntityId target, EffectDefinition definition);
}

/// <summary>
/// An immutable effect definition: stable id, tick-based timings, explicit stacking, and the policies for dispel,
/// transfer and source destruction. Gameplay meaning lives in <see cref="Modifiers"/> (through the sink), the
/// handler, and the opaque <see cref="Payload"/>.
/// </summary>
public sealed record EffectDefinition
{
	public required EffectDefinitionId Id { get; init; }
	public required StackingPolicy Stacking { get; init; }
	/// <summary>Ticks the effect stays active: applied at tick T, active through T + duration - 1, gone from tick T + duration. 0 = persistent (until removed).</summary>
	public int DurationTicks { get; init; }
	/// <summary>Ticks between periodic callbacks, counted from the start tick: fires at T + k * period (k &gt;= 1), up to and including the expiry tick. 0 = not periodic.</summary>
	public int PeriodTicks { get; init; }
	/// <summary>The stack cap of <see cref="StackingPolicy.BoundedStack"/> (at least 1); ignored by the other policies.</summary>
	public int MaxStacks { get; init; } = 1;
	public SourceDestroyedPolicy OnSourceDestroyed { get; init; } = SourceDestroyedPolicy.Keep;
	/// <summary>Whether <see cref="StatusEffectSystem.Dispel"/> may remove it. <see cref="StatusEffectSystem.Remove"/> ignores this.</summary>
	public bool Dispellable { get; init; }
	/// <summary>Game-defined category bits matched by <see cref="StatusEffectSystem.Dispel"/> (a "magic" or "poison" bit...).</summary>
	public ulong Tags { get; init; }
	/// <summary>Whether <see cref="StatusEffectSystem.Transfer"/> may move it to another target.</summary>
	public bool Transferable { get; init; }
	/// <summary>Also emit an <see cref="EffectEventKind.Periodic"/> event on every periodic callback. Off by default: events are transitions only.</summary>
	public bool EmitPeriodicEvents { get; init; }
	public IReadOnlyList<EffectModifier> Modifiers { get; init; } = Array.Empty<EffectModifier>();
	/// <summary>Opaque game-owned configuration read by the handler.</summary>
	public object? Payload { get; init; }

	public string? Validate()
	{
		if (Id.Value < 0)
		{
			return "id must be >= 0";
		}
		if (!Enum.IsDefined(Stacking))
		{
			return "stacking policy must be chosen explicitly";
		}
		if (DurationTicks < 0 || PeriodTicks < 0)
		{
			return "durations are non-negative tick counts";
		}
		if (PeriodTicks > 0 && DurationTicks > 0 && PeriodTicks > DurationTicks)
		{
			return "period longer than the duration never fires";
		}
		if (Stacking == StackingPolicy.BoundedStack && MaxStacks < 1)
		{
			return "BoundedStack needs MaxStacks >= 1";
		}
		if (Stacking == StackingPolicy.RefreshDuration && DurationTicks == 0)
		{
			return "RefreshDuration on a persistent effect has nothing to refresh";
		}
		foreach (var modifier in Modifiers)
		{
			if (!float.IsFinite(modifier.Value))
			{
				return "modifier values must be finite";
			}
		}
		return null;
	}
}

/// <summary>An immutable view of one instance at one moment.</summary>
public readonly record struct EffectSnapshot(
	EffectInstanceId Instance,
	EffectDefinitionId Definition,
	EntityId Source,
	EntityId Target,
	long StartTick,
	long ExpiresAtTick,
	long NextPeriodTick,
	int Stacks,
	EffectState State);

public enum EffectEventKind : byte
{
	Started = 0,
	/// <summary>Duration refreshed and/or stacks changed by a later application.</summary>
	Refreshed,
	Transferred,
	/// <summary>Only for definitions with <see cref="EffectDefinition.EmitPeriodicEvents"/>.</summary>
	Periodic,
	Ended,
}

/// <summary>A lifecycle transition. <see cref="Reason"/> is set for <see cref="EffectEventKind.Ended"/>.</summary>
public readonly record struct EffectEvent(EffectEventKind Kind, long Tick, EffectSnapshot Snapshot, EffectEndReason Reason = EffectEndReason.None);

/// <summary>Why an application was not started or changed anything.</summary>
public enum EffectApplyOutcome : byte
{
	/// <summary>A new instance started.</summary>
	Started = 0,
	/// <summary>An existing instance was refreshed or gained a stack.</summary>
	Refreshed,
	/// <summary>A new instance started and an older one ended (<see cref="StackingPolicy.Replace"/>).</summary>
	Replaced,
	RejectedStacking,
	RejectedImmune,
	/// <summary>The target (or source) is not alive.</summary>
	RejectedInvalidEntity,
	UnknownDefinition,
}

public readonly record struct EffectApplyResult(EffectApplyOutcome Outcome, EffectInstanceId Instance)
{
	public bool Applied => Outcome <= EffectApplyOutcome.Replaced;
}

/// <summary>A request to apply <see cref="Definition"/> from <see cref="Source"/> to <see cref="Target"/>.</summary>
public readonly record struct EffectApplication(EffectDefinitionId Definition, EntityId Source, EntityId Target);

/// <summary>Public capabilities injected into effect handlers (damage, economy...). No SceneTree.</summary>
public sealed class EffectCapabilities
{
	private readonly Dictionary<Type, object> _items = new();

	public EffectCapabilities Provide<T>(T capability) where T : class
	{
		_items[typeof(T)] = capability;
		return this;
	}

	public bool TryGet<T>(out T capability) where T : class
	{
		if (_items.TryGetValue(typeof(T), out var item))
		{
			capability = (T)item;
			return true;
		}
		capability = null!;
		return false;
	}
}

/// <summary>What handlers receive. Applications and removals asked for here are queued and committed at the end of the same tick, in request order.</summary>
public sealed class EffectContext
{
	internal readonly List<(int Order, bool IsRemoval, EffectInstanceId Instance, EffectApplication Application)> Pending = new();

	internal EffectContext(EffectCapabilities capabilities) => Capabilities = capabilities;

	public long Tick { get; internal set; }
	public EffectCapabilities Capabilities { get; }

	public void RequestApply(in EffectApplication application) => Pending.Add((Pending.Count, false, EffectInstanceId.Invalid, application));

	public void RequestRemove(EffectInstanceId instance) => Pending.Add((Pending.Count, true, instance, default));
}

/// <summary>The game's meaning for an effect. Callbacks run after the system's own state is committed (modifiers already set or removed).</summary>
public interface IEffectHandler
{
	void OnStart(EffectContext context, in EffectSnapshot effect);

	/// <summary>Runs on each periodic tick while the effect is active.</summary>
	void OnPeriodic(EffectContext context, in EffectSnapshot effect);

	/// <summary>Runs exactly once when the instance ends, with the terminal snapshot.</summary>
	void OnEnd(EffectContext context, in EffectSnapshot effect, EffectEndReason reason);
}

/// <summary>
/// Tick-driven status effects (M10-03, C-19 companion): explicit source, target, start tick and lifecycle state; explicit
/// stacking; modifiers contributed through an injected <see cref="IEffectModifierSink"/> (M10-01) and always removed
/// when the instance ends. Nothing here reads a clock, a Node or a global RNG.
/// <para>
/// Order inside <see cref="Tick"/>(t): (1) periodic callbacks of instances due at t, (2) expirations at t, (3) the
/// applications/removals handlers requested. Each phase is ordered by instance ID, which is application order.
/// Mutating calls from outside are refused while a tick is running.
/// </para>
/// </summary>
public sealed class StatusEffectSystem
{
	public const long NoExpiry = long.MaxValue;

	private sealed class Instance
	{
		public EffectInstanceId Id;
		public EffectDefinition Definition = null!;
		public IEffectHandler? Handler;
		public EntityId Source;
		public EntityId Target;
		public long StartTick;
		public long ExpiresAt;
		public long NextPeriod;
		public int Stacks;
	}

	private readonly Dictionary<EffectDefinitionId, (EffectDefinition Definition, IEffectHandler? Handler)> _definitions = new();
	private readonly SortedDictionary<ulong, Instance> _instances = new();
	private readonly Dictionary<EntityId, List<Instance>> _byTarget = new();
	private readonly IEffectModifierSink _sink;
	private readonly Func<EntityId, bool> _isAlive;
	private readonly IEffectImmunityPolicy? _immunity;
	private readonly EffectContext _context;
	private readonly List<EffectEvent> _events = new();
	private ulong _nextInstance = 1;
	private bool _ticking;

	public StatusEffectSystem(IEffectModifierSink sink, Func<EntityId, bool> isAlive, EffectCapabilities? capabilities = null, IEffectImmunityPolicy? immunity = null)
	{
		_sink = sink ?? throw new ArgumentNullException(nameof(sink));
		_isAlive = isAlive ?? throw new ArgumentNullException(nameof(isAlive));
		_immunity = immunity;
		_context = new EffectContext(capabilities ?? new EffectCapabilities());
	}

	/// <summary>The last tick processed. Applications made now start at this tick.</summary>
	public long CurrentTick { get; private set; }

	public int ActiveCount => _instances.Count;

	/// <summary>Lifecycle transitions since the last <see cref="DrainEvents"/>, in the order they happened.</summary>
	public IReadOnlyList<EffectEvent> Events => _events;

	/// <summary>Registers a definition once. Rejects invalid or duplicate ids.</summary>
	public void Register(EffectDefinition definition, IEffectHandler? handler = null)
	{
		ArgumentNullException.ThrowIfNull(definition);
		var error = definition.Validate();
		if (error != null)
		{
			throw new ArgumentException($"effect {definition.Id}: {error}", nameof(definition));
		}
		if (!_definitions.TryAdd(definition.Id, (definition, handler)))
		{
			throw new ArgumentException($"effect {definition.Id} is already registered", nameof(definition));
		}
	}

	public void DrainEvents(List<EffectEvent> into)
	{
		into.AddRange(_events);
		_events.Clear();
	}

	public void ClearEvents() => _events.Clear();

	// ---- Applying ---------------------------------------------------------------------------------------------

	public EffectApplyResult Apply(in EffectApplication request)
	{
		RequireIdle();
		return ApplyCore(request);
	}

	/// <summary>Applies in order; <paramref name="results"/> receives one entry per request. Equivalent to calling <see cref="Apply"/> in a loop.</summary>
	public void ApplyBatch(ReadOnlySpan<EffectApplication> requests, Span<EffectApplyResult> results)
	{
		RequireIdle();
		if (results.Length < requests.Length)
		{
			throw new ArgumentException("results is shorter than requests", nameof(results));
		}
		for (var i = 0; i < requests.Length; i++)
		{
			results[i] = ApplyCore(requests[i]);
		}
	}

	private EffectApplyResult ApplyCore(in EffectApplication request)
	{
		if (!_definitions.TryGetValue(request.Definition, out var entry))
		{
			return new EffectApplyResult(EffectApplyOutcome.UnknownDefinition, EffectInstanceId.Invalid);
		}
		var def = entry.Definition;
		if (!_isAlive(request.Target) || (request.Source.IsValid && !_isAlive(request.Source)))
		{
			return new EffectApplyResult(EffectApplyOutcome.RejectedInvalidEntity, EffectInstanceId.Invalid);
		}
		if (_immunity != null && _immunity.IsImmune(request.Target, def))
		{
			return new EffectApplyResult(EffectApplyOutcome.RejectedImmune, EffectInstanceId.Invalid);
		}

		var existing = def.Stacking == StackingPolicy.Independent ? null : FindExisting(request.Target, def.Id);
		if (existing != null)
		{
			switch (def.Stacking)
			{
				case StackingPolicy.Reject:
					return new EffectApplyResult(EffectApplyOutcome.RejectedStacking, existing.Id);
				case StackingPolicy.RefreshDuration:
					Refresh(existing, stackDelta: 0);
					return new EffectApplyResult(EffectApplyOutcome.Refreshed, existing.Id);
				case StackingPolicy.BoundedStack:
					Refresh(existing, stackDelta: existing.Stacks < def.MaxStacks ? 1 : 0);
					return new EffectApplyResult(EffectApplyOutcome.Refreshed, existing.Id);
				case StackingPolicy.Replace:
					End(existing, EffectState.Removed, EffectEndReason.Replaced);
					var replacement = Start(def, entry.Handler, request);
					return new EffectApplyResult(EffectApplyOutcome.Replaced, replacement);
			}
		}
		return new EffectApplyResult(EffectApplyOutcome.Started, Start(def, entry.Handler, request));
	}

	private Instance? FindExisting(EntityId target, EffectDefinitionId id)
	{
		if (!_byTarget.TryGetValue(target, out var list))
		{
			return null;
		}
		foreach (var instance in list)
		{
			if (instance.Definition.Id == id)
			{
				return instance;
			}
		}
		return null;
	}

	private EffectInstanceId Start(EffectDefinition def, IEffectHandler? handler, in EffectApplication request)
	{
		var instance = new Instance
		{
			Id = new EffectInstanceId(_nextInstance++),
			Definition = def,
			Handler = handler,
			Source = request.Source,
			Target = request.Target,
			StartTick = CurrentTick,
			ExpiresAt = def.DurationTicks > 0 ? CurrentTick + def.DurationTicks : NoExpiry,
			NextPeriod = def.PeriodTicks > 0 ? CurrentTick + def.PeriodTicks : NoExpiry,
			Stacks = 1,
		};
		_instances.Add(instance.Id.Value, instance);
		if (!_byTarget.TryGetValue(instance.Target, out var list))
		{
			_byTarget[instance.Target] = list = new List<Instance>();
		}
		list.Add(instance);
		PushModifiers(instance);
		var snapshot = Snapshot(instance, EffectState.Active);
		_events.Add(new EffectEvent(EffectEventKind.Started, CurrentTick, snapshot));
		_context.Tick = CurrentTick;
		instance.Handler?.OnStart(_context, snapshot);
		return instance.Id;
	}

	private void Refresh(Instance instance, int stackDelta)
	{
		instance.Stacks += stackDelta;
		instance.ExpiresAt = instance.Definition.DurationTicks > 0 ? CurrentTick + instance.Definition.DurationTicks : NoExpiry;
		PushModifiers(instance);
		_events.Add(new EffectEvent(EffectEventKind.Refreshed, CurrentTick, Snapshot(instance, EffectState.Active)));
	}

	private void PushModifiers(Instance instance)
	{
		if (instance.Definition.Modifiers.Count > 0)
		{
			_sink.Set(instance.Id, instance.Target, instance.Source, instance.Definition.Modifiers, instance.Stacks, instance.ExpiresAt);
		}
	}

	// ---- Ending ------------------------------------------------------------------------------------------------

	/// <summary>Removes one instance regardless of its dispel policy. Idempotent: an unknown or already ended ID returns false.</summary>
	public bool Remove(EffectInstanceId id)
	{
		RequireIdle();
		return RemoveCore(id, EffectEndReason.Removed);
	}

	/// <summary>Removes the listed instances in ID order. Returns how many were still active.</summary>
	public int RemoveBatch(ReadOnlySpan<EffectInstanceId> ids)
	{
		RequireIdle();
		var sorted = ids.ToArray();
		Array.Sort(sorted, (a, b) => a.Value.CompareTo(b.Value));
		var removed = 0;
		foreach (var id in sorted)
		{
			if (RemoveCore(id, EffectEndReason.Removed))
			{
				removed++;
			}
		}
		return removed;
	}

	/// <summary>Removes the dispellable effects on <paramref name="target"/> whose tags intersect <paramref name="tagMask"/>, in application order. Returns the count.</summary>
	public int Dispel(EntityId target, ulong tagMask)
	{
		RequireIdle();
		if (!_byTarget.TryGetValue(target, out var list))
		{
			return 0;
		}
		var due = new List<Instance>();
		foreach (var instance in list)
		{
			if (instance.Definition.Dispellable && (instance.Definition.Tags & tagMask) != 0)
			{
				due.Add(instance);
			}
		}
		due.Sort(ById);
		foreach (var instance in due)
		{
			End(instance, EffectState.Removed, EffectEndReason.Dispelled);
		}
		return due.Count;
	}

	/// <summary>Host notification: the entity is gone. Ends everything on it, and everything it sourced whose definition says to.</summary>
	public int OnEntitiesDestroyed(ReadOnlySpan<EntityId> entities)
	{
		RequireIdle();
		var due = new SortedDictionary<ulong, (Instance, EffectEndReason)>();
		foreach (var entity in entities)
		{
			if (_byTarget.TryGetValue(entity, out var list))
			{
				foreach (var instance in list)
				{
					due[instance.Id.Value] = (instance, EffectEndReason.TargetDestroyed);
				}
			}
			foreach (var instance in _instances.Values)
			{
				if (instance.Source == entity && instance.Definition.OnSourceDestroyed == SourceDestroyedPolicy.Remove
					&& !due.ContainsKey(instance.Id.Value))
				{
					due[instance.Id.Value] = (instance, EffectEndReason.SourceDestroyed);
				}
			}
		}
		foreach (var (instance, reason) in due.Values)
		{
			End(instance, EffectState.Removed, reason);
		}
		return due.Count;
	}

	/// <summary>Moves a <see cref="EffectDefinition.Transferable"/> instance to another target, keeping its clock and identity. Returns false (nothing changes) otherwise.</summary>
	public bool Transfer(EffectInstanceId id, EntityId newTarget)
	{
		RequireIdle();
		if (!_instances.TryGetValue(id.Value, out var instance) || !instance.Definition.Transferable
			|| instance.Target == newTarget || !_isAlive(newTarget)
			|| (_immunity != null && _immunity.IsImmune(newTarget, instance.Definition)))
		{
			return false;
		}
		DetachTarget(instance);
		instance.Target = newTarget;
		if (!_byTarget.TryGetValue(newTarget, out var list))
		{
			_byTarget[newTarget] = list = new List<Instance>();
		}
		list.Add(instance);
		_sink.Remove(instance.Id);
		PushModifiers(instance);
		_events.Add(new EffectEvent(EffectEventKind.Transferred, CurrentTick, Snapshot(instance, EffectState.Active)));
		return true;
	}

	private bool RemoveCore(EffectInstanceId id, EffectEndReason reason)
	{
		if (!_instances.TryGetValue(id.Value, out var instance))
		{
			return false;
		}
		End(instance, EffectState.Removed, reason);
		return true;
	}

	/// <summary>The only place an instance ends: storage and modifiers are cleaned first, so a terminal transition happens once and a throwing handler cannot leak state.</summary>
	private void End(Instance instance, EffectState state, EffectEndReason reason)
	{
		if (!_instances.Remove(instance.Id.Value))
		{
			return;
		}
		DetachTarget(instance);
		_sink.Remove(instance.Id);
		var snapshot = Snapshot(instance, state);
		_events.Add(new EffectEvent(EffectEventKind.Ended, CurrentTick, snapshot, reason));
		_context.Tick = CurrentTick;
		instance.Handler?.OnEnd(_context, snapshot, reason);
	}

	private void DetachTarget(Instance instance)
	{
		if (_byTarget.TryGetValue(instance.Target, out var list))
		{
			list.Remove(instance);
			if (list.Count == 0)
			{
				_byTarget.Remove(instance.Target);
			}
		}
	}

	// ---- Ticking -----------------------------------------------------------------------------------------------

	/// <summary>Advances to <paramref name="tick"/>, processing every tick in between. A tick at or before <see cref="CurrentTick"/> is a no-op.</summary>
	public void Tick(long tick)
	{
		RequireIdle();
		for (var t = CurrentTick + 1; t <= tick; t++)
		{
			CurrentTick = t;
			_ticking = true;
			try
			{
				ProcessTick(t);
			}
			finally
			{
				_ticking = false;
			}
			CommitPending();
		}
	}

	private void ProcessTick(long tick)
	{
		_context.Tick = tick;
		var snapshot = new List<Instance>(_instances.Values);

		foreach (var instance in snapshot)
		{
			if (!_instances.ContainsKey(instance.Id.Value) || instance.NextPeriod > tick)
			{
				continue;
			}
			// A period never runs past the expiry; expiry is handled below, after the last period of the same tick.
			var period = instance.Definition.PeriodTicks;
			var fired = Snapshot(instance, EffectState.Active);
			instance.NextPeriod += period;
			if (instance.Definition.EmitPeriodicEvents)
			{
				_events.Add(new EffectEvent(EffectEventKind.Periodic, tick, fired));
			}
			instance.Handler?.OnPeriodic(_context, fired);
		}

		foreach (var instance in snapshot)
		{
			if (_instances.ContainsKey(instance.Id.Value) && instance.ExpiresAt <= tick)
			{
				End(instance, EffectState.Expired, EffectEndReason.Expired);
			}
		}
	}

	private void CommitPending()
	{
		// Requests can queue more requests (an OnStart that applies another effect); keep draining in order.
		for (var guard = 0; _context.Pending.Count > 0; guard++)
		{
			if (guard > 1024)
			{
				throw new InvalidOperationException("status effect handlers keep requesting effects; possible cycle");
			}
			var batch = _context.Pending.ToArray();
			_context.Pending.Clear();
			foreach (var request in batch)
			{
				if (request.IsRemoval)
				{
					RemoveCore(request.Instance, EffectEndReason.Removed);
				}
				else
				{
					ApplyCore(request.Application);
				}
			}
		}
	}

	// ---- Reading -----------------------------------------------------------------------------------------------

	public bool TryGetSnapshot(EffectInstanceId id, out EffectSnapshot snapshot)
	{
		if (_instances.TryGetValue(id.Value, out var instance))
		{
			snapshot = Snapshot(instance, EffectState.Active);
			return true;
		}
		snapshot = default;
		return false;
	}

	/// <summary>An immutable copy of every active instance on <paramref name="target"/>, in application order.</summary>
	public EffectSnapshot[] SnapshotsOf(EntityId target)
	{
		if (!_byTarget.TryGetValue(target, out var list))
		{
			return Array.Empty<EffectSnapshot>();
		}
		var sorted = new List<Instance>(list);
		sorted.Sort(ById);
		var result = new EffectSnapshot[sorted.Count];
		for (var i = 0; i < result.Length; i++)
		{
			result[i] = Snapshot(sorted[i], EffectState.Active);
		}
		return result;
	}

	/// <summary>An immutable copy of every active instance, in application order.</summary>
	public EffectSnapshot[] SnapshotAll()
	{
		var result = new EffectSnapshot[_instances.Count];
		var i = 0;
		foreach (var instance in _instances.Values)
		{
			result[i++] = Snapshot(instance, EffectState.Active);
		}
		return result;
	}

	private static int ById(Instance a, Instance b) => a.Id.Value.CompareTo(b.Id.Value);

	private static EffectSnapshot Snapshot(Instance i, EffectState state) =>
		new(i.Id, i.Definition.Id, i.Source, i.Target, i.StartTick, i.ExpiresAt, i.NextPeriod, i.Stacks, state);

	private void RequireIdle()
	{
		if (_ticking)
		{
			throw new InvalidOperationException("status effects cannot be mutated while a tick is running; use EffectContext.RequestApply/RequestRemove");
		}
	}
}
