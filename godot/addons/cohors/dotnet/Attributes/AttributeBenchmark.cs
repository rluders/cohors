#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using System;
using System.Collections.Generic;
using Godot;
using Cohors.Core;

namespace Cohors.Attributes;

/// <summary>
/// GDScript handle for the <c>attribute_evaluation</c> benchmark (M10-01): an <see cref="AttributeSet"/> of
/// N units with four attributes and two modifiers per unit (add, multiply, plus an override on every
/// fifth unit). Each call is one batch, so the scenario crosses the language boundary once per phase
/// (ADR-009). Not part of the simulation API.
/// </summary>
public partial class AttributeBenchmark : RefCounted
{
	private const int Attributes = 4;

	private AttributeSet _set = null!;
	private EntityId[] _entities = Array.Empty<EntityId>();
	private float[] _output = Array.Empty<float>();
	private readonly AttributeId[] _ids = { new(0), new(1), new(2), new(3) };
	private ModifierId[] _churn = Array.Empty<ModifierId>();
	private int _round;

	/// <summary>Builds the set with <paramref name="count"/> units; returns the modifier count.</summary>
	public int populate(int count)
	{
		var defs = new List<AttributeDefinition>();
		for (var a = 0; a < Attributes; a++)
		{
			defs.Add(new AttributeDefinition(_ids[a], "attr" + a, "unit", 10f, 0f, 10000f));
		}
		AttributeRegistry.TryCreate(defs, out var registry, out _);
		_set = new AttributeSet(registry!);
		_entities = new EntityId[count];
		_output = new float[count * Attributes];
		var specs = new List<ModifierSpec>(count * 3);
		for (var n = 0; n < count; n++)
		{
			_entities[n] = new EntityId((uint)n, 1);
			var attr = _ids[n % Attributes];
			var source = ModifierSource.FromOwner((ulong)(n % 8));
			specs.Add(new ModifierSpec(_entities[n], attr, ModifierOp.Add, 2f, source));
			specs.Add(new ModifierSpec(_entities[n], attr, ModifierOp.Multiply, 1.25f, source));
			if (n % 5 == 0)
			{
				specs.Add(new ModifierSpec(_entities[n], attr, ModifierOp.Override, 42f, source, n % 3));
			}
		}
		var ids = new ModifierId[specs.Count];
		_set.AddModifiers(specs.ToArray(), ids, out _);
		_set.Recompute();
		_churn = Array.Empty<ModifierId>();
		return _set.ModifierCount;
	}

	/// <summary>
	/// One tick of churn: removes the previous round's temporary modifiers and adds 10 % new ones
	/// (a buff wave). Returns the number of modifiers added.
	/// </summary>
	public int churn()
	{
		_set.RemoveModifiers(_churn);
		var wave = Math.Max(1, _entities.Length / 10);
		var specs = new ModifierSpec[wave];
		for (var i = 0; i < wave; i++)
		{
			var e = _entities[(i * 10 + _round) % _entities.Length];
			specs[i] = new ModifierSpec(e, _ids[i % Attributes], ModifierOp.Add, 1f, ModifierSource.FromOwner(99));
		}
		_churn = new ModifierId[wave];
		_set.AddModifiers(specs, _churn, out _);
		_round++;
		return wave;
	}

	/// <summary>Refreshes the cache of every dirty unit; returns how many were refreshed.</summary>
	public int recompute() => _set.Recompute();

	/// <summary>Evaluates all four attributes for every unit in one batch; returns the checksum-free count of missing units.</summary>
	public int evaluate()
	{
		var result = _set.EvaluateBatch(_entities, _ids, _output);
		return result.Missing;
	}

	public Godot.Collections.Dictionary get_stats() => new()
	{
		["entities"] = _set.EntityCount,
		["modifiers"] = _set.ModifierCount,
		["revision"] = _set.Revision,
		["dirty"] = _set.DirtyCount,
	};
}
