namespace Cohors.Gameplay;

using Godot;
using Godot.Collections;

/// <summary>
/// A status effect's data for the inspector (#389), registered with <see cref="StatusEffectBridge.register_effect"/>.
/// Timings are simulation ticks. <see cref="Stacking"/> has no default: an empty value is refused, as
/// <see cref="EffectDefinition"/> has none. Each entry of <see cref="Modifiers"/> is a Dictionary with
/// <c>attribute</c> (the attribute key of the bridge's <c>AttributeBridge</c>), <c>op</c> (0 add, 1 multiply,
/// 2 override), <c>value</c> and an optional <c>priority</c>.
/// </summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/status_effect_data.svg")]
public partial class StatusEffectData : Resource
{
	/// <summary>The stacking policy names <see cref="Stacking"/> accepts.</summary>
	public const string StackingNames = "independent,refresh_duration,replace,bounded_stack,reject";

	/// <summary>The effect's name, unique per bridge; signals and reads report it.</summary>
	[Export] public string Id { get; set; } = "";
	/// <summary>Ticks the effect stays active: applied at tick T, gone from tick T + duration. 0 = until removed.</summary>
	[Export(PropertyHint.Range, "0,1000000,1,or_greater")] public int DurationTicks { get; set; }
	/// <summary>Ticks between periodic signals, counted from the start tick. 0 = not periodic.</summary>
	[Export(PropertyHint.Range, "0,1000000,1,or_greater")] public int PeriodTicks { get; set; }
	/// <summary>What a second application to the same target does: one of <see cref="StackingNames"/>.</summary>
	[Export(PropertyHint.Enum, StackingNames)] public string Stacking { get; set; } = "";
	/// <summary>The stack cap of <c>bounded_stack</c>; ignored by the other policies.</summary>
	[Export(PropertyHint.Range, "1,1000,1,or_greater")] public int MaxStacks { get; set; } = 1;
	/// <summary>Category names matched by <see cref="StatusEffectBridge.dispel"/> (at most 64 per bridge).</summary>
	[Export] public string[] Tags { get; set; } = System.Array.Empty<string>();
	/// <summary>Whether <see cref="StatusEffectBridge.dispel"/> may remove it. <see cref="StatusEffectBridge.remove"/> ignores this.</summary>
	[Export] public bool Dispellable { get; set; }
	/// <summary>End the effect when its source entity is destroyed; otherwise the source is kept for attribution only.</summary>
	[Export] public bool RemoveWhenSourceDestroyed { get; set; }
	/// <summary>Modifiers by attribute key, applied once per stack while the effect is active.</summary>
	[Export] public Array<Dictionary> Modifiers { get; set; } = new();
}
