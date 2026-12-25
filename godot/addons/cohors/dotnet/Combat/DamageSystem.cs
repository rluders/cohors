namespace Cohors.Combat;

using System.Collections.Generic;
using Cohors.Attributes;
using Cohors.Core;

/// <summary>
/// E-04 <c>DamageApplied</c>: emitted once per application that removed health. <see cref="DamageType"/> and
/// <see cref="Kind"/> are the <see cref="DamageRequest.Type"/> and <see cref="DamageRequest.Source"/> of the
/// request, so a presenter can tell a bullet from a blast (#375).
/// </summary>
public readonly record struct DamageApplied(EntityId Target, EntityId Source, int Amount, int Overkill, int Remaining,
	DamageTypeId DamageType = default, DamageSourceKind Kind = DamageSourceKind.Attack);

/// <summary>
/// E-04 <c>EntityDestroyed</c>: emitted once, by the application that took health to zero.
/// <see cref="DamageType"/> and <see cref="Kind"/> are those of the killing request (#375).
/// </summary>
public readonly record struct EntityDestroyed(EntityId Entity, EntityId Killer,
	DamageTypeId DamageType = default, DamageSourceKind Kind = DamageSourceKind.Attack);

/// <summary>
/// #378: one absorption layer took part of a hit (<see cref="Amount"/> may be 0 when the layer was immune).
/// <see cref="Remaining"/> is the layer's value after it. <see cref="DamageType"/> and <see cref="Kind"/> are
/// those of the request, also when the layers took the whole hit and no <see cref="DamageApplied"/> follows (#393).
/// </summary>
public readonly record struct DamageAbsorbed(EntityId Target, EntityId Source, int Layer, int Amount, int Remaining,
	DamageTypeId DamageType = default, DamageSourceKind Kind = DamageSourceKind.Attack);

/// <summary>
/// #378: emitted once by the hit that took a layer to zero. <see cref="DamageType"/> and <see cref="Kind"/> are
/// those of the breaking request (#393).
/// </summary>
public readonly record struct ShieldBroken(EntityId Target, EntityId Source, int Layer,
	DamageTypeId DamageType = default, DamageSourceKind Kind = DamageSourceKind.Attack);

/// <summary>#378: emitted once when a broken layer regenerates above zero.</summary>
public readonly record struct ShieldRestored(EntityId Target, int Layer);

/// <summary>
/// How damage reaches a simulation entity (M6-01): simulation code calls
/// <see cref="Apply"/> with the target <see cref="EntityId"/>; the system looks up that entity's
/// <see cref="DamageModel"/> and appends E-04 events to a buffer the host drains after the tick
/// (and forwards to the event channel). Node entities reach the same model through
/// <see cref="DamageModelBridge"/>. Deterministic: no clocks, no randomness; events keep call order.
/// Every source (attack, projectile, ability, area) goes through <see cref="Apply"/> with a
/// <see cref="DamageRequest"/>, so the optional <see cref="Resolver"/> (#337) runs exactly once per request.
/// The system is also the armor-class registry: each registered entity has an <see cref="ArmorClassId"/>.
/// Absorption layers (#378): <see cref="AddLayer"/> gives an entity a shield or a barrier, <see cref="Tick"/>
/// regenerates them once per simulation tick, and hits record <see cref="DamageAbsorbed"/> and
/// <see cref="ShieldBroken"/> before the E-04 events; <see cref="DamageApplied"/> keeps meaning "health removed".
/// </summary>
public sealed class DamageSystem : IArmorClassSource, IProjectileDamageSink
{
	private readonly Dictionary<EntityId, DamageModel> _models = new();
	private readonly Dictionary<EntityId, ArmorClassId> _armor = new();
	private readonly List<DamageApplied> _applied = new();
	private readonly List<EntityDestroyed> _destroyed = new();
	private readonly List<DamageAbsorbed> _absorbed = new();
	private readonly List<ShieldBroken> _broken = new();
	private readonly List<ShieldRestored> _restored = new();
	// Entities with at least one layer, sorted by packed id: Tick walks them in a fixed order.
	private readonly List<EntityId> _shielded = new();
	private long _attributesRevision = -1;

	public int Count => _models.Count;

	/// <summary>
	/// Turns a raw request into the health to remove, once, before the model subtracts it. Null (the
	/// default) applies the raw amount unchanged.
	/// </summary>
	public IDamageResolver? Resolver { get; set; }

	/// <summary>
	/// The attribute set (M10-01) layers with <see cref="AbsorptionLayerSpec.Attributes"/> read their maximum and
	/// regeneration from (#378). Read when a layer is added and by <see cref="Tick"/> when the set's revision changed.
	/// </summary>
	public AttributeSet? Attributes
	{
		get => _attributes;
		set
		{
			_attributes = value;
			_attributesRevision = -1;
		}
	}

	private AttributeSet? _attributes;

	/// <summary>Registers (or replaces) the model and armor class for <paramref name="id"/> and returns the model. A replaced model's layers are gone.</summary>
	public DamageModel Register(EntityId id, int maxHealth, bool isRepairable = true, ArmorClassId armor = default)
	{
		var model = new DamageModel(maxHealth, isRepairable);
		_models[id] = model;
		RemoveShielded(id);
		SetArmorClass(id, armor);
		return model;
	}

	public bool Unregister(EntityId id)
	{
		_armor.Remove(id);
		RemoveShielded(id);
		return _models.Remove(id);
	}

	/// <summary>
	/// Adds a full absorption layer to a registered entity, or replaces its layer with the same key (#378).
	/// False for an unknown entity or when it already holds <see cref="DamageModel.MaxLayers"/> other layers.
	/// </summary>
	public bool AddLayer(EntityId id, in AbsorptionLayerSpec spec)
	{
		if (!_models.TryGetValue(id, out var model) || !model.AddLayer(spec))
		{
			return false;
		}
		if (_attributes != null && !spec.Attributes.IsNone)
		{
			spec.Attributes.Apply(_attributes, id, model.FindLayer(spec.Key)!);
		}
		int at = _shielded.BinarySearch(id, IdOrder.Instance);
		if (at < 0)
		{
			_shielded.Insert(~at, id);
		}
		return true;
	}

	/// <summary>Removes a layer (a barrier that expired). False when the entity or the layer is unknown.</summary>
	public bool RemoveLayer(EntityId id, int key)
	{
		if (!_models.TryGetValue(id, out var model) || !model.RemoveLayer(key))
		{
			return false;
		}
		if (model.Layers.Count == 0)
		{
			RemoveShielded(id);
		}
		return true;
	}

	/// <summary>
	/// Advances every layer by <paramref name="deltaSeconds"/> (#378), entities in packed <see cref="EntityId"/>
	/// order, and records a <see cref="ShieldRestored"/> per layer that came back. Call it once per simulation
	/// tick with the fixed step. Attribute-driven layers are refreshed first when <see cref="Attributes"/> changed.
	/// </summary>
	public void Tick(float deltaSeconds)
	{
		bool refresh = _attributes != null && _attributes.Revision != _attributesRevision;
		foreach (var id in _shielded)
		{
			var model = _models[id];
			if (refresh)
			{
				foreach (var layer in model.Layers)
				{
					if (!layer.Spec.Attributes.IsNone)
					{
						layer.Spec.Attributes.Apply(_attributes!, id, layer);
					}
				}
			}
			int restored = model.Tick(deltaSeconds);
			for (int i = 0; restored != 0; i++, restored >>= 1)
			{
				if ((restored & 1) != 0)
				{
					_restored.Add(new ShieldRestored(id, model.Layers[i].Key));
				}
			}
		}
		if (refresh)
		{
			_attributesRevision = _attributes!.Revision;
		}
	}

	/// <summary>Changes the armor class of a registered entity. Returns false for an unknown entity.</summary>
	public bool SetArmorClass(EntityId id, ArmorClassId armor)
	{
		if (!_models.ContainsKey(id))
		{
			return false;
		}
		if (armor.IsNone)
		{
			_armor.Remove(id);
		}
		else
		{
			_armor[id] = armor;
		}
		return true;
	}

	/// <summary>The armor class given at registration; <see cref="ArmorClassId.None"/> for unknown entities.</summary>
	public ArmorClassId ArmorClassOf(EntityId id) => _armor.TryGetValue(id, out var armor) ? armor : ArmorClassId.None;

	public bool TryGetModel(EntityId id, out DamageModel model) => _models.TryGetValue(id, out model!);

	/// <summary>
	/// Resolves <paramref name="request"/> through <see cref="Resolver"/> (once) and applies the result to
	/// its target. Unknown targets are ignored (default result, the resolver is not called).
	/// <see cref="DamageRequest.Attacker"/> becomes the source of the E-04 events; its type and source kind
	/// are copied onto them.
	/// </summary>
	public DamageResult Apply(in DamageRequest request)
	{
		if (!_models.TryGetValue(request.Target, out var model))
		{
			return default;
		}
		var target = request.Target;
		var source = request.Attacker;
		var result = model.Apply(request, Resolver);
		foreach (var hit in model.LastLayerHits)
		{
			_absorbed.Add(new DamageAbsorbed(target, source, hit.Key, hit.Absorbed, hit.Remaining,
				request.Type, request.Source));
			if (hit.Broken)
			{
				_broken.Add(new ShieldBroken(target, source, hit.Key, request.Type, request.Source));
			}
		}
		if (result.Applied > 0)
		{
			_applied.Add(new DamageApplied(target, source, result.Applied, result.Overkill, result.Remaining,
				request.Type, request.Source));
		}
		if (result.Destroyed)
		{
			_destroyed.Add(new EntityDestroyed(target, source, request.Type, request.Source));
		}
		return result;
	}

	/// <summary>A projectile simulation can use the system as its sink: hits resolve like every other source.</summary>
	int IProjectileDamageSink.Apply(in DamageRequest request) => Apply(request).Applied;

	public int Repair(EntityId target, int amount) =>
		_models.TryGetValue(target, out var model) ? model.Repair(amount) : 0;

	public IReadOnlyList<DamageApplied> AppliedEvents => _applied;
	public IReadOnlyList<EntityDestroyed> DestroyedEvents => _destroyed;
	public IReadOnlyList<DamageAbsorbed> AbsorbedEvents => _absorbed;
	public IReadOnlyList<ShieldBroken> BrokenEvents => _broken;
	public IReadOnlyList<ShieldRestored> RestoredEvents => _restored;

	/// <summary>Clears every buffer once the host has delivered them.</summary>
	public void ClearEvents()
	{
		_applied.Clear();
		_destroyed.Clear();
		_absorbed.Clear();
		_broken.Clear();
		_restored.Clear();
	}

	private void RemoveShielded(EntityId id)
	{
		int at = _shielded.BinarySearch(id, IdOrder.Instance);
		if (at >= 0)
		{
			_shielded.RemoveAt(at);
		}
	}

	private sealed class IdOrder : IComparer<EntityId>
	{
		public static readonly IdOrder Instance = new();

		public int Compare(EntityId a, EntityId b) => a.Packed.CompareTo(b.Packed);
	}
}
