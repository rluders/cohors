namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Movement;

/// <summary>What an ability aims at (M10-02). Area abilities are a <see cref="GroundPoint"/> plus a payload radius.</summary>
public enum AbilityTargetKind : byte
{
	None = 0,
	Self,
	Entity,
	GroundPoint,
}

/// <summary>A resolved activation target: nothing, the owner, an entity or a ground-plane point.</summary>
public readonly record struct AbilityTarget(AbilityTargetKind Kind, EntityId Entity, Vec2 Point)
{
	public static AbilityTarget None => new(AbilityTargetKind.None, EntityId.Invalid, default);
	public static AbilityTarget Self => new(AbilityTargetKind.Self, EntityId.Invalid, default);
	public static AbilityTarget ForEntity(EntityId id) => new(AbilityTargetKind.Entity, id, default);
	public static AbilityTarget ForPoint(Vec2 point) => new(AbilityTargetKind.GroundPoint, EntityId.Invalid, point);
}

/// <summary>How an activation ended. Every submitted request ends in exactly one outcome.</summary>
public enum AbilityOutcome : byte
{
	Succeeded = 0,
	/// <summary>The owner has no such slot (or it was revoked).</summary>
	InvalidSlot,
	/// <summary>The slot holds a passive ability, which is never activated.</summary>
	Passive,
	/// <summary>The owner was removed, died, or cannot be resolved when its position or team is needed.</summary>
	OwnerDestroyed,
	/// <summary>The host's availability policy (for example a technology gate) refused the ability.</summary>
	Unavailable,
	/// <summary>The owner is already casting another ability.</summary>
	Busy,
	OnCooldown,
	NoCharges,
	/// <summary>The request's target kind is not the kind the definition takes.</summary>
	TargetKindMismatch,
	TargetMissing,
	TargetDead,
	InvalidTarget,
	OutOfRange,
	/// <summary>The cost policy could not reserve the cost.</summary>
	CostRejected,
	/// <summary>The handler returned a failure.</summary>
	HandlerRejected,
	/// <summary>The handler threw (cost released, nothing consumed), or the cost commit threw after the effect ran (cooldown/charge are spent).</summary>
	HandlerFailed,
	/// <summary>A cast in progress was cancelled by the host or the owner.</summary>
	Cancelled,
	/// <summary>A cast in progress was interrupted (stun, forced move...).</summary>
	Interrupted,
	/// <summary>The target of a cast in progress went away or became invalid before the cast completed.</summary>
	TargetInvalidated,
	/// <summary>The target entity's <see cref="TargetLayer"/> is not in <see cref="AbilitySpec.TargetLayers"/> (#338).</summary>
	TargetLayer,
}

/// <summary>
/// An immutable ability definition (M10-02): stable id, tick-based timings, target contract, and an opaque
/// game-owned <see cref="Payload"/> only the handler interprets. It holds no per-owner state.
/// </summary>
public sealed record AbilitySpec
{
	public required string Id { get; init; }
	/// <summary>A passive ability is never activated; its handler applies and removes public effects on grant/revoke.</summary>
	public bool Passive { get; init; }
	public AbilityTargetKind TargetKind { get; init; } = AbilityTargetKind.Entity;
	public AbilityTargetRule TargetRule { get; init; } = AbilityTargetRule.Hostile;
	/// <summary>The layers an entity target may be on (#338), checked after the team rule and before range. Default: all.</summary>
	public TargetLayerMask TargetLayers { get; init; } = TargetLayerMask.All;
	/// <summary>Ground-plane range, inclusive. Zero or less means unlimited (no owner position needed).</summary>
	public float Range { get; init; }
	/// <summary>Ticks between two uses, counted from the activation (or cast completion) tick. 0 allows reuse in the same tick.</summary>
	public int CooldownTicks { get; init; }
	/// <summary>Ticks between reservation and execution. 0 executes in the activation tick.</summary>
	public int CastTicks { get; init; }
	/// <summary>Charges the slot holds; 0 means the ability has no charges. Each use consumes one.</summary>
	public int MaxCharges { get; init; }
	/// <summary>Ticks to regain one charge; required (&gt; 0) when <see cref="MaxCharges"/> is set.</summary>
	public int ChargeRechargeTicks { get; init; }
	/// <summary>Opaque cost description read by the host's <see cref="IAbilityCostPolicy"/>.</summary>
	public object? Cost { get; init; }
	/// <summary>Opaque game-owned configuration read by the handler.</summary>
	public object? Payload { get; init; }

	/// <summary>Seconds to ticks, rounded up: a 0.5 s cooldown at 20 ticks/s is 10 ticks; 0.51 s is 11.</summary>
	public static int SecondsToTicks(float seconds, int ticksPerSecond) =>
		seconds <= 0f ? 0 : (int)Math.Ceiling(seconds * ticksPerSecond - 1e-4);

	/// <summary>Converts a C-19 <see cref="AbilityDefinition"/> once, at load; the definition becomes the payload.</summary>
	public static AbilitySpec FromDefinition(AbilityDefinition definition, int ticksPerSecond) => new()
	{
		Id = definition.Id,
		TargetKind = AbilityTargetKind.Entity,
		TargetRule = definition.TargetRule,
		TargetLayers = TargetLayer.MaskFromGodot(definition.TargetLayers),
		Range = definition.Range,
		CooldownTicks = SecondsToTicks(definition.CooldownSeconds, ticksPerSecond),
		Payload = definition,
	};
}

/// <summary>Public capabilities injected into handlers (damage, economy, commands, attribute modifiers...). No SceneTree.</summary>
public sealed class AbilityCapabilities
{
	private readonly Dictionary<Type, object> _items = new();

	public AbilityCapabilities Provide<T>(T capability) where T : class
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

/// <summary>What a handler receives when an ability executes.</summary>
public readonly record struct AbilityExecution(AbilitySpec Spec, EntityId Owner, AbilityTarget Target, long Tick, AbilityCapabilities Capabilities);

/// <summary>A handler's structured verdict. <see cref="Payload"/> travels to the <see cref="AbilityResult"/> unchanged.</summary>
public readonly record struct AbilityHandlerResult(bool Success, string Reason = "", object? Payload = null)
{
	public static AbilityHandlerResult Ok(object? payload = null) => new(true, "", payload);
	public static AbilityHandlerResult Reject(string reason) => new(false, reason);
}

/// <summary>
/// The game's effect hook. <see cref="Execute"/> runs once per accepted activation; a returned failure or a
/// thrown exception releases the cost and starts no cooldown. For passive abilities
/// <see cref="Grant"/>/<see cref="Revoke"/> apply and remove effects through public contracts.
/// </summary>
public interface IAbilityHandler
{
	AbilityHandlerResult Execute(in AbilityExecution execution);
	void Grant(AbilitySpec spec, EntityId owner) { }
	void Revoke(AbilitySpec spec, EntityId owner) { }
}

/// <summary>Cost seam. Reserve is all-or-nothing; a reservation must be committable; Release gives it back untouched.</summary>
public interface IAbilityCostPolicy
{
	bool TryReserve(EntityId owner, AbilitySpec spec, out long reservation);
	void Commit(long reservation);
	void Release(long reservation);
}

/// <summary>The terminal event of one request, emitted after the cost was committed or released.</summary>
public readonly record struct AbilityResult(
	long Tick,
	long Sequence,
	EntityId Owner,
	int Slot,
	string Ability,
	AbilityTarget Target,
	AbilityOutcome Outcome,
	string Reason,
	object? Payload);

/// <summary>One live slot of an owner, as <see cref="AbilityRuntime.CopySlots"/> reads it (#407): the slot index, the
/// ability, its registered target kind and passive flag, the slot's cooldown and charges now, and the definition's
/// full cooldown and charge count (#415: a command card draws the cooldown sweep from the two).</summary>
public readonly record struct AbilitySlotState(int Slot, string AbilityId, AbilityTargetKind TargetKind, bool Passive, int CooldownRemaining, int Charges,
	int CooldownTicks, int MaxCharges);

/// <summary>
/// Tick-owned ability execution (M10-02), extending the C-19 model. Definitions (<see cref="AbilitySpec"/>) are
/// shared and immutable; each owner holds slots with their own cooldown, charges and cast state.
/// <list type="bullet">
/// <item>Requests are staged by <see cref="Submit"/> and resolved only inside <see cref="Tick"/>, in submission
/// order (then owner id), so two requests for one resource or slot resolve the same way on every replay.</item>
/// <item>A tick runs: timers advance, casts due this tick complete, then staged requests are validated.</item>
/// <item>Validation order: slot, passive, owner, availability, busy, cooldown, charges, target kind, target
/// (exists, alive, team rule), range, cost. The first failure ends the request; nothing was consumed.</item>
/// <item>Accepted: reserve cost, (cast delay), execute handler, then commit the cost, start cooldown and
/// charge use. Handler failure or exception releases the cost and starts no cooldown.</item>
/// <item>Cancel/Interrupt end a cast in progress, owner removal ends it as <see cref="AbilityOutcome.OwnerDestroyed"/>,
/// a vanished target as <see cref="AbilityOutcome.TargetInvalidated"/>; all release the cost. No retries.</item>
/// </list>
/// Cooldowns and charges count ticks, never wall-clock time. Duplicate requests are not deduplicated: the later
/// one simply meets the state the earlier one left. Not thread-safe; the simulation tick owns it.
/// </summary>
public sealed class AbilityRuntime
{
	private sealed class Registration
	{
		public AbilitySpec Spec = null!;
		public IAbilityHandler Handler = null!;
	}

	private sealed class Slot
	{
		public Registration Ability = null!;
		public int Cooldown;
		public int Charges;
		public int Recharge;
	}

	private sealed class Cast
	{
		public long Sequence;
		public EntityId Owner;
		public int SlotIndex;
		public Slot Slot = null!;
		public AbilityTarget Target;
		public long Reservation;
		public bool HasReservation;
		public int Remaining;
	}

	private readonly record struct Request(long Sequence, EntityId Owner, int SlotIndex, AbilityTarget Target);

	private readonly Dictionary<string, Registration> _registry = new();
	private readonly Dictionary<EntityId, List<Slot?>> _owners = new();
	private readonly List<Request> _staged = new();
	private readonly List<Cast> _casts = new();
	private readonly List<AbilityResult> _results = new();
	private readonly ITargetSource _targets;
	private readonly IAbilityCostPolicy? _costs;
	private long _sequence;

	public AbilityRuntime(ITargetSource targets, AbilityCapabilities? capabilities = null, IAbilityCostPolicy? costs = null)
	{
		_targets = targets;
		_costs = costs;
		Capabilities = capabilities ?? new AbilityCapabilities();
	}

	public AbilityCapabilities Capabilities { get; }

	/// <summary>Host policy for ability availability (technology gates, silence...). Return false to refuse; not a tech tree.</summary>
	public Func<EntityId, AbilitySpec, bool>? Availability { get; set; }

	public long CurrentTick { get; private set; }
	public int PendingRequests => _staged.Count;
	public int ActiveCasts => _casts.Count;

	/// <summary>Terminal events since the last <see cref="ClearResults"/>, in resolution order.</summary>
	public IReadOnlyList<AbilityResult> Results => _results;

	public void ClearResults() => _results.Clear();

	/// <summary>Registers a definition under its id. False for an empty id, a duplicate id or an invalid charge setup.</summary>
	public bool Register(AbilitySpec spec, IAbilityHandler handler)
	{
		if (string.IsNullOrEmpty(spec.Id) || _registry.ContainsKey(spec.Id)
			|| spec.CooldownTicks < 0 || spec.CastTicks < 0 || spec.MaxCharges < 0
			|| (spec.MaxCharges > 0 && spec.ChargeRechargeTicks <= 0))
		{
			return false;
		}
		_registry[spec.Id] = new Registration { Spec = spec, Handler = handler };
		return true;
	}

	/// <summary>The registered spec of an ability ID, or false when it is unknown. Read-only.</summary>
	public bool TryGetSpec(string abilityId, out AbilitySpec spec)
	{
		if (_registry.TryGetValue(abilityId, out var reg))
		{
			spec = reg.Spec;
			return true;
		}
		spec = null!;
		return false;
	}

	/// <summary>
	/// Gives the owner a slot for the ability and returns its index, or -1 for an unknown ability, an invalid owner,
	/// or a second slot of the same ability without <paramref name="allowDuplicate"/>. Passive abilities apply now.
	/// </summary>
	public int Grant(EntityId owner, string abilityId, bool allowDuplicate = false)
	{
		if (!owner.IsValid || !_registry.TryGetValue(abilityId, out var reg))
		{
			return -1;
		}
		if (!_owners.TryGetValue(owner, out var slots))
		{
			slots = new List<Slot?>();
			_owners[owner] = slots;
		}
		if (!allowDuplicate && slots.Exists(s => s != null && s.Ability == reg))
		{
			return -1;
		}
		slots.Add(new Slot { Ability = reg, Charges = reg.Spec.MaxCharges });
		if (reg.Spec.Passive)
		{
			reg.Handler.Grant(reg.Spec, owner);
		}
		return slots.Count - 1;
	}

	/// <summary>Removes one slot. A cast from it ends as <see cref="AbilityOutcome.Cancelled"/>; a passive is revoked.</summary>
	public bool Revoke(EntityId owner, int slot)
	{
		if (!TryGetSlot(owner, slot, out var s))
		{
			return false;
		}
		_owners[owner][slot] = null;
		var cast = _casts.Find(c => c.Slot == s);
		if (cast != null)
		{
			EndCast(cast, AbilityOutcome.Cancelled, "slot_revoked");
		}
		if (s.Ability.Spec.Passive)
		{
			s.Ability.Handler.Revoke(s.Ability.Spec, owner);
		}
		return true;
	}

	/// <summary>
	/// The owner was destroyed or removed: its slots go, its cast ends as <see cref="AbilityOutcome.OwnerDestroyed"/>,
	/// its staged requests resolve as <see cref="AbilityOutcome.OwnerDestroyed"/> at the next tick, passives are revoked.
	/// </summary>
	public bool RemoveOwner(EntityId owner)
	{
		if (!_owners.TryGetValue(owner, out var slots))
		{
			return false;
		}
		var cast = _casts.Find(c => c.Owner == owner);
		if (cast != null)
		{
			EndCast(cast, AbilityOutcome.OwnerDestroyed, "owner_destroyed");
		}
		foreach (var s in slots)
		{
			if (s != null && s.Ability.Spec.Passive)
			{
				s.Ability.Handler.Revoke(s.Ability.Spec, owner);
			}
		}
		_owners.Remove(owner);
		return true;
	}

	/// <summary>Stages an activation for the next <see cref="Tick"/>. Returns its sequence number (1-based).</summary>
	public long Submit(EntityId owner, int slot, AbilityTarget target)
	{
		var seq = ++_sequence;
		_staged.Add(new Request(seq, owner, slot, target));
		return seq;
	}

	/// <summary>Drops a staged request before it resolves; it ends at once as <see cref="AbilityOutcome.Cancelled"/>.</summary>
	public bool CancelRequest(long sequence)
	{
		var i = _staged.FindIndex(r => r.Sequence == sequence);
		if (i < 0)
		{
			return false;
		}
		var r = _staged[i];
		_staged.RemoveAt(i);
		Emit(r.Sequence, r.Owner, r.SlotIndex, "", r.Target, AbilityOutcome.Cancelled, "cancelled", null);
		return true;
	}

	/// <summary>Cancels the owner's cast in progress (voluntary). False when it is not casting.</summary>
	public bool Cancel(EntityId owner) => EndOwnerCast(owner, AbilityOutcome.Cancelled, "cancelled");

	/// <summary>Interrupts the owner's cast in progress (external cause). False when it is not casting.</summary>
	public bool Interrupt(EntityId owner, string reason = "interrupted") => EndOwnerCast(owner, AbilityOutcome.Interrupted, reason);

	/// <summary>
	/// Appends the owner's live slots to <paramref name="into"/> in slot order; revoked slots are skipped, and an
	/// unknown owner adds nothing. Read-only.
	/// </summary>
	public void CopySlots(EntityId owner, List<AbilitySlotState> into)
	{
		if (!_owners.TryGetValue(owner, out var slots))
		{
			return;
		}
		for (var i = 0; i < slots.Count; i++)
		{
			var s = slots[i];
			if (s != null)
			{
				var spec = s.Ability.Spec;
				into.Add(new AbilitySlotState(i, spec.Id, spec.TargetKind, spec.Passive, s.Cooldown, s.Charges, spec.CooldownTicks, spec.MaxCharges));
			}
		}
	}

	public int CooldownRemaining(EntityId owner, int slot) => TryGetSlot(owner, slot, out var s) ? s.Cooldown : 0;
	public int Charges(EntityId owner, int slot) => TryGetSlot(owner, slot, out var s) ? s.Charges : 0;
	public bool IsCasting(EntityId owner) => _casts.Exists(c => c.Owner == owner);

	/// <summary>
	/// Sets the slot's remaining cooldown, in ticks (negative counts as 0): a slot handed to another owner keeps the
	/// cooldown of the one it replaces (#415). False for an unknown or revoked slot.
	/// </summary>
	public bool SetCooldown(EntityId owner, int slot, int ticks)
	{
		if (!TryGetSlot(owner, slot, out var s))
		{
			return false;
		}
		s.Cooldown = Math.Max(ticks, 0);
		return true;
	}

	/// <summary>Advances one simulation tick: timers, completing casts, then the staged requests in order.</summary>
	public void Tick(long tick)
	{
		CurrentTick = tick;
		AdvanceTimers();
		AdvanceCasts();
		if (_staged.Count == 0)
		{
			return;
		}
		var batch = _staged.ToArray();
		_staged.Clear();
		Array.Sort(batch, static (a, b) =>
		{
			var c = a.Sequence.CompareTo(b.Sequence);
			return c != 0 ? c : a.Owner.Packed.CompareTo(b.Owner.Packed);
		});
		foreach (var request in batch)
		{
			Resolve(request);
		}
	}

	private void AdvanceTimers()
	{
		foreach (var slots in _owners.Values)
		{
			foreach (var s in slots)
			{
				if (s == null)
				{
					continue;
				}
				if (s.Cooldown > 0)
				{
					s.Cooldown--;
				}
				if (s.Ability.Spec.MaxCharges > 0 && s.Charges < s.Ability.Spec.MaxCharges && s.Recharge > 0 && --s.Recharge == 0)
				{
					s.Charges++;
					s.Recharge = s.Charges < s.Ability.Spec.MaxCharges ? s.Ability.Spec.ChargeRechargeTicks : 0;
				}
			}
		}
	}

	private void AdvanceCasts()
	{
		if (_casts.Count == 0)
		{
			return;
		}
		foreach (var cast in _casts.ToArray())
		{
			if (!_casts.Contains(cast))
			{
				continue;
			}
			if (--cast.Remaining > 0)
			{
				continue;
			}
			var spec = cast.Slot.Ability.Spec;
			var failure = CheckOwnerAlive(cast.Owner, spec) is { } ownerFailure
				? ownerFailure
				: CheckTarget(cast.Owner, spec, cast.Target);
			if (failure != AbilityOutcome.Succeeded)
			{
				EndCast(cast, failure == AbilityOutcome.OwnerDestroyed ? failure : AbilityOutcome.TargetInvalidated, Reason(failure));
				continue;
			}
			_casts.Remove(cast);
			Execute(cast.Sequence, cast.Owner, cast.SlotIndex, cast.Slot, cast.Target, cast.Reservation, cast.HasReservation);
		}
	}

	private void Resolve(in Request r)
	{
		if (!TryGetSlot(r.Owner, r.SlotIndex, out var slot))
		{
			var outcome = _owners.ContainsKey(r.Owner) ? AbilityOutcome.InvalidSlot : AbilityOutcome.OwnerDestroyed;
			Emit(r.Sequence, r.Owner, r.SlotIndex, "", r.Target, outcome, Reason(outcome), null);
			return;
		}
		var spec = slot.Ability.Spec;
		var failure = Validate(r, slot, spec);
		if (failure != AbilityOutcome.Succeeded)
		{
			Emit(r.Sequence, r.Owner, r.SlotIndex, spec.Id, r.Target, failure, Reason(failure), null);
			return;
		}
		long reservation = 0;
		var reserved = false;
		if (_costs != null && spec.Cost != null)
		{
			if (!_costs.TryReserve(r.Owner, spec, out reservation))
			{
				Emit(r.Sequence, r.Owner, r.SlotIndex, spec.Id, r.Target, AbilityOutcome.CostRejected, "cost_rejected", null);
				return;
			}
			reserved = true;
		}
		if (spec.CastTicks > 0)
		{
			_casts.Add(new Cast
			{
				Sequence = r.Sequence, Owner = r.Owner, SlotIndex = r.SlotIndex, Slot = slot, Target = r.Target,
				Reservation = reservation, HasReservation = reserved, Remaining = spec.CastTicks,
			});
			return;
		}
		Execute(r.Sequence, r.Owner, r.SlotIndex, slot, r.Target, reservation, reserved);
	}

	private AbilityOutcome Validate(in Request r, Slot slot, AbilitySpec spec)
	{
		if (spec.Passive)
		{
			return AbilityOutcome.Passive;
		}
		if (CheckOwnerAlive(r.Owner, spec) is { } ownerFailure)
		{
			return ownerFailure;
		}
		if (Availability != null && !Availability(r.Owner, spec))
		{
			return AbilityOutcome.Unavailable;
		}
		var owner = r.Owner;
		if (_casts.Exists(c => c.Owner == owner))
		{
			return AbilityOutcome.Busy;
		}
		if (slot.Cooldown > 0)
		{
			return AbilityOutcome.OnCooldown;
		}
		if (spec.MaxCharges > 0 && slot.Charges == 0)
		{
			return AbilityOutcome.NoCharges;
		}
		return CheckTarget(r.Owner, spec, r.Target);
	}

	/// <summary>Null when fine. An owner that resolves must be alive; one that does not resolve is fine unless position or team is needed.</summary>
	private AbilityOutcome? CheckOwnerAlive(EntityId owner, AbilitySpec spec)
	{
		if (!_owners.ContainsKey(owner))
		{
			return AbilityOutcome.OwnerDestroyed;
		}
		if (_targets.TryGetTarget(owner, out var state))
		{
			return state.Alive ? null : AbilityOutcome.OwnerDestroyed;
		}
		return NeedsOwnerState(spec) ? AbilityOutcome.OwnerDestroyed : null;
	}

	private static bool NeedsOwnerState(AbilitySpec spec) =>
		spec.TargetKind switch
		{
			AbilityTargetKind.Entity => spec.Range > 0f || spec.TargetRule != AbilityTargetRule.Any,
			AbilityTargetKind.GroundPoint => spec.Range > 0f,
			_ => false,
		};

	/// <summary>Same order as <see cref="Ability.TryUse"/>: exists, alive, team rule, target layer, range.</summary>
	private AbilityOutcome CheckTarget(EntityId owner, AbilitySpec spec, in AbilityTarget target)
	{
		if (target.Kind != spec.TargetKind)
		{
			return AbilityOutcome.TargetKindMismatch;
		}
		_targets.TryGetTarget(owner, out var caster);
		switch (spec.TargetKind)
		{
			case AbilityTargetKind.Entity:
			{
				if (!target.Entity.IsValid || !_targets.TryGetTarget(target.Entity, out var state))
				{
					return AbilityOutcome.TargetMissing;
				}
				if (!state.Alive)
				{
					return AbilityOutcome.TargetDead;
				}
				var friendly = state.Team == caster.Team;
				if ((spec.TargetRule == AbilityTargetRule.Hostile && friendly)
					|| (spec.TargetRule == AbilityTargetRule.Friendly && !friendly))
				{
					return AbilityOutcome.InvalidTarget;
				}
				if (!state.Layer.IsIn(spec.TargetLayers))
				{
					return AbilityOutcome.TargetLayer;
				}
				return InRange(spec, caster.Ground, state.Ground) ? AbilityOutcome.Succeeded : AbilityOutcome.OutOfRange;
			}
			case AbilityTargetKind.GroundPoint:
				return InRange(spec, caster.Ground, target.Point) ? AbilityOutcome.Succeeded : AbilityOutcome.OutOfRange;
			default:
				return AbilityOutcome.Succeeded;
		}
	}

	private static bool InRange(AbilitySpec spec, Vec2 from, Vec2 to)
	{
		if (spec.Range <= 0f)
		{
			return true;
		}
		var dx = to.X - from.X;
		var dy = to.Y - from.Y;
		return dx * dx + dy * dy <= spec.Range * spec.Range;
	}

	private void Execute(long sequence, EntityId owner, int slotIndex, Slot slot, AbilityTarget target, long reservation, bool reserved)
	{
		var spec = slot.Ability.Spec;
		var resolved = target.Kind == AbilityTargetKind.Self ? target with { Entity = owner } : target;
		AbilityHandlerResult result;
		try
		{
			result = slot.Ability.Handler.Execute(new AbilityExecution(spec, owner, resolved, CurrentTick, Capabilities));
		}
		catch (Exception e)
		{
			Release(reservation, reserved);
			Emit(sequence, owner, slotIndex, spec.Id, target, AbilityOutcome.HandlerFailed, e.GetType().Name + ": " + e.Message, null);
			return;
		}
		if (!result.Success)
		{
			Release(reservation, reserved);
			Emit(sequence, owner, slotIndex, spec.Id, target, AbilityOutcome.HandlerRejected, result.Reason, result.Payload);
			return;
		}
		// The effect already ran: it is paid for (cooldown/charge) even when the cost commit throws.
		string? commitFailure = null;
		if (reserved)
		{
			try
			{
				_costs!.Commit(reservation);
			}
			catch (Exception e)
			{
				commitFailure = "cost_commit_failed: " + e.Message;
			}
		}
		slot.Cooldown = spec.CooldownTicks;
		if (spec.MaxCharges > 0)
		{
			slot.Charges--;
			if (slot.Recharge == 0)
			{
				slot.Recharge = spec.ChargeRechargeTicks;
			}
		}
		if (commitFailure != null)
		{
			Emit(sequence, owner, slotIndex, spec.Id, target, AbilityOutcome.HandlerFailed, commitFailure, result.Payload);
			return;
		}
		Emit(sequence, owner, slotIndex, spec.Id, target, AbilityOutcome.Succeeded, "", result.Payload);
	}

	private bool EndOwnerCast(EntityId owner, AbilityOutcome outcome, string reason)
	{
		var cast = _casts.Find(c => c.Owner == owner);
		if (cast == null)
		{
			return false;
		}
		EndCast(cast, outcome, reason);
		return true;
	}

	private void EndCast(Cast cast, AbilityOutcome outcome, string reason)
	{
		_casts.Remove(cast);
		Release(cast.Reservation, cast.HasReservation);
		Emit(cast.Sequence, cast.Owner, cast.SlotIndex, cast.Slot.Ability.Spec.Id, cast.Target, outcome, reason, null);
	}

	private void Release(long reservation, bool reserved)
	{
		if (reserved)
		{
			_costs!.Release(reservation);
		}
	}

	private void Emit(long sequence, EntityId owner, int slot, string ability, AbilityTarget target, AbilityOutcome outcome, string reason, object? payload) =>
		_results.Add(new AbilityResult(CurrentTick, sequence, owner, slot, ability, target, outcome, reason, payload));

	private bool TryGetSlot(EntityId owner, int index, out Slot slot)
	{
		slot = null!;
		if (!_owners.TryGetValue(owner, out var slots) || index < 0 || index >= slots.Count || slots[index] == null)
		{
			return false;
		}
		slot = slots[index]!;
		return true;
	}

	/// <summary>The E-03 style reason string of a refusal.</summary>
	public static string Reason(AbilityOutcome outcome) => outcome switch
	{
		AbilityOutcome.InvalidSlot => "invalid_slot",
		AbilityOutcome.Passive => "passive",
		AbilityOutcome.OwnerDestroyed => "owner_destroyed",
		AbilityOutcome.Unavailable => "unavailable",
		AbilityOutcome.Busy => "busy",
		AbilityOutcome.OnCooldown => "on_cooldown",
		AbilityOutcome.NoCharges => "no_charges",
		AbilityOutcome.TargetKindMismatch => "target_kind_mismatch",
		AbilityOutcome.TargetMissing => "target_missing",
		AbilityOutcome.TargetDead => "target_dead",
		AbilityOutcome.InvalidTarget => "invalid_target",
		AbilityOutcome.OutOfRange => "out_of_range",
		AbilityOutcome.TargetLayer => "target_layer",
		AbilityOutcome.CostRejected => "cost_rejected",
		_ => "",
	};
}

/// <summary>Adapts a C-19 <see cref="IAbilityEffect"/> (and <see cref="DamageSystem"/>) to the runtime's handler contract.</summary>
public sealed class AbilityEffectHandler : IAbilityHandler
{
	private readonly IAbilityEffect _effect;
	private readonly DamageSystem _damage;

	public AbilityEffectHandler(IAbilityEffect effect, DamageSystem damage)
	{
		_effect = effect;
		_damage = damage;
	}

	public AbilityHandlerResult Execute(in AbilityExecution execution)
	{
		if (execution.Spec.Payload is not AbilityDefinition definition)
		{
			return AbilityHandlerResult.Reject("no_definition");
		}
		_effect.Apply(new AbilityContext(definition, execution.Owner, execution.Target.Entity, _damage));
		return AbilityHandlerResult.Ok();
	}
}
