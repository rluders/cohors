#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using System;
using System.Collections.Generic;
using Godot;

namespace Cohors.Formation;

/// <summary>
/// The Godot face of <see cref="FormationSlots"/> (C-11, M3-06). FormationLayout (GDScript) loads it by
/// path and passes itself: one call reads the layout's exported values and returns every slot at once,
/// so nothing crosses the language boundary per slot. FormationAssignment (GDScript) uses
/// <see cref="assign"/> the same way: one call per group order, never one per unit.
/// </summary>
public partial class FormationSlotGenerator : RefCounted
{
	/// <summary>The local slot offsets on the movement plane (x right, forward -y), in slot order.</summary>
	public Vector2[] generate(Resource layout, int count) => ToVectors(FormationSlots.Generate(Read(layout), count));

	/// <summary>
	/// Slots and warnings from one call, for previews: { "slots": Vector2[], "warnings": string[] }.
	/// </summary>
	public Godot.Collections.Dictionary describe(Resource layout, int count)
	{
		var parameters = Read(layout);
		return new Godot.Collections.Dictionary
		{
			["slots"] = ToVectors(FormationSlots.Generate(parameters, count)),
			["warnings"] = FormationSlots.Validate(parameters).ToArray(),
		};
	}

	public int slot_count(Resource layout, int requested) => FormationSlots.SlotCount(Read(layout), requested);

	public int slot_capacity(Resource layout) => FormationSlots.SlotCapacity(Read(layout));

	public string[] validate(Resource layout) => FormationSlots.Validate(Read(layout)).ToArray();

	public int hard_slot_limit() => FormationSlots.HardSlotLimit;

	public int greedy_limit() => FormationAssignment.GreedyLimit;

	/// <summary>
	/// Slot assignment in one call (M3-07): generates the layout's slots for the unit count, places them
	/// around <paramref name="anchor"/> facing <paramref name="facing"/>, and assigns the units (see
	/// <see cref="FormationAssignment.Assign"/>). Every value is on the movement plane. Returns
	/// { "ids": long[], "slots": int[], "positions": Vector2[] }, parallel and in slot order.
	/// </summary>
	public Godot.Collections.Dictionary assign(Resource layout, long[] ids, Vector2[] positions, Vector2 anchor, Vector2 facing)
	{
		var parameters = Read(layout);
		var count = Math.Min(ids.Length, positions.Length);
		var unitIds = new long[count];
		var unitPositions = new PlanePoint[count];
		for (var i = 0; i < count; i++)
		{
			unitIds[i] = ids[i];
			unitPositions[i] = new PlanePoint(positions[i].X, positions[i].Y);
		}
		var unique = new HashSet<long>(unitIds).Count;
		var local = FormationSlots.Generate(parameters, unique);
		var world = FormationAssignment.PlaceSlots(local, new PlanePoint(anchor.X, anchor.Y), new PlanePoint(facing.X, facing.Y));
		var assigned = FormationAssignment.Assign(unitIds, unitPositions, world, new PlanePoint(facing.X, facing.Y));
		var resultIds = new long[assigned.Length];
		var resultSlots = new int[assigned.Length];
		var resultPositions = new Vector2[assigned.Length];
		for (var i = 0; i < assigned.Length; i++)
		{
			resultIds[i] = assigned[i].EntityId;
			resultSlots[i] = assigned[i].Slot;
			resultPositions[i] = new Vector2(assigned[i].Position.X, assigned[i].Position.Y);
		}
		return new Godot.Collections.Dictionary
		{
			["ids"] = resultIds,
			["slots"] = resultSlots,
			["positions"] = resultPositions,
		};
	}

	private static Vector2[] ToVectors(SlotOffset[] slots)
	{
		var result = new Vector2[slots.Length];
		for (var i = 0; i < slots.Length; i++)
		{
			result[i] = new Vector2(slots[i].X, slots[i].Y);
		}
		return result;
	}

	private static FormationParameters Read(Resource layout)
	{
		if (layout is null)
		{
			return new FormationParameters((FormationKind)(-1), 0f, 0, 0f, FormationAnchor.Center, 0, Array.Empty<SlotOffset>());
		}
		var authored = layout.Get("slot_offsets").AsVector2Array();
		var offsets = new List<SlotOffset>(authored.Length);
		foreach (var offset in authored)
		{
			offsets.Add(new SlotOffset(offset.X, offset.Y));
		}
		return new FormationParameters(
			(FormationKind)layout.Get("kind").AsInt32(),
			layout.Get("spacing").AsSingle(),
			layout.Get("ranks").AsInt32(),
			layout.Get("orientation_degrees").AsSingle(),
			(FormationAnchor)layout.Get("anchor").AsInt32(),
			layout.Get("max_slots").AsInt32(),
			offsets);
	}
}
