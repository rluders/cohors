namespace Cohors.Gameplay;

using Godot;
using Godot.Collections;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Movement;

/// <summary>
/// GDScript-facing handle on one <see cref="AbilityRuntime"/> (M10-02). GDScript authors definitions (a
/// Dictionary) and the game-specific handler (a Callable); C# owns validation, cooldowns, charges and ordering.
/// The boundary is crossed in batches, never per entity per frame: target states arrive as one packed array
/// per tick (<see cref="set_target_states"/>), results leave as one Array per tick (<see cref="drain_results"/>),
/// and a handler Callable runs only when an activation is accepted.
/// Definition keys: id, target_kind (0 none, 1 self, 2 entity, 3 ground point), target_rule (0 hostile,
/// 1 friendly, 2 any), target_layers (a <see cref="TargetLayerMask"/> int; all layers by default), range, cooldown_ticks, cast_ticks, max_charges, charge_recharge_ticks, passive, cost, payload.
/// Handler: <c>func(owner: int, target_kind: int, target: int, x: float, y: float, tick: int, payload) -> Dictionary</c>
/// returning <c>{ok: bool, reason: String, payload: Variant}</c>.
/// </summary>
[GlobalClass]
public partial class AbilityRuntimeBridge : RefCounted
{
	private sealed class CallableHandler : IAbilityHandler
	{
		private readonly Callable _callable;
		public CallableHandler(Callable callable) => _callable = callable;

		public AbilityHandlerResult Execute(in AbilityExecution e)
		{
			var payload = e.Spec.Payload is Variant v ? v : default;
			var reply = _callable.Call(e.Owner.ToGodot(), (int)e.Target.Kind, e.Target.Entity.ToGodot(), e.Target.Point.X, e.Target.Point.Y, e.Tick, payload);
			if (reply.VariantType != Variant.Type.Dictionary)
			{
				return AbilityHandlerResult.Reject("handler_returned_no_dictionary");
			}
			var d = reply.AsGodotDictionary();
			var ok = d.TryGetValue("ok", out var okValue) && okValue.AsBool();
			var reason = d.TryGetValue("reason", out var r) ? r.AsString() : "";
			object? result = d.TryGetValue("payload", out var p) ? (object)p : null;
			return new AbilityHandlerResult(ok, reason, result);
		}
	}

	private sealed class TargetTable : ITargetSource
	{
		public readonly System.Collections.Generic.Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	private sealed class CallableCosts : IAbilityCostPolicy
	{
		public Callable Reserve, Commit, Release;
		public bool TryReserve(EntityId owner, AbilitySpec spec, out long reservation)
		{
			var cost = spec.Cost is Variant v ? v : default;
			reservation = Reserve.Call(owner.ToGodot(), spec.Id, cost).AsInt64();
			return reservation != 0;
		}
		void IAbilityCostPolicy.Commit(long reservation) => Commit.Call(reservation);
		void IAbilityCostPolicy.Release(long reservation) => Release.Call(reservation);
	}

	private readonly TargetTable _targets = new();
	private readonly CallableCosts _costs = new();
	private AbilityRuntime _runtime;

	public AbilityRuntimeBridge()
	{
		_runtime = new AbilityRuntime(_targets, null, _costs);
	}

	/// <summary>The runtime behind this bridge, for other C# bridges that activate through it (M10-04 team capabilities).</summary>
	internal AbilityRuntime Runtime => _runtime;

	/// <summary>
	/// Optional cost seam: reserve(owner, ability_id, cost) -> int (0 rejects), commit(id), release(id). All three must
	/// be bound methods (<c>economy.reserve</c>): if one is a GDScript lambda or has no valid object, none is kept
	/// (<c>push_error</c>, false) and the previous ones stay.
	/// </summary>
	public bool set_cost_callables(Callable reserve, Callable commit, Callable release)
	{
		const string setter = "AbilityRuntimeBridge.set_cost_callables";
		if (!BoundCallable.Check(reserve, setter, "reserve callable", "economy.reserve")
			|| !BoundCallable.Check(commit, setter, "commit callable", "economy.commit")
			|| !BoundCallable.Check(release, setter, "release callable", "economy.release"))
		{
			return false;
		}
		_costs.Reserve = reserve;
		_costs.Commit = commit;
		_costs.Release = release;
		return true;
	}

	/// <summary>
	/// Replaces the target table in one call: ids, and per id x, y, height, team, alive, layer (6 floats; the
	/// layer is a <see cref="TargetLayer"/> id, e.g. <c>TargetLayers.of(node)</c>).
	/// </summary>
	public bool set_target_states(long[] ids, float[] data)
	{
		if (data.Length != ids.Length * TargetStateStride)
		{
			return false;
		}
		_targets.States.Clear();
		for (var i = 0; i < ids.Length; i++)
		{
			var o = i * TargetStateStride;
			_targets.States[EntityId.FromGodot(ids[i])] =
				new TargetState(new Vec2(data[o], data[o + 1]), data[o + 2], (int)data[o + 3], data[o + 4] != 0f,
					Layer: TargetLayer.FromGodot((long)data[o + 5]));
		}
		return true;
	}

	private const int TargetStateStride = 6;

	private static int Int(Dictionary d, string key, int fallback) => d.TryGetValue(key, out var v) ? v.AsInt32() : fallback;

	/// <summary>
	/// Registers an ability run by <paramref name="handler"/> (see the class summary). False when the id is taken or
	/// invalid, or when the handler is not a bound method (<c>effects.cast</c>): a GDScript lambda, or a callable
	/// without a valid object, cannot be called later, so it is refused with <c>push_error</c>.
	/// </summary>
	public bool register_ability(Dictionary definition, Callable handler)
	{
		if (!BoundCallable.Check(handler, "AbilityRuntimeBridge.register_ability", "handler", "effects.cast"))
		{
			return false;
		}
		var spec = new AbilitySpec
		{
			Id = definition.TryGetValue("id", out var id) ? id.AsString() : "",
			Passive = definition.TryGetValue("passive", out var passive) && passive.AsBool(),
			TargetKind = (AbilityTargetKind)Int(definition, "target_kind", (int)AbilityTargetKind.Entity),
			TargetRule = (AbilityTargetRule)Int(definition, "target_rule", (int)AbilityTargetRule.Hostile),
			TargetLayers = definition.TryGetValue("target_layers", out var layers) ? TargetLayer.MaskFromGodot(layers.AsInt64()) : TargetLayerMask.All,
			Range = definition.TryGetValue("range", out var range) ? range.AsSingle() : 0f,
			CooldownTicks = Int(definition, "cooldown_ticks", 0),
			CastTicks = Int(definition, "cast_ticks", 0),
			MaxCharges = Int(definition, "max_charges", 0),
			ChargeRechargeTicks = Int(definition, "charge_recharge_ticks", 0),
			Cost = definition.TryGetValue("cost", out var cost) && cost.VariantType != Variant.Type.Nil ? (object)cost : null,
			Payload = definition.TryGetValue("payload", out var payload) ? (object)payload : null,
		};
		return _runtime.Register(spec, new CallableHandler(handler));
	}

	public int grant(long owner, string abilityId) => _runtime.Grant(EntityId.FromGodot(owner), abilityId);

	/// <summary>Grants a second slot of an ability the owner already has (the host explicitly allows duplicates).</summary>
	public int grant_duplicate(long owner, string abilityId) => _runtime.Grant(EntityId.FromGodot(owner), abilityId, allowDuplicate: true);

	public bool revoke_slot(long owner, int slot) => _runtime.Revoke(EntityId.FromGodot(owner), slot);
	public bool remove_owner(long owner) => _runtime.RemoveOwner(EntityId.FromGodot(owner));

	/// <summary>Stages an activation; returns its sequence number. Resolved at the next <see cref="tick"/>.</summary>
	public long submit(long owner, int slot, int targetKind, long targetEntity, float x, float y)
	{
		var kind = (AbilityTargetKind)targetKind;
		var target = new AbilityTarget(kind, EntityId.FromGodot(targetEntity), new Vec2(x, y));
		return _runtime.Submit(EntityId.FromGodot(owner), slot, target);
	}

	public bool cancel_request(long sequence) => _runtime.CancelRequest(sequence);
	public bool cancel(long owner) => _runtime.Cancel(EntityId.FromGodot(owner));
	public bool interrupt(long owner, string reason) => _runtime.Interrupt(EntityId.FromGodot(owner), reason);

	/// <summary>Emitted at the end of every <see cref="tick"/>, after its cooldowns, charges and activations changed:
	/// a HUD (the command card, #415) reads the slots it shows then, instead of every frame.</summary>
	[Signal] public delegate void tickedEventHandler(long tick);

	public void tick(long tick)
	{
		_runtime.Tick(tick);
		EmitSignal(SignalName.ticked, tick);
	}

	public int get_cooldown_remaining(long owner, int slot) => _runtime.CooldownRemaining(EntityId.FromGodot(owner), slot);
	public int get_charges(long owner, int slot) => _runtime.Charges(EntityId.FromGodot(owner), slot);

	/// <summary>True while the owner is casting (cast_ticks): another activation of it is refused as busy (#415).</summary>
	public bool is_casting(long owner) => _runtime.IsCasting(EntityId.FromGodot(owner));

	/// <summary>Sets a slot's remaining cooldown in ticks (negative counts as 0), so a slot moved to another owner
	/// keeps its cooldown (#415). False for an unknown or revoked slot.</summary>
	public bool set_cooldown_remaining(long owner, int slot, int ticks) =>
		_runtime.SetCooldown(EntityId.FromGodot(owner), slot, ticks);

	/// <summary>
	/// The owner's live slots in slot order, as Dictionaries: slot, ability_id, target_kind (from the registered
	/// definition), passive, cooldown_remaining, charges, cooldown_ticks and max_charges (the definition's, #415).
	/// Revoked slots are skipped; an unknown owner gives an empty Array. Read-only: for a command card (#407).
	/// </summary>
	public Array<Dictionary> get_slots(long owner)
	{
		var slots = new System.Collections.Generic.List<AbilitySlotState>();
		_runtime.CopySlots(EntityId.FromGodot(owner), slots);
		var list = new Array<Dictionary>();
		foreach (var s in slots)
		{
			list.Add(new Dictionary
			{
				["slot"] = s.Slot,
				["ability_id"] = s.AbilityId,
				["target_kind"] = (int)s.TargetKind,
				["passive"] = s.Passive,
				["cooldown_remaining"] = s.CooldownRemaining,
				["charges"] = s.Charges,
				["cooldown_ticks"] = s.CooldownTicks,
				["max_charges"] = s.MaxCharges,
			});
		}
		return list;
	}

	/// <summary>All terminal results since the last call, as Dictionaries: tick, sequence, owner, slot, ability, outcome (name), reason, payload.</summary>
	public Array<Dictionary> drain_results()
	{
		var list = new Array<Dictionary>();
		foreach (var r in _runtime.Results)
		{
			list.Add(new Dictionary
			{
				["tick"] = r.Tick,
				["sequence"] = r.Sequence,
				["owner"] = r.Owner.ToGodot(),
				["slot"] = r.Slot,
				["ability"] = r.Ability,
				["outcome"] = r.Outcome.ToString(),
				["reason"] = r.Reason,
				["payload"] = r.Payload is Variant v ? v : default,
			});
		}
		_runtime.ClearResults();
		return list;
	}
}
