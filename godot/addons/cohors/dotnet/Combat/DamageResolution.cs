namespace RTSFramework.Combat;

using System;
using RTSFramework.Core;

/// <summary>
/// An opaque damage type (#337). The game picks the values; Cohors attaches no meaning to them.
/// <see cref="Untyped"/> (0) is the default of every attack, projectile and ability:
/// <see cref="DamageTypeMatrix"/> passes it through unchanged (a custom resolver decides for itself).
/// </summary>
public readonly record struct DamageTypeId(ushort Value)
{
	public static readonly DamageTypeId Untyped = default;

	public bool IsUntyped => Value == 0;
}

/// <summary>
/// An opaque armor class (#337). <see cref="None"/> (0) is the default of every registered entity:
/// <see cref="DamageTypeMatrix"/> passes damage against it through unchanged (a custom resolver decides for itself).
/// </summary>
public readonly record struct ArmorClassId(ushort Value)
{
	public static readonly ArmorClassId None = default;

	public bool IsNone => Value == 0;
}

/// <summary>Which path a <see cref="DamageRequest"/> came from. Resolvers may treat paths differently.</summary>
public enum DamageSourceKind : byte
{
	/// <summary>A direct attack (<see cref="AttackSystem"/>, the Node <c>AttackComponent</c>).</summary>
	Attack = 0,

	/// <summary>A projectile hit (<see cref="ProjectileSimulation"/> through its <see cref="IProjectileDamageSink"/>).</summary>
	Projectile = 1,

	/// <summary>An ability effect (for example <c>DamageBoltEffect</c>).</summary>
	Ability = 2,

	/// <summary>Area damage applied by game code to each entity in an area.</summary>
	Area = 3,
}

/// <summary>
/// One request to remove health, before resolution (#337). <see cref="Amount"/> is the raw integer damage
/// (the authored profile, or the attribute-evaluated one); <see cref="Attacker"/> may be
/// <see cref="EntityId.Invalid"/>.
/// </summary>
public readonly record struct DamageRequest(
	EntityId Attacker,
	EntityId Target,
	int Amount,
	DamageTypeId Type,
	DamageSourceKind Source);

/// <summary>
/// The one seam between raw damage and the damage model (#337): <see cref="DamageSystem"/> calls it once per
/// request, for every source kind, before <see cref="DamageModel.Apply"/>. Return the amount to subtract.
/// Without a resolver the raw amount is applied unchanged. Must be deterministic (no clocks, no randomness).
/// A target with absorption layers (#378) also calls <see cref="ResolveAgainst"/> once per live layer the hit
/// reaches, with the raw amount still left, and <see cref="Resolve"/> once for the rest that reaches health.
/// </summary>
public interface IDamageResolver
{
	int Resolve(in DamageRequest request);

	/// <summary>
	/// The damage <paramref name="request"/> does to an absorption layer of armor class <paramref name="layerArmor"/>
	/// (#378). The default ignores the layer's class and returns <see cref="Resolve"/>; the matrix resolver
	/// reads the class.
	/// </summary>
	int ResolveAgainst(in DamageRequest request, ArmorClassId layerArmor) => Resolve(request);
}

/// <summary>Where a resolver reads a target's armor class (<see cref="DamageSystem"/> is one).</summary>
public interface IArmorClassSource
{
	ArmorClassId ArmorClassOf(EntityId entity);
}

/// <summary>How <see cref="DamageTypeMatrix"/> turns the scaled amount into whole health.</summary>
public enum DamageRounding : byte
{
	/// <summary>Nearest whole number; .5 rounds up.</summary>
	HalfUp = 0,

	/// <summary>Towards zero (floor).</summary>
	Down = 1,

	/// <summary>Away from zero (ceiling).</summary>
	Up = 2,
}

/// <summary>
/// A data-driven damage table (#337): damage types × armor classes → multiplier. Ids are 1-based
/// (<c>1..DamageTypeCount</c>, <c>1..ArmorClassCount</c>); every cell starts at 1. <see cref="Apply"/>
/// multiplies the raw amount once, rounds once with <see cref="Rounding"/>, and floors the result at
/// <see cref="MinimumDamage"/>. Untyped damage, armor class <see cref="ArmorClassId.None"/>, ids outside the
/// table and amounts &lt;= 0 pass through unchanged; a product at or above <see cref="int.MaxValue"/> saturates
/// there. Pure managed code; deterministic.
/// </summary>
/// <remarks>
/// The product is computed in <see cref="decimal"/>, with the multiplier read to 7 significant digits, so an
/// authored 0.7 is 0.7 and not 0.69999998: 5 × 0.7 is exactly 3.5 and rounds half-up to 4.
/// </remarks>
public sealed class DamageTypeMatrix
{
	private readonly float[] _multipliers;

	public DamageTypeMatrix(int damageTypeCount, int armorClassCount, DamageRounding rounding = DamageRounding.HalfUp, int minimumDamage = 1)
	{
		if (damageTypeCount < 0 || damageTypeCount > ushort.MaxValue)
		{
			throw new ArgumentOutOfRangeException(nameof(damageTypeCount));
		}
		if (armorClassCount < 0 || armorClassCount > ushort.MaxValue)
		{
			throw new ArgumentOutOfRangeException(nameof(armorClassCount));
		}
		DamageTypeCount = damageTypeCount;
		ArmorClassCount = armorClassCount;
		Rounding = rounding;
		MinimumDamage = Math.Max(minimumDamage, 0);
		_multipliers = new float[damageTypeCount * armorClassCount];
		Array.Fill(_multipliers, 1f);
	}

	public int DamageTypeCount { get; }
	public int ArmorClassCount { get; }
	public DamageRounding Rounding { get; }

	/// <summary>The smallest health a positive typed hit removes (0 allows full immunity).</summary>
	public int MinimumDamage { get; }

	/// <summary>Sets one cell. Throws for untyped damage, <see cref="ArmorClassId.None"/>, ids outside the table, or a negative or non-finite multiplier.</summary>
	public void SetMultiplier(DamageTypeId type, ArmorClassId armor, float multiplier)
	{
		if (!TryIndex(type, armor, out int index))
		{
			throw new ArgumentOutOfRangeException(nameof(type), $"no cell for damage type {type.Value} and armor class {armor.Value}");
		}
		if (!float.IsFinite(multiplier) || multiplier < 0f)
		{
			throw new ArgumentOutOfRangeException(nameof(multiplier), "multipliers must be finite and >= 0");
		}
		_multipliers[index] = multiplier;
	}

	/// <summary>The cell for <paramref name="type"/> against <paramref name="armor"/>; 1 when either is outside the table.</summary>
	public float Multiplier(DamageTypeId type, ArmorClassId armor) =>
		TryIndex(type, armor, out int index) ? _multipliers[index] : 1f;

	/// <summary>The resolved damage of a <paramref name="raw"/> hit of <paramref name="type"/> against <paramref name="armor"/>.</summary>
	public int Apply(int raw, DamageTypeId type, ArmorClassId armor)
	{
		if (raw <= 0 || !TryIndex(type, armor, out int index))
		{
			return raw;
		}
		float multiplier = _multipliers[index];
		// Saturate first: a huge multiplier would overflow the decimal conversion or product.
		if ((double)raw * multiplier >= int.MaxValue)
		{
			return int.MaxValue;
		}
		decimal scaled = raw * (decimal)multiplier;
		decimal rounded = Rounding switch
		{
			DamageRounding.Down => Math.Floor(scaled),
			DamageRounding.Up => Math.Ceiling(scaled),
			_ => Math.Round(scaled, MidpointRounding.AwayFromZero),
		};
		return Math.Max((int)Math.Min(rounded, int.MaxValue), MinimumDamage);
	}

	private bool TryIndex(DamageTypeId type, ArmorClassId armor, out int index)
	{
		index = -1;
		if (type.IsUntyped || armor.IsNone || type.Value > DamageTypeCount || armor.Value > ArmorClassCount)
		{
			return false;
		}
		index = (type.Value - 1) * ArmorClassCount + (armor.Value - 1);
		return true;
	}
}

/// <summary>
/// The shipped <see cref="IDamageResolver"/> (#337): looks up the target's armor class in an
/// <see cref="IArmorClassSource"/> (usually the <see cref="DamageSystem"/> that calls it) and applies a
/// <see cref="DamageTypeMatrix"/>. The source kind is not read: every path resolves the same way.
/// </summary>
public sealed class DamageTypeMatrixResolver : IDamageResolver
{
	private readonly DamageTypeMatrix _matrix;
	private readonly IArmorClassSource _armor;

	public DamageTypeMatrixResolver(DamageTypeMatrix matrix, IArmorClassSource armor)
	{
		_matrix = matrix ?? throw new ArgumentNullException(nameof(matrix));
		_armor = armor ?? throw new ArgumentNullException(nameof(armor));
	}

	public DamageTypeMatrix Matrix => _matrix;

	public int Resolve(in DamageRequest request) =>
		_matrix.Apply(request.Amount, request.Type, _armor.ArmorClassOf(request.Target));

	/// <summary>The matrix against the layer's own class (#378); <see cref="ArmorClassId.None"/> passes the raw amount.</summary>
	public int ResolveAgainst(in DamageRequest request, ArmorClassId layerArmor) =>
		_matrix.Apply(request.Amount, request.Type, layerArmor);
}
