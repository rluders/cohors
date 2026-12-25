namespace Cohors.Combat;

using System;
using Godot;

/// <summary>
/// The editor and GDScript form of <see cref="DamageTypeMatrix"/> (#337). Damage types and armor classes
/// are authored as names; their ids are the 1-based positions in <see cref="DamageTypes"/> and
/// <see cref="ArmorClasses"/>, and the empty name is untyped / no armor. <see cref="Multipliers"/> is
/// row-major: one row per damage type, one column per armor class; a missing cell is 1.
/// Node entities use it through <c>DamageableComponent.damage_types</c>; C# code calls
/// <see cref="ToMatrix"/> and hands the result to a <see cref="DamageTypeMatrixResolver"/>.
/// </summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/damage_type_matrix.svg")]
public partial class DamageTypeMatrixResource : Resource
{
	private string[] _damageTypes = Array.Empty<string>();
	private string[] _armorClasses = Array.Empty<string>();
	private float[] _multipliers = Array.Empty<float>();
	private DamageRounding _rounding = DamageRounding.HalfUp;
	private int _minimumDamage = 1;
	private DamageTypeMatrix? _compiled;

	[Export]
	public string[] DamageTypes
	{
		get => _damageTypes;
		set { _damageTypes = value ?? Array.Empty<string>(); _compiled = null; }
	}

	[Export]
	public string[] ArmorClasses
	{
		get => _armorClasses;
		set { _armorClasses = value ?? Array.Empty<string>(); _compiled = null; }
	}

	/// <summary>Row-major, <c>DamageTypes.Length</c> rows × <c>ArmorClasses.Length</c> columns.</summary>
	[Export]
	public float[] Multipliers
	{
		get => _multipliers;
		set { _multipliers = value ?? Array.Empty<float>(); _compiled = null; }
	}

	[Export]
	public DamageRounding Rounding
	{
		get => _rounding;
		set { _rounding = value; _compiled = null; }
	}

	/// <summary>The smallest health a positive typed hit removes (0 allows immunity).</summary>
	[Export]
	public int MinimumDamage
	{
		get => _minimumDamage;
		set { _minimumDamage = value; _compiled = null; }
	}

	/// <summary>The id of <paramref name="name"/>; untyped for "" or a name not in <see cref="DamageTypes"/>.</summary>
	public DamageTypeId DamageTypeOf(string name) => new(IdOf(_damageTypes, name));

	/// <summary>The id of <paramref name="name"/>; none for "" or a name not in <see cref="ArmorClasses"/>.</summary>
	public ArmorClassId ArmorClassOf(string name) => new(IdOf(_armorClasses, name));

	/// <summary>The matrix these settings describe. Cached until a property changes; do not mutate it.</summary>
	public DamageTypeMatrix ToMatrix()
	{
		if (_compiled != null)
		{
			return _compiled;
		}
		int types = Math.Min(_damageTypes.Length, ushort.MaxValue);
		int armors = Math.Min(_armorClasses.Length, ushort.MaxValue);
		var matrix = new DamageTypeMatrix(types, armors, _rounding, _minimumDamage);
		for (int t = 0; t < types; t++)
		{
			for (int a = 0; a < armors; a++)
			{
				int i = t * armors + a;
				if (i >= _multipliers.Length)
				{
					continue;
				}
				float m = _multipliers[i];
				if (!float.IsFinite(m) || m < 0f)
				{
					GD.PushWarning($"DamageTypeMatrixResource: multiplier {m} for {_damageTypes[t]} vs {_armorClasses[a]} is not a finite value >= 0; using 1.");
					continue;
				}
				matrix.SetMultiplier(new DamageTypeId((ushort)(t + 1)), new ArmorClassId((ushort)(a + 1)), m);
			}
		}
		_compiled = matrix;
		return matrix;
	}

	/// <summary>True when <paramref name="name"/> is "" or a listed damage type.</summary>
	public bool has_damage_type(string name) => string.IsNullOrEmpty(name) || IdOf(_damageTypes, name) != 0;

	/// <summary>True when <paramref name="name"/> is "" or a listed armor class.</summary>
	public bool has_armor_class(string name) => string.IsNullOrEmpty(name) || IdOf(_armorClasses, name) != 0;

	/// <summary>The id of a damage type name (its 1-based position; 0 for "" or an unknown name), e.g. for <c>AbilityDefinition.DamageType</c>.</summary>
	public int get_damage_type_id(string name) => IdOf(_damageTypes, name);

	/// <summary>The name of a damage type id; "" for 0 or an id outside <see cref="DamageTypes"/>.</summary>
	public string get_damage_type_name(int id) => id >= 1 && id <= _damageTypes.Length ? _damageTypes[id - 1] : "";

	/// <summary>The multiplier of <paramref name="damageType"/> against <paramref name="armorClass"/> (1 for unknown or empty names).</summary>
	public float get_multiplier(string damageType, string armorClass) =>
		ToMatrix().Multiplier(DamageTypeOf(damageType), ArmorClassOf(armorClass));

	/// <summary>The resolved damage of a raw <paramref name="amount"/> (multiplied, rounded once, floored at the minimum).</summary>
	public int resolve(int amount, string damageType, string armorClass) =>
		ToMatrix().Apply(amount, DamageTypeOf(damageType), ArmorClassOf(armorClass));

	/// <summary>The 1-based position of <paramref name="name"/> in <paramref name="names"/>; 0 for "" or a missing name.</summary>
	internal static ushort IdOf(string[] names, string name)
	{
		if (string.IsNullOrEmpty(name))
		{
			return 0;
		}
		int n = Math.Min(names.Length, ushort.MaxValue);
		for (int i = 0; i < n; i++)
		{
			if (names[i] == name)
			{
				return (ushort)(i + 1);
			}
		}
		return 0;
	}
}
