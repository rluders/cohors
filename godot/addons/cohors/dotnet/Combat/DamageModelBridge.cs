namespace RTSFramework.Combat;

using Godot;
using Godot.Collections;
using RTSFramework.Attributes;
using RTSFramework.Core;

/// <summary>
/// GDScript-facing handle on one <see cref="DamageModel"/> (M6-01). Node entities' DamageableComponent
/// owns one and delegates every health rule to it; it holds no health arithmetic of its own. Results
/// cross the boundary as a Dictionary: raw (before resolution), requested (the resolved amount that reached health),
/// applied, overkill, remaining, destroyed, absorbed (by layers) and layers (one Dictionary per layer reached).
/// With <see cref="set_damage_types"/> (#337), every hit first goes through a
/// <see cref="DamageTypeMatrixResolver"/> for this entity's armor class: the same seam, resolved once, as
/// <see cref="DamageSystem"/>. Without it the raw amount is applied unchanged.
/// Absorption layers (#378): <see cref="add_layer"/> gives the model a shield or barrier (the Node
/// <c>ShieldComponent</c> adds one), <see cref="tick_layer"/> regenerates it, and hit results list what each layer took.
/// </summary>
[GlobalClass]
public partial class DamageModelBridge : RefCounted
{
	private sealed class FixedArmor : IArmorClassSource
	{
		public ArmorClassId Armor;

		public ArmorClassId ArmorClassOf(EntityId entity) => Armor;
	}

	private DamageModel _model = new(0);
	// The damage type names the bound matrix was compiled with: ids stay consistent if the resource changes later.
	private string[]? _typeNames;
	private IDamageResolver? _resolver;
	private readonly System.Collections.Generic.HashSet<string> _warned = new();
	private DamageTypeMatrixResource? _types;
	// Layer key -> armor class name, so a later set_damage_types re-reads the ids.
	private readonly System.Collections.Generic.Dictionary<int, string> _layerArmor = new();
	private AttributeBridge? _attributes;
	private EntityId _attributeEntity = EntityId.Invalid;
	private long _attributesRevision = -1;

	public void configure(int maxHealth, bool isRepairable)
	{
		_model = new DamageModel(maxHealth, isRepairable);
		_layerArmor.Clear();
	}

	public void set_repairable(bool isRepairable) => _model.IsRepairable = isRepairable;

	public int get_max_health() => _model.MaxHealth;
	public int get_current_health() => _model.CurrentHealth;
	public bool is_alive() => _model.IsAlive;

	/// <summary>
	/// Resolves hits through <paramref name="types"/> against <paramref name="armorClass"/> ("" = no armor).
	/// Null removes the resolver. Warns when the armor class is not listed in the table. The table is read
	/// once, here: call it again after editing the resource.
	/// </summary>
	public void set_damage_types(DamageTypeMatrixResource? types, string armorClass)
	{
		_warned.Clear();
		_types = types;
		if (types == null)
		{
			_resolver = null;
			_typeNames = null;
			foreach (var layer in _model.Layers)
			{
				layer.Armor = ArmorClassId.None;
			}
			return;
		}
		if (!types.has_armor_class(armorClass))
		{
			GD.PushWarning($"DamageModelBridge: armor class \"{armorClass}\" is not in the damage type table; the entity takes unmodified damage.");
		}
		var matrix = types.ToMatrix();
		_typeNames = (string[])types.DamageTypes.Clone();
		_resolver = new DamageTypeMatrixResolver(matrix, new FixedArmor { Armor = types.ArmorClassOf(armorClass) });
		foreach (var layer in _model.Layers)
		{
			layer.Armor = LayerArmor(_layerArmor.TryGetValue(layer.Key, out var name) ? name : "");
		}
	}

	/// <summary>
	/// Adds a full absorption layer or replaces the one with the same <c>key</c> (#378). <paramref name="spec"/> keys:
	/// <c>key</c> (int, required), <c>maximum</c> (int), <c>regeneration</c> (per second), <c>delay</c> (seconds),
	/// <c>armor_class</c> (a name in the damage type table; "" = raw damage), <c>stops_overflow</c> (bool),
	/// <c>order</c> (int, lower is hit first), <c>maximum_attribute</c> and <c>regeneration_attribute</c> (attribute
	/// ids of the bound <see cref="bind_attributes"/> set, -1 = none). False when the model is full.
	/// </summary>
	public bool add_layer(Dictionary spec)
	{
		int key = spec.TryGetValue("key", out var k) ? k.AsInt32() : 0;
		string armor = spec.TryGetValue("armor_class", out var a) ? a.AsString() : "";
		var layer = new AbsorptionLayerSpec(key,
			spec.TryGetValue("maximum", out var max) ? max.AsInt32() : 0,
			spec.TryGetValue("regeneration", out var regen) ? regen.AsSingle() : 0f,
			spec.TryGetValue("delay", out var delay) ? delay.AsSingle() : 0f)
		{
			Armor = LayerArmor(armor),
			StopsOverflow = spec.TryGetValue("stops_overflow", out var stops) && stops.AsBool(),
			Order = spec.TryGetValue("order", out var order) ? order.AsInt32() : 0,
			Attributes = new ShieldAttributes(AttributeOf(spec, "maximum_attribute"), AttributeOf(spec, "regeneration_attribute")),
		};
		if (!_model.AddLayer(layer))
		{
			return false;
		}
		_layerArmor[key] = armor;
		var added = _model.FindLayer(key)!;
		if (_attributes?.Set is { } set && !layer.Attributes.IsNone)
		{
			layer.Attributes.Apply(set, _attributeEntity, added);
		}
		return true;
	}

	public bool remove_layer(int key)
	{
		_layerArmor.Remove(key);
		return _model.RemoveLayer(key);
	}

	/// <summary>
	/// The attribute set (M10-01) layers with attribute ids read their maximum and regeneration from, for
	/// <paramref name="entity"/> (this entity's EntityId). Null unbinds; the layers go back to their authored values.
	/// </summary>
	public void bind_attributes(AttributeBridge? attributes, long entity)
	{
		_attributes = attributes;
		_attributeEntity = EntityId.FromGodot(entity);
		_attributesRevision = -1;
		RefreshAttributes(force: true);
	}

	/// <summary>
	/// Advances one layer's delay and regeneration by <paramref name="delta"/> seconds; true when it came back
	/// from broken. A changed attribute set is read first.
	/// </summary>
	public bool tick_layer(int key, float delta)
	{
		RefreshAttributes(force: false);
		return _model.TickLayer(key, delta);
	}

	/// <summary>One layer as data for presentation: current, maximum, fraction, regeneration, broken. Empty for an unknown key.</summary>
	public Dictionary get_layer(int key)
	{
		var layer = _model.FindLayer(key);
		if (layer == null)
		{
			return new Dictionary();
		}
		return new Dictionary
		{
			["current"] = layer.Current,
			["maximum"] = layer.Maximum,
			["fraction"] = layer.Fraction,
			["regeneration"] = layer.RegenerationPerSecond,
			["broken"] = layer.IsBroken,
		};
	}

	private void RefreshAttributes(bool force)
	{
		var set = _attributes?.Set;
		if (!force && (set == null || set.Revision == _attributesRevision))
		{
			return;
		}
		foreach (var layer in _model.Layers)
		{
			var binding = layer.Spec.Attributes;
			if (binding.IsNone)
			{
				continue;
			}
			if (set != null)
			{
				binding.Apply(set, _attributeEntity, layer);
			}
			else
			{
				layer.SetMaximum(layer.Spec.Maximum);
				layer.SetRegeneration(layer.Spec.RegenerationPerSecond);
			}
		}
		_attributesRevision = set?.Revision ?? -1;
	}

	private ArmorClassId LayerArmor(string name)
	{
		if (_types == null || string.IsNullOrEmpty(name))
		{
			return ArmorClassId.None;
		}
		if (!_types.has_armor_class(name) && _warned.Add("armor:" + name))
		{
			GD.PushWarning($"DamageModelBridge: shield armor class \"{name}\" is not in the damage type table; the layer takes unmodified damage.");
		}
		return _types.ArmorClassOf(name);
	}

	private static AttributeId AttributeOf(Dictionary spec, string name) =>
		spec.TryGetValue(name, out var v) && v.AsInt32() >= 0 ? new AttributeId(v.AsInt32()) : AttributeId.None;

	/// <summary>
	/// Resolves one hit (once) and applies it. <paramref name="damageType"/> is a name of the damage type
	/// table ("" = untyped), <paramref name="sourceKind"/> a <see cref="DamageSourceKind"/> value, and
	/// <paramref name="source"/>/<paramref name="target"/> are EntityIds (the request's attacker and target).
	/// An unknown damage type name is untyped and warns once.
	/// </summary>
	public Dictionary apply_typed_damage(int amount, long source, long target, string damageType, int sourceKind)
	{
		var type = DamageTypeId.Untyped;
		IDamageResolver? resolver = null;
		if (_resolver != null && _typeNames != null)
		{
			type = new DamageTypeId(DamageTypeMatrixResource.IdOf(_typeNames, damageType));
			if (type.IsUntyped && !string.IsNullOrEmpty(damageType) && _warned.Add(damageType))
			{
				GD.PushWarning($"DamageModelBridge: damage type \"{damageType}\" is not in the damage type table; treated as untyped.");
			}
			resolver = _resolver;
		}
		var request = new DamageRequest(EntityId.FromGodot(source), EntityId.FromGodot(target), amount, type,
			(DamageSourceKind)sourceKind);
		var r = _model.Apply(request, resolver);
		var layers = new Array<Dictionary>();
		foreach (var hit in _model.LastLayerHits)
		{
			layers.Add(new Dictionary
			{
				["layer"] = hit.Key,
				["absorbed"] = hit.Absorbed,
				["remaining"] = hit.Remaining,
				["broken"] = hit.Broken,
			});
		}
		return new Dictionary
		{
			["raw"] = amount,
			["requested"] = r.Requested,
			["applied"] = r.Applied,
			["overkill"] = r.Overkill,
			["remaining"] = r.Remaining,
			["destroyed"] = r.Destroyed,
			["absorbed"] = r.Absorbed,
			["layers"] = layers,
		};
	}

	/// <summary>An untyped hit: <see cref="apply_typed_damage"/> with no damage type, so a table leaves it unchanged.</summary>
	public Dictionary apply_damage(int amount) =>
		apply_typed_damage(amount, EntityId.Invalid.ToGodot(), EntityId.Invalid.ToGodot(), "", (int)DamageSourceKind.Attack);

	/// <summary>Returns the health restored.</summary>
	public int repair(int amount) => _model.Repair(amount);
}
