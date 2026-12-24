namespace Cohors.Attributes;

using System;
using System.Collections.Generic;
using Godot;
using Godot.Collections;
using Cohors.Core;

/// <summary>
/// GDScript-facing handle on one <see cref="AttributeSet"/> (M10-01). GDScript authors the definitions as
/// plain data and calls the batch methods; C# owns evaluation and mutation. Every method that touches
/// entities takes packed arrays (entity IDs as the signed 64-bit values from <c>EntityId</c>), so a
/// whole group crosses the boundary in one call. Errors come back as the <see cref="AttributeError"/>
/// name ("" for success); a rejected batch changes nothing.
/// </summary>
[GlobalClass]
public partial class AttributeBridge : RefCounted
{
	private AttributeSet? _set;

	/// <summary>
	/// Builds the registry and a fresh, empty set. <paramref name="definitions"/> is an Array of
	/// Dictionaries with <c>id</c> (int), <c>key</c>, <c>unit</c> (String), <c>default</c>, <c>min</c>, <c>max</c> (float).
	/// Returns "" or the error name; on error the previous configuration is kept.
	/// </summary>
	public string configure(Array<Dictionary> definitions)
	{
		var list = new List<AttributeDefinition>(definitions.Count);
		foreach (var d in definitions)
		{
			list.Add(new AttributeDefinition(
				new AttributeId(ReadInt(d, "id", -1)),
				d.TryGetValue("key", out var key) ? key.AsString() : "",
				d.TryGetValue("unit", out var unit) ? unit.AsString() : "",
				ReadFloat(d, "default", float.NaN),
				ReadFloat(d, "min", float.NaN),
				ReadFloat(d, "max", float.NaN)));
		}
		var error = AttributeRegistry.TryCreate(list, out var registry, out _);
		if (error != AttributeError.None)
		{
			return error.ToString();
		}
		_set = new AttributeSet(registry!);
		return "";
	}

	public bool is_configured() => _set != null;

	/// <summary>The set behind this bridge, for other C# bridges that share its registry (M10-04 team context).</summary>
	internal AttributeSet? Set => _set;

	public long get_revision() => _set?.Revision ?? 0;

	/// <summary>The attribute ID for a key, or -1.</summary>
	public int get_attribute_id(string key) =>
		_set != null && _set.Registry.TryGetId(key, out var id) ? id.Value : -1;

	public string set_base_batch(long[] entities, int attribute, float[] values)
	{
		if (_set == null)
		{
			return NotConfigured;
		}
		return _set.SetBaseBatch(ToIds(entities), new AttributeId(attribute), values, out _).Name();
	}

	/// <summary>
	/// Applies one modifier to every entity in <paramref name="entities"/>. <paramref name="op"/> is 0 add,
	/// 1 multiply, 2 override; <paramref name="sourceKind"/> is 0 owner key, 1 entity ID;
	/// <paramref name="expiresAtTick"/> below 0 means no expiry. Returns the modifier IDs (empty on rejection;
	/// check <see cref="get_last_error"/>).
	/// </summary>
	public long[] add_modifier_batch(long[] entities, int attribute, int op, float value, long sourceValue, int sourceKind, int priority, long expiresAtTick)
	{
		_lastError = AttributeError.None;
		if (_set == null)
		{
			_lastError = AttributeError.UnknownAttribute;
			return System.Array.Empty<long>();
		}
		var expiry = expiresAtTick < 0 ? ModifierSpec.NoExpiry : expiresAtTick;
		var source = new ModifierSource((SourceKind)sourceKind, unchecked((ulong)sourceValue));
		var specs = new ModifierSpec[entities.Length];
		for (var i = 0; i < entities.Length; i++)
		{
			specs[i] = new ModifierSpec(EntityId.FromGodot(entities[i]), new AttributeId(attribute), (ModifierOp)op, value, source, priority, expiry);
		}
		var ids = new ModifierId[specs.Length];
		_lastError = _set.AddModifiers(specs, ids, out _);
		if (_lastError != AttributeError.None)
		{
			return System.Array.Empty<long>();
		}
		var result = new long[ids.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			result[i] = unchecked((long)ids[i].Value);
		}
		return result;
	}

	private AttributeError _lastError;

	/// <summary>The error name of the last <see cref="add_modifier_batch"/> call ("" for none).</summary>
	public string get_last_error() => _lastError.Name();

	/// <summary>Removes the listed modifiers (idempotent). Returns how many existed.</summary>
	public int remove_modifier_batch(long[] modifierIds)
	{
		if (_set == null)
		{
			return 0;
		}
		var ids = new ModifierId[modifierIds.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			ids[i] = new ModifierId(unchecked((ulong)modifierIds[i]));
		}
		return _set.RemoveModifiers(ids);
	}

	public int remove_by_source(long sourceValue, int sourceKind) =>
		_set?.RemoveBySource(new ModifierSource((SourceKind)sourceKind, unchecked((ulong)sourceValue))) ?? 0;

	public int expire_due(long tick) => _set?.ExpireDue(tick) ?? 0;

	public int remove_entities(long[] entities)
	{
		var removed = 0;
		if (_set == null)
		{
			return 0;
		}
		foreach (var e in entities)
		{
			removed += _set.RemoveEntity(EntityId.FromGodot(e));
		}
		return removed;
	}

	public int recompute() => _set?.Recompute() ?? 0;

	/// <summary>
	/// Evaluated values of one attribute for <paramref name="entities"/>, in order; unknown entities give NaN.
	/// One call, one revision (<see cref="get_revision"/>).
	/// </summary>
	public float[] evaluate_batch(long[] entities, int attribute)
	{
		var output = new float[entities.Length];
		if (_set == null)
		{
			System.Array.Fill(output, float.NaN);
			return output;
		}
		Span<AttributeId> attributes = stackalloc AttributeId[1] { new AttributeId(attribute) };
		var result = _set.EvaluateBatch(ToIds(entities), attributes, output);
		if (result.Error != AttributeError.None)
		{
			System.Array.Fill(output, float.NaN);
		}
		return output;
	}

	private const string NotConfigured = "NotConfigured";

	private static EntityId[] ToIds(long[] packed)
	{
		var ids = new EntityId[packed.Length];
		for (var i = 0; i < ids.Length; i++)
		{
			ids[i] = EntityId.FromGodot(packed[i]);
		}
		return ids;
	}

	private static int ReadInt(Dictionary d, string key, int fallback) =>
		d.TryGetValue(key, out var v) ? v.AsInt32() : fallback;

	private static float ReadFloat(Dictionary d, string key, float fallback) =>
		d.TryGetValue(key, out var v) ? v.AsSingle() : fallback;
}

internal static class AttributeErrorNames
{
	/// <summary>"" for <see cref="AttributeError.None"/>, else the enum name.</summary>
	public static string Name(this AttributeError error) => error == AttributeError.None ? "" : error.ToString();
}
