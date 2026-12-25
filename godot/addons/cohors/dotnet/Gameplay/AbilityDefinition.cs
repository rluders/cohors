namespace Cohors.Gameplay;

using System;
using Godot;
using Cohors.Combat;

/// <summary>
/// An ability's data (C-19, M6-06): authored in the editor, no logic. <see cref="EffectId"/> names the
/// <see cref="IAbilityEffect"/> a game registered; the framework never interprets it.
/// </summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/ability_definition.svg")]
public partial class AbilityDefinition : Resource
{
	[Export] public string Id { get; set; } = "";
	[Export] public float CooldownSeconds { get; set; } = 1f;
	[Export] public float Range { get; set; } = 5f;
	[Export] public AbilityTargetRule TargetRule { get; set; } = AbilityTargetRule.Hostile;
	[Export] public string EffectId { get; set; } = "";
	/// <summary>A magnitude the effect may use (damage, heal amount...).</summary>
	[Export] public int Amount { get; set; } = 1;
	/// <summary>
	/// The <see cref="DamageTypeId"/> value of the effect's damage (#337); 0 is untyped. With a
	/// <see cref="DamageTypeMatrixResource"/> it is the 1-based position of the name in
	/// <c>DamageTypes</c> (<c>get_damage_type_id(name)</c>).
	/// </summary>
	[Export(PropertyHint.Range, "0,65535")] public int DamageType { get; set; }
	/// <summary>
	/// The <see cref="TargetLayerMask"/> of the entity targets the ability may select (#338), as an int: the
	/// low 32 bits count (<see cref="TargetLayer.MaskFromGodot"/>). The default accepts every layer.
	/// </summary>
	[Export(PropertyHint.Flags, "Ground:1,Water:2,Air:4,Structure:8")] public long TargetLayers { get; set; } = (long)TargetLayerMask.All;

	/// <summary><see cref="DamageType"/> as a <see cref="DamageTypeId"/>; out-of-range values are untyped.</summary>
	public DamageTypeId GetDamageType() =>
		DamageType is > 0 and <= ushort.MaxValue ? new DamageTypeId((ushort)DamageType) : DamageTypeId.Untyped;
}
