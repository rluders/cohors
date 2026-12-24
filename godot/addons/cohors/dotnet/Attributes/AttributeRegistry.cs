namespace Cohors.Attributes;

using System.Collections.Generic;

/// <summary>
/// The immutable set of attribute definitions an <see cref="AttributeSet"/> evaluates against (M10-01).
/// Built once from the game's authored definitions; any invalid entry fails the whole build, so a running
/// set never meets a half-valid contract. IDs are looked up by array index, keys by dictionary.
/// </summary>
public sealed class AttributeRegistry
{
	public const int MaxAttributes = 256;

	private readonly AttributeDefinition?[] _byId;
	private readonly Dictionary<string, AttributeId> _byKey;

	private AttributeRegistry(AttributeDefinition?[] byId, Dictionary<string, AttributeId> byKey, int count)
	{
		_byId = byId;
		_byKey = byKey;
		Count = count;
	}

	public int Count { get; }

	/// <summary>One past the highest defined ID: the length of per-attribute arrays.</summary>
	public int Slots => _byId.Length;

	/// <summary>
	/// Validates <paramref name="definitions"/> and builds the registry. Returns the first error (and a null
	/// registry); <paramref name="failedIndex"/> is the offending position in the input, or -1.
	/// </summary>
	public static AttributeError TryCreate(IReadOnlyList<AttributeDefinition> definitions, out AttributeRegistry? registry, out int failedIndex)
	{
		registry = null;
		failedIndex = -1;
		var byId = new AttributeDefinition?[MaxAttributes];
		var byKey = new Dictionary<string, AttributeId>();
		var highest = -1;
		for (var i = 0; i < definitions.Count; i++)
		{
			var def = definitions[i];
			var error = def.Validate();
			if (error == AttributeError.None && byId[def.Id.Value] != null)
			{
				error = AttributeError.DuplicateId;
			}
			if (error == AttributeError.None && byKey.ContainsKey(def.Key))
			{
				error = AttributeError.InvalidKey;
			}
			if (error != AttributeError.None)
			{
				failedIndex = i;
				return error;
			}
			byId[def.Id.Value] = def;
			byKey[def.Key] = def.Id;
			highest = System.Math.Max(highest, def.Id.Value);
		}
		var trimmed = new AttributeDefinition?[highest + 1];
		System.Array.Copy(byId, trimmed, trimmed.Length);
		registry = new AttributeRegistry(trimmed, byKey, definitions.Count);
		return AttributeError.None;
	}

	public bool TryGet(AttributeId id, out AttributeDefinition definition)
	{
		if (id.Value >= 0 && id.Value < _byId.Length && _byId[id.Value] is { } found)
		{
			definition = found;
			return true;
		}
		definition = default;
		return false;
	}

	/// <summary>The definition at <paramref name="slot"/>; the caller has checked <see cref="Contains"/>.</summary>
	internal AttributeDefinition Definition(int slot) => _byId[slot]!.Value;

	public bool TryGetId(string key, out AttributeId id) => _byKey.TryGetValue(key, out id);

	public bool Contains(AttributeId id) => id.Value >= 0 && id.Value < _byId.Length && _byId[id.Value] != null;
}
