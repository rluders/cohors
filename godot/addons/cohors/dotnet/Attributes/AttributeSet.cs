namespace RTSFramework.Attributes;

using System;
using System.Collections.Generic;
using RTSFramework.Core;

/// <summary>The result of one batch read: every value in the batch was evaluated at <see cref="Revision"/>.</summary>
public readonly record struct AttributeBatchResult(long Revision, int Missing, AttributeError Error);

/// <summary>
/// Attribute values and modifiers for simulation entities (M10-01). The core stores a base value per
/// (entity, attribute) and a list of modifiers per entity; it never decides what an attribute means.
///
/// Evaluation order, per attribute, always recomputed from base and the live modifiers (no running
/// totals, so removing a modifier restores the earlier value exactly):
/// <list type="number">
/// <item>start from the entity's base value, or the definition's <see cref="AttributeDefinition.DefaultBase"/>;</item>
/// <item>add every <see cref="ModifierOp.Add"/> value, summed in modifier-ID order;</item>
/// <item>multiply by every <see cref="ModifierOp.Multiply"/> factor, multiplied in modifier-ID order;</item>
/// <item>if any <see cref="ModifierOp.Override"/> is live, replace the value with the winner's: highest priority, then lowest source, then lowest modifier ID;</item>
/// <item>clamp to the definition's <c>Min..Max</c>. Infinities clamp to the bound; a NaN result (infinity minus infinity) becomes the default base, clamped.</item>
/// </list>
/// Numbers are 32-bit floats (the determinism contract guarantees same build, platform and configuration
/// only). Modifier IDs only grow, and a modifier list stays in ID order, so the summation order, and
/// therefore the result, is the same on every run that issues the same commands in the same order.
///
/// Reads are pure: <see cref="Evaluate"/> and <see cref="EvaluateBatch"/> never change state. Mutations
/// (set base, add, remove, expire, prune) bump <see cref="Revision"/> once per call and mark the touched
/// entities dirty; <see cref="Recompute"/> is the only thing that refreshes the cache, and a read of a
/// dirty entity evaluates fresh instead of trusting it. Not thread-safe: the simulation tick owns it.
/// </summary>
public sealed class AttributeSet
{
	private struct Mod
	{
		public ModifierId Id;
		public int Attribute;
		public ModifierOp Op;
		public float Value;
		public int Priority;
		public ModifierSource Source;
		public long ExpiresAtTick;
	}

	private sealed class Entry
	{
		public float[] Base;
		public float[] Cached;
		public readonly List<Mod> Mods = new();
		public bool Dirty;
		public bool Removed;

		public Entry(int slots)
		{
			Base = new float[slots];
			Array.Fill(Base, float.NaN); // NaN = no explicit base: the definition default applies
			Cached = new float[slots];
		}
	}

	private readonly AttributeRegistry _registry;
	private readonly Dictionary<EntityId, Entry> _entries = new();
	private readonly Dictionary<ModifierId, EntityId> _targets = new();
	private readonly List<Entry> _dirty = new();
	private ulong _nextModifier = 1;
	private long _earliestExpiry = ModifierSpec.NoExpiry;

	public AttributeSet(AttributeRegistry registry)
	{
		_registry = registry;
	}

	public AttributeRegistry Registry => _registry;

	/// <summary>Increases by one for every mutating call that changed something. Reads never change it.</summary>
	public long Revision { get; private set; }

	public int EntityCount => _entries.Count;

	public int ModifierCount => _targets.Count;

	/// <summary>Entities whose cache is stale; <see cref="Recompute"/> brings it to zero.</summary>
	public int DirtyCount { get; private set; }

	public bool HasEntity(EntityId entity) => _entries.ContainsKey(entity);

	public bool HasModifier(ModifierId id) => _targets.ContainsKey(id);

	// ---- writes -------------------------------------------------------------------------------

	/// <summary>Sets the base value of one attribute, creating the entity's state on first use.</summary>
	public AttributeError SetBase(EntityId entity, AttributeId attribute, float value)
	{
		var error = ValidateBase(entity, attribute, value);
		if (error != AttributeError.None)
		{
			return error;
		}
		ApplyBase(GetOrCreate(entity), attribute.Value, value);
		Revision++;
		return AttributeError.None;
	}

	/// <summary>
	/// Sets one attribute's base on many entities (<paramref name="values"/> pairs with
	/// <paramref name="entities"/>). All-or-nothing: one invalid entry rejects the batch and
	/// <paramref name="failedIndex"/> names it. One revision for the batch.
	/// </summary>
	public AttributeError SetBaseBatch(ReadOnlySpan<EntityId> entities, AttributeId attribute, ReadOnlySpan<float> values, out int failedIndex)
	{
		failedIndex = -1;
		if (entities.Length != values.Length)
		{
			failedIndex = Math.Min(entities.Length, values.Length);
			return AttributeError.InvalidEntity;
		}
		for (var i = 0; i < entities.Length; i++)
		{
			var error = ValidateBase(entities[i], attribute, values[i]);
			if (error != AttributeError.None)
			{
				failedIndex = i;
				return error;
			}
		}
		if (entities.Length == 0)
		{
			return AttributeError.None;
		}
		for (var i = 0; i < entities.Length; i++)
		{
			ApplyBase(GetOrCreate(entities[i]), attribute.Value, values[i]);
		}
		Revision++;
		return AttributeError.None;
	}

	/// <summary>Adds one modifier. On success <paramref name="id"/> is its identity; on rejection it is <see cref="ModifierId.Invalid"/>.</summary>
	public AttributeError AddModifier(in ModifierSpec spec, out ModifierId id)
	{
		var error = ValidateModifier(spec);
		if (error != AttributeError.None)
		{
			id = ModifierId.Invalid;
			return error;
		}
		id = Insert(spec);
		Revision++;
		return AttributeError.None;
	}

	/// <summary>
	/// Adds many modifiers; <paramref name="ids"/> receives one ID per spec, in order. All-or-nothing:
	/// one invalid spec rejects the batch (<paramref name="failedIndex"/>). One revision for the batch.
	/// </summary>
	public AttributeError AddModifiers(ReadOnlySpan<ModifierSpec> specs, Span<ModifierId> ids, out int failedIndex)
	{
		failedIndex = -1;
		if (ids.Length < specs.Length)
		{
			failedIndex = ids.Length;
			return AttributeError.InvalidEntity;
		}
		for (var i = 0; i < specs.Length; i++)
		{
			var error = ValidateModifier(specs[i]);
			if (error != AttributeError.None)
			{
				failedIndex = i;
				return error;
			}
		}
		if (specs.Length == 0)
		{
			return AttributeError.None;
		}
		for (var i = 0; i < specs.Length; i++)
		{
			ids[i] = Insert(specs[i]);
		}
		Revision++;
		return AttributeError.None;
	}

	/// <summary>Removes one modifier. Idempotent: an unknown or already removed ID returns false and changes nothing.</summary>
	public bool RemoveModifier(ModifierId id)
	{
		if (!_targets.TryGetValue(id, out var target))
		{
			return false;
		}
		var entry = _entries[target];
		RemoveWhere(entry, m => m.Id == id);
		Revision++;
		return true;
	}

	/// <summary>Removes the given modifiers (idempotent per ID) with one revision. Returns how many existed.</summary>
	public int RemoveModifiers(ReadOnlySpan<ModifierId> ids)
	{
		var removed = 0;
		foreach (var id in ids)
		{
			if (_targets.TryGetValue(id, out var target))
			{
				RemoveWhere(_entries[target], m => m.Id == id);
				removed++;
			}
		}
		if (removed > 0)
		{
			Revision++;
		}
		return removed;
	}

	/// <summary>Removes every modifier <paramref name="source"/> applied, on every entity. Returns the count.</summary>
	public int RemoveBySource(ModifierSource source) => RemoveMatching(m => m.Source == source);

	/// <summary>
	/// Removes modifiers whose lifetime has ended: <c>ExpiresAtTick &lt;= tick</c>. The simulation calls
	/// this once per tick with the tick number; nothing expires on its own. Returns the count.
	/// </summary>
	public int ExpireDue(long tick)
	{
		if (tick < _earliestExpiry)
		{
			return 0;
		}
		var removed = RemoveMatching(m => m.ExpiresAtTick <= tick);
		var earliest = ModifierSpec.NoExpiry;
		foreach (var entry in _entries.Values)
		{
			foreach (var mod in entry.Mods)
			{
				earliest = Math.Min(earliest, mod.ExpiresAtTick);
			}
		}
		_earliestExpiry = earliest;
		return removed;
	}

	/// <summary>Drops an entity's state and every modifier targeting it (the entity was destroyed). Returns the modifiers removed.</summary>
	public int RemoveEntity(EntityId entity)
	{
		if (!_entries.TryGetValue(entity, out var entry))
		{
			return 0;
		}
		var removed = DropEntry(entity, entry);
		Revision++;
		return removed;
	}

	/// <summary>
	/// Orphan sweep: drops every entity <paramref name="isAlive"/> rejects, and every modifier whose source
	/// is a rejected entity. Owner-key sources are never swept; remove them with <see cref="RemoveBySource"/>.
	/// Returns the number of modifiers removed.
	/// </summary>
	public int PruneStale(Func<EntityId, bool> isAlive)
	{
		var dead = new List<EntityId>();
		foreach (var id in _entries.Keys)
		{
			if (!isAlive(id))
			{
				dead.Add(id);
			}
		}
		dead.Sort((a, b) => a.Packed.CompareTo(b.Packed));
		var removed = 0;
		foreach (var id in dead)
		{
			removed += DropEntry(id, _entries[id]);
		}
		var changed = dead.Count > 0;
		var sources = RemoveMatching(m => m.Source.Kind == SourceKind.Entity && !isAlive(m.Source.Entity), bump: false);
		removed += sources;
		if (changed || sources > 0)
		{
			Revision++;
		}
		return removed;
	}

	/// <summary>Refreshes the cache of every dirty entity and returns how many were refreshed. The only method that writes the cache.</summary>
	public int Recompute()
	{
		var refreshed = 0;
		foreach (var entry in _dirty)
		{
			if (entry.Removed)
			{
				continue;
			}
			for (var a = 0; a < _registry.Slots; a++)
			{
				if (_registry.TryGet(new AttributeId(a), out var def))
				{
					entry.Cached[a] = Compute(entry, a, def);
				}
			}
			entry.Dirty = false;
			refreshed++;
		}
		_dirty.Clear();
		DirtyCount = 0;
		return refreshed;
	}

	// ---- reads --------------------------------------------------------------------------------

	/// <summary>
	/// The evaluated value, or false for an unknown attribute or entity. Pure: a clean entity answers from
	/// the cache, a dirty one is evaluated on the spot and the cache stays stale until <see cref="Recompute"/>.
	/// </summary>
	public bool Evaluate(EntityId entity, AttributeId attribute, out float value)
	{
		value = 0f;
		if (!_registry.TryGet(attribute, out var def) || !_entries.TryGetValue(entity, out var entry))
		{
			return false;
		}
		value = entry.Dirty ? Compute(entry, attribute.Value, def) : entry.Cached[attribute.Value];
		return true;
	}

	/// <summary>
	/// Like <see cref="Evaluate"/> but without the final clamp, so a layered scope (see <see cref="EvaluateOver"/>)
	/// can apply its own modifiers before the one clamp at the end. Pure.
	/// </summary>
	public bool EvaluateUnclamped(EntityId entity, AttributeId attribute, out float value)
	{
		value = 0f;
		if (!_registry.TryGet(attribute, out var def) || !_entries.TryGetValue(entity, out var entry))
		{
			return false;
		}
		value = Compute(entry, attribute.Value, def, BaseOf(entry, attribute.Value, def), clamp: false);
		return true;
	}

	/// <summary>
	/// Evaluates <paramref name="scope"/>'s modifiers over <paramref name="baseValue"/> instead of the scope's own
	/// base, with the same pipeline (add, multiply, override, clamp). This is how a scope layered over another
	/// (a team over an entity) is applied without a second evaluation engine. A scope with no state returns
	/// <paramref name="baseValue"/> clamped. False for an unknown attribute. Pure.
	/// </summary>
	public bool EvaluateOver(EntityId scope, AttributeId attribute, float baseValue, out float value)
	{
		value = 0f;
		if (!_registry.TryGet(attribute, out var def))
		{
			return false;
		}
		if (!_entries.TryGetValue(scope, out var entry))
		{
			value = float.IsNaN(baseValue) ? def.DefaultBase : Math.Clamp(baseValue, def.Min, def.Max);
			return true;
		}
		value = Compute(entry, attribute.Value, def, baseValue);
		return true;
	}

	/// <summary>
	/// Evaluates <paramref name="attributes"/> for <paramref name="entities"/> into <paramref name="output"/>,
	/// row-major (<c>output[i * attributes.Length + j]</c>), all at the returned revision. Unknown entities
	/// write NaN and count as missing. Pure.
	/// </summary>
	public AttributeBatchResult EvaluateBatch(ReadOnlySpan<EntityId> entities, ReadOnlySpan<AttributeId> attributes, Span<float> output)
	{
		if (output.Length < entities.Length * attributes.Length)
		{
			return new AttributeBatchResult(Revision, 0, AttributeError.InvalidEntity);
		}
		foreach (var attribute in attributes)
		{
			if (!_registry.Contains(attribute))
			{
				return new AttributeBatchResult(Revision, 0, AttributeError.UnknownAttribute);
			}
		}
		var missing = 0;
		for (var i = 0; i < entities.Length; i++)
		{
			var row = output.Slice(i * attributes.Length, attributes.Length);
			if (!_entries.TryGetValue(entities[i], out var entry))
			{
				row.Fill(float.NaN);
				missing++;
				continue;
			}
			for (var j = 0; j < attributes.Length; j++)
			{
				var a = attributes[j].Value;
				row[j] = entry.Dirty ? Compute(entry, a, _registry.Definition(a)) : entry.Cached[a];
			}
		}
		return new AttributeBatchResult(Revision, missing, AttributeError.None);
	}

	/// <summary>The explicit base of an attribute, or the definition default when none was set. False for unknown entity or attribute.</summary>
	public bool TryGetBase(EntityId entity, AttributeId attribute, out float value)
	{
		value = 0f;
		if (!_registry.TryGet(attribute, out var def) || !_entries.TryGetValue(entity, out var entry))
		{
			return false;
		}
		value = BaseOf(entry, attribute.Value, def);
		return true;
	}

	/// <summary>Copies the IDs of the modifiers targeting <paramref name="entity"/> into a new list, in ID order.</summary>
	public List<ModifierId> ModifiersOf(EntityId entity)
	{
		var list = new List<ModifierId>();
		if (_entries.TryGetValue(entity, out var entry))
		{
			foreach (var mod in entry.Mods)
			{
				list.Add(mod.Id);
			}
		}
		return list;
	}

	// ---- internals ----------------------------------------------------------------------------

	private AttributeError ValidateBase(EntityId entity, AttributeId attribute, float value)
	{
		if (!entity.IsValid)
		{
			return AttributeError.InvalidEntity;
		}
		if (!_registry.Contains(attribute))
		{
			return AttributeError.UnknownAttribute;
		}
		return float.IsFinite(value) ? AttributeError.None : AttributeError.NonFiniteValue;
	}

	private AttributeError ValidateModifier(in ModifierSpec spec)
	{
		var error = ValidateBase(spec.Target, spec.Attribute, spec.Value);
		if (error != AttributeError.None)
		{
			return error;
		}
		if (spec.Op is < ModifierOp.Add or > ModifierOp.Override)
		{
			return AttributeError.InvalidOp;
		}
		if (spec.Source.Kind == SourceKind.Entity && !spec.Source.Entity.IsValid)
		{
			return AttributeError.InvalidSource;
		}
		return AttributeError.None;
	}

	private Entry GetOrCreate(EntityId entity)
	{
		if (!_entries.TryGetValue(entity, out var entry))
		{
			entry = new Entry(_registry.Slots);
			_entries[entity] = entry;
			MarkDirty(entry);
		}
		return entry;
	}

	private void ApplyBase(Entry entry, int attribute, float value)
	{
		entry.Base[attribute] = value;
		MarkDirty(entry);
	}

	private ModifierId Insert(in ModifierSpec spec)
	{
		var entry = GetOrCreate(spec.Target);
		var id = new ModifierId(_nextModifier++);
		entry.Mods.Add(new Mod
		{
			Id = id,
			Attribute = spec.Attribute.Value,
			Op = spec.Op,
			Value = spec.Value,
			Priority = spec.Priority,
			Source = spec.Source,
			ExpiresAtTick = spec.ExpiresAtTick,
		});
		_targets[id] = spec.Target;
		_earliestExpiry = Math.Min(_earliestExpiry, spec.ExpiresAtTick);
		MarkDirty(entry);
		return id;
	}

	private void MarkDirty(Entry entry)
	{
		if (!entry.Dirty)
		{
			entry.Dirty = true;
			_dirty.Add(entry);
			DirtyCount++;
		}
	}

	private int RemoveWhere(Entry entry, Predicate<Mod> match)
	{
		var removed = 0;
		var kept = 0;
		for (var i = 0; i < entry.Mods.Count; i++)
		{
			var mod = entry.Mods[i];
			if (match(mod))
			{
				_targets.Remove(mod.Id);
				removed++;
			}
			else
			{
				entry.Mods[kept++] = mod; // stable compaction keeps ID order
			}
		}
		entry.Mods.RemoveRange(kept, entry.Mods.Count - kept);
		if (removed > 0)
		{
			MarkDirty(entry);
		}
		return removed;
	}

	private int RemoveMatching(Predicate<Mod> match, bool bump = true)
	{
		var removed = 0;
		foreach (var entry in _entries.Values)
		{
			if (entry.Mods.Count > 0)
			{
				removed += RemoveWhere(entry, match);
			}
		}
		if (removed > 0 && bump)
		{
			Revision++;
		}
		return removed;
	}

	private int DropEntry(EntityId entity, Entry entry)
	{
		var removed = entry.Mods.Count;
		foreach (var mod in entry.Mods)
		{
			_targets.Remove(mod.Id);
		}
		entry.Mods.Clear();
		entry.Removed = true;
		if (entry.Dirty)
		{
			DirtyCount--; // stays in _dirty until Recompute skips it
		}
		_entries.Remove(entity);
		return removed;
	}

	private static float BaseOf(Entry entry, int attribute, in AttributeDefinition def)
	{
		var value = entry.Base[attribute];
		return float.IsNaN(value) ? def.DefaultBase : value;
	}

	private static float Compute(Entry entry, int attribute, in AttributeDefinition def) =>
		Compute(entry, attribute, def, BaseOf(entry, attribute, def));

	private static float Compute(Entry entry, int attribute, in AttributeDefinition def, float baseValue, bool clamp = true)
	{
		var sum = 0f;
		var product = 1f;
		var hasOverride = false;
		var overrideValue = 0f;
		var overridePriority = 0;
		var overrideSource = default(ModifierSource);
		var overrideId = ModifierId.Invalid;
		foreach (var mod in entry.Mods)
		{
			if (mod.Attribute != attribute)
			{
				continue;
			}
			switch (mod.Op)
			{
				case ModifierOp.Add:
					sum += mod.Value;
					break;
				case ModifierOp.Multiply:
					product *= mod.Value;
					break;
				default:
					var wins = !hasOverride || mod.Priority > overridePriority;
					if (!wins && mod.Priority == overridePriority)
					{
						var bySource = mod.Source.CompareTo(overrideSource);
						wins = bySource < 0 || (bySource == 0 && mod.Id.Value < overrideId.Value);
					}
					if (wins)
					{
						hasOverride = true;
						overrideValue = mod.Value;
						overridePriority = mod.Priority;
						overrideSource = mod.Source;
						overrideId = mod.Id;
					}
					break;
			}
		}
		var value = (baseValue + sum) * product;
		if (hasOverride)
		{
			value = overrideValue;
		}
		if (float.IsNaN(value))
		{
			return def.DefaultBase;
		}
		return clamp ? Math.Clamp(value, def.Min, def.Max) : value;
	}
}
