namespace Cohors.Combat;

using Godot;
using Godot.Collections;
using Cohors.Attributes;
using Cohors.Core;

/// <summary>
/// GDScript-facing handle on one <see cref="DamageModel"/> (M6-01). Node entities' DamageableComponent
/// owns one and delegates every health rule to it; it holds no health arithmetic of its own. Results
/// cross the boundary as a Dictionary: raw (before resolution), requested (the resolved amount that reached health),
/// applied, overkill, remaining, destroyed, absorbed (by layers), layers (one Dictionary per layer reached), downed,
/// downed_damage and killer (#455).
/// With <see cref="set_damage_types"/> (#337), every hit first goes through a
/// <see cref="DamageTypeMatrixResolver"/> for this entity's armor class: the same seam, resolved once, as
/// <see cref="DamageSystem"/>. Without it the raw amount is applied unchanged.
/// Absorption layers (#378): <see cref="add_layer"/> gives the model a shield or barrier (the Node
/// <c>ShieldComponent</c> adds one), <see cref="tick_layer"/> regenerates it, and hit results list what each layer took.
/// Downed state (#455): <see cref="configure_downed"/> opts the entity in (the Node <c>DownedComponent</c> does);
/// hit results then carry <c>downed</c>, <c>downed_damage</c> and <c>killer</c>, and <see cref="tick_downed"/>,
/// <see cref="start_rescue"/> and <see cref="stop_rescue"/> drive the bleed-out and the rescue.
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

	/// <summary>Starts a new model at full health without layers. Use <see cref="set_max_health"/> to change a live one.</summary>
	public void configure(int maxHealth, bool isRepairable)
	{
		var rules = _model.DownedRules;
		_model = new DamageModel(maxHealth, isRepairable);
		_model.SetDownedRules(rules);
		_layerArmor.Clear();
	}

	/// <summary>
	/// Opts the entity into the downed state (#455). <paramref name="rules"/> keys: <c>bleed_out_ticks</c> (int, 0 or
	/// less: no timer), <c>finish_damage</c> (int, damage while down that finishes it once exceeded; negative: never),
	/// <c>rescue_ticks</c> (int, at least 1), <c>rescue_health_share</c> (0..1) and <c>restart_interrupted</c> (bool).
	/// </summary>
	public void configure_downed(Dictionary rules)
	{
		_model.SetDownedRules(new DownedRules(
			rules.TryGetValue("bleed_out_ticks", out var bleed) ? bleed.AsInt32() : 0,
			rules.TryGetValue("finish_damage", out var finish) ? finish.AsInt32() : 0,
			rules.TryGetValue("rescue_ticks", out var rescue) ? rescue.AsInt32() : 1,
			rules.TryGetValue("rescue_health_share", out var share) ? share.AsSingle() : 0f,
			rules.TryGetValue("restart_interrupted", out var restart) && restart.AsBool()));
	}

	/// <summary>Opts the entity out of the downed state: health at zero destroys it again.</summary>
	public void clear_downed() => _model.SetDownedRules(null);

	public bool has_downed_rules() => _model.DownedRules != null;

	public bool is_downed() => _model.IsDowned;

	/// <summary><paramref name="rescuer"/> (an EntityId) starts working on this downed entity. False when it is not down or the rescuer already works.</summary>
	public bool start_rescue(long rescuer) => _model.StartRescue(EntityId.FromGodot(rescuer));

	/// <summary>The rescuer stopped. False when it was not working on this entity.</summary>
	public bool stop_rescue(long rescuer) => _model.StopRescue(EntityId.FromGodot(rescuer));

	/// <summary>
	/// One simulation tick of the downed state: a Dictionary with <c>outcome</c> (a <see cref="DownedOutcome"/> value:
	/// 0 none, 1 bled out, 2 rescued), <c>killer</c> (who put it down), <c>rescuer</c> (the first rescuer still working)
	/// and <c>health</c> (after the step).
	/// </summary>
	public Dictionary tick_downed()
	{
		var outcome = _model.TickDowned(out var ended);
		return new Dictionary
		{
			["outcome"] = (int)outcome,
			["killer"] = (ended?.DownedBy ?? EntityId.Invalid).ToGodot(),
			["rescuer"] = (ended?.Rescuer ?? EntityId.Invalid).ToGodot(),
			["health"] = _model.CurrentHealth,
		};
	}

	/// <summary>
	/// Destroys the downed entity now (#478; read <see cref="get_downed_by"/> first for the killer). False when it
	/// was not down and nothing changed.
	/// </summary>
	public bool lose_downed() => _model.LoseDowned(out _);

	/// <summary>Ticks left before the downed entity bleeds out; -1 when it is not down or the rules have no timer.</summary>
	public int get_bleed_out_ticks_left() => _model.Downed?.BleedOutTicksLeft ?? -1;

	/// <summary>Ticks of rescue work still needed; -1 when it is not down.</summary>
	public int get_rescue_ticks_left() =>
		_model.Downed is { } d ? System.Math.Max(System.Math.Max(d.Rules.RescueTicks, 1) - d.RescueProgress, 0) : -1;

	/// <summary>Rescue work done (0..1); 0 when it is not down.</summary>
	public float get_rescue_progress() =>
		_model.Downed is { } d ? System.Math.Clamp((float)d.RescueProgress / System.Math.Max(d.Rules.RescueTicks, 1), 0f, 1f) : 0f;

	/// <summary>The first rescuer still working, or EntityId.INVALID.</summary>
	public long get_rescuer() => (_model.Downed?.Rescuer ?? EntityId.Invalid).ToGodot();

	/// <summary>Every rescuer working, in the order they started.</summary>
	public long[] get_rescuers()
	{
		var rescuers = _model.Downed?.Rescuers;
		if (rescuers == null)
		{
			return System.Array.Empty<long>();
		}
		var ids = new long[rescuers.Count];
		for (int i = 0; i < ids.Length; i++)
		{
			ids[i] = rescuers[i].ToGodot();
		}
		return ids;
	}

	/// <summary>Who put the entity down (it gets the kill), or EntityId.INVALID when it is not down.</summary>
	public long get_downed_by() => (_model.Downed?.DownedBy ?? EntityId.Invalid).ToGodot();

	/// <summary>Damage taken while down.</summary>
	public int get_downed_damage() => _model.Downed?.DamageTaken ?? 0;

	/// <summary>
	/// Changes the maximum in place (#445); <paramref name="policy"/> is a <see cref="MaxHealthPolicy"/> value
	/// for current health. Layers, armor, damage types and the attribute binding stay. Never kills or revives
	/// (see <see cref="DamageModel.SetMaxHealth"/>). True when the maximum or current health changed.
	/// </summary>
	public bool set_max_health(int maxHealth, int policy) => _model.SetMaxHealth(maxHealth, (MaxHealthPolicy)policy);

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
		var wasDown = _model.Downed;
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
			["downed"] = r.Downed,
			["downed_damage"] = r.DownedDamage,
			// Who gets the kill (#455): the one that put a downed entity down, otherwise the attacker.
			["killer"] = (r.Destroyed ? wasDown?.DownedBy ?? request.Attacker : EntityId.Invalid).ToGodot(),
		};
	}

	/// <summary>An untyped hit: <see cref="apply_typed_damage"/> with no damage type, so a table leaves it unchanged.</summary>
	public Dictionary apply_damage(int amount) =>
		apply_typed_damage(amount, EntityId.Invalid.ToGodot(), EntityId.Invalid.ToGodot(), "", (int)DamageSourceKind.Attack);

	/// <summary>Returns the health restored.</summary>
	public int repair(int amount) => _model.Repair(amount);
}
