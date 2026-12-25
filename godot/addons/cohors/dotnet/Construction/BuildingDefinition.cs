namespace Cohors.Construction;

using System.Collections.Generic;
using Godot;

/// <summary>
/// A building's placement data (M8-04), authored in the editor: the opaque definition key, the footprint and
/// the work its construction site needs. No logic and no scene: what the key means and which scene the game
/// spawns on completion stay with the game. Read by <see cref="ConstructionBridge"/>.
/// Footprints are in world units around the pivot on the ground plane (2D: XY; 3D: XZ). A non-empty
/// <see cref="Outline"/> is used as is; otherwise the footprint is a <see cref="Size"/> rectangle.
/// </summary>
[GlobalClass]
[Icon("res://addons/cohors/icons/building_definition.svg")]
public partial class BuildingDefinition : Resource
{
	[Export] public string DefinitionKey { get; set; } = "";
	/// <summary>Width (X) and depth (Y in 2D, Z in 3D) of a rectangle centred on the pivot.</summary>
	[Export] public Vector2 Size { get; set; } = Vector2.One;
	/// <summary>Optional polygon around the pivot; overrides <see cref="Size"/> when it has any point.</summary>
	[Export] public Vector2[] Outline { get; set; } = System.Array.Empty<Vector2>();
	/// <summary>Integer work units the site needs before it completes; must be positive.</summary>
	[Export] public long RequiredWork { get; set; } = 100;
	/// <summary>Work the simulation step adds per tick, for self-building sites. 0 = builders only.</summary>
	[Export] public long PassiveWorkPerTick { get; set; }

	/// <summary>The footprint the C# core validates. A fresh copy each call, so later edits never change a committed site.</summary>
	public Footprint ToFootprint()
	{
		if (Outline.Length == 0)
		{
			return Footprint.Rectangle(Size.X, Size.Y);
		}
		var points = new List<PlacementPoint>(Outline.Length);
		foreach (var p in Outline)
		{
			points.Add(new PlacementPoint(p.X, p.Y));
		}
		return new Footprint(points);
	}
}
