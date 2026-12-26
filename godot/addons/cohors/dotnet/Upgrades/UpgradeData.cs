namespace Cohors.Upgrades;

using Godot;
using Godot.Collections;

/// <summary>
/// An upgrade's data for the inspector (#444), registered with <see cref="UpgradeModule.define"/>; the same keys as
/// the Dictionary form. <see cref="Cost"/> maps a resource type of the team's <c>EconomyModule</c> stock to an amount.
/// Each entry of <see cref="Modifiers"/> is a Dictionary with <c>attribute</c> (an attribute key of the module's
/// <c>AttributeBridge</c>), <c>op</c> (0 add, 1 multiply, 2 override), <c>value</c>, an optional <c>priority</c> and an
/// optional <c>applies_to</c> (the entity kind given to <see cref="UpgradeModule.add_entity"/>; empty: every entity of
/// the team).
/// </summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/upgrade_data.svg")]
public partial class UpgradeData : Resource
{
	/// <summary>The repeat policy names <see cref="Repeat"/> accepts.</summary>
	public const string RepeatNames = "one_time,repeatable";

	/// <summary>The upgrade's name, unique per module; signals and queries report it.</summary>
	[Export] public string Id { get; set; } = "";
	/// <summary>Resource type to amount, paid from the team's stock when the upgrade is applied.</summary>
	[Export] public Dictionary Cost { get; set; } = new();
	/// <summary>Attribute modifiers, installed on the team's entities (see the class description).</summary>
	[Export] public Array<Dictionary> Modifiers { get; set; } = new();
	/// <summary><c>one_time</c> (a second request is refused) or <c>repeatable</c> (stacks, up to <see cref="MaxApplications"/>).</summary>
	[Export(PropertyHint.Enum, RepeatNames)] public string Repeat { get; set; } = "one_time";
	/// <summary>Most applications of a repeatable upgrade per team; 0 = no cap. Ignored for <c>one_time</c>.</summary>
	[Export(PropertyHint.Range, "0,1000,1,or_greater")] public int MaxApplications { get; set; }
	/// <summary>Upgrades sharing a non-empty group exclude each other per team.</summary>
	[Export] public string ExclusiveGroup { get; set; } = "";
	/// <summary>The id of a <c>RequirementModule</c> definition the team must pass; empty = none.</summary>
	[Export] public string Requirement { get; set; } = "";
	/// <summary>Whether <see cref="UpgradeModule.submit_revoke"/> may take it back (never refunded).</summary>
	[Export] public bool Revocable { get; set; }

	/// <summary>The Dictionary form of this data, as <see cref="UpgradeModule.define"/> reads it.</summary>
	public Dictionary to_dictionary() => new()
	{
		["id"] = Id ?? "",
		["cost"] = Cost ?? new Dictionary(),
		["modifiers"] = Modifiers ?? new Array<Dictionary>(),
		["repeat"] = Repeat ?? "",
		["max_applications"] = MaxApplications,
		["exclusive_group"] = ExclusiveGroup ?? "",
		["requirement"] = Requirement ?? "",
		["revocable"] = Revocable,
	};
}
