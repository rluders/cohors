namespace Cohors.Tests;

using System;
using System.Linq;
using GdUnit4;
using Cohors.Formation;
using static GdUnit4.Assertions;

/// <summary>M3-06: FormationSlots, the C# slot generator behind FormationLayout (C-11).</summary>
[TestSuite]
public class FormationSlotsTest
{
	private const float Tolerance = 1e-4f;

	private static FormationParameters Layout(FormationKind kind, float spacing = 2f, int ranks = 2,
		float orientation = 0f, FormationAnchor anchor = FormationAnchor.Center, int maxSlots = 64,
		params SlotOffset[] offsets) =>
		new(kind, spacing, ranks, orientation, anchor, maxSlots, offsets);

	private static float Distance(SlotOffset a, SlotOffset b) => MathF.Sqrt((a.X - b.X) * (a.X - b.X) + (a.Y - b.Y) * (a.Y - b.Y));

	private static float MinPairDistance(SlotOffset[] slots)
	{
		var min = float.MaxValue;
		for (var i = 0; i < slots.Length; i++)
		{
			for (var j = i + 1; j < slots.Length; j++)
			{
				min = MathF.Min(min, Distance(slots[i], slots[j]));
			}
		}
		return min;
	}

	private static void AssertSlot(SlotOffset actual, float x, float y)
	{
		AssertThat(actual.X).IsEqualApprox(x, Tolerance);
		AssertThat(actual.Y).IsEqualApprox(y, Tolerance);
	}

	[TestCase(FormationKind.Line)]
	[TestCase(FormationKind.Grid)]
	[TestCase(FormationKind.Wedge)]
	[TestCase(FormationKind.Circle)]
	public void EveryBuiltInKindProducesOneSlotPerUnit(FormationKind kind)
	{
		foreach (var count in new[] { 1, 2, 3, 5, 8, 13, 64 })
		{
			var slots = FormationSlots.Generate(Layout(kind), count);
			AssertThat(slots.Length).IsEqual(count);
			if (count > 1)
			{
				AssertThat(MinPairDistance(slots)).IsGreaterEqual(2f - Tolerance);
			}
		}
		AssertThat(FormationSlots.Generate(Layout(kind), 0).Length).IsEqual(0);
		AssertThat(FormationSlots.Generate(Layout(kind), -3).Length).IsEqual(0);
	}

	[TestCase]
	public void LineRunsLeftToRightAtSpacingCentredOnTheOrigin()
	{
		var slots = FormationSlots.Generate(Layout(FormationKind.Line, spacing: 1.5f), 4);
		AssertSlot(slots[0], -2.25f, 0f);
		AssertSlot(slots[1], -0.75f, 0f);
		AssertSlot(slots[2], 0.75f, 0f);
		AssertSlot(slots[3], 2.25f, 0f);
	}

	[TestCase]
	public void GridFillsTheFrontRankFirstAndCentresAPartialRank()
	{
		// 5 units in 2 ranks: 3 columns, front rank (y = 0 before anchoring) then 2 centred behind.
		var slots = FormationSlots.Generate(Layout(FormationKind.Grid, spacing: 2f, ranks: 2, anchor: FormationAnchor.Front), 5);
		AssertSlot(slots[0], -2f, 0f);
		AssertSlot(slots[1], 0f, 0f);
		AssertSlot(slots[2], 2f, 0f);
		AssertSlot(slots[3], -1f, 2f);
		AssertSlot(slots[4], 1f, 2f);
	}

	[TestCase]
	public void GridUsesEveryAuthoredRankWhenThereAreEnoughUnits()
	{
		// 5 units in 4 ranks: 4 rows, the front rank holds the extra unit.
		var slots = FormationSlots.Generate(Layout(FormationKind.Grid, spacing: 2f, ranks: 4, anchor: FormationAnchor.Front), 5);
		AssertThat(slots.Select(s => s.Y).Distinct().Count()).IsEqual(4);
		AssertSlot(slots[0], -1f, 0f);
		AssertSlot(slots[1], 1f, 0f);
		AssertSlot(slots[2], 0f, 2f);
		AssertSlot(slots[3], 0f, 4f);
		AssertSlot(slots[4], 0f, 6f);
		// 10 units in 4 ranks: 3, 3, 2, 2.
		var ten = FormationSlots.Generate(Layout(FormationKind.Grid, spacing: 1f, ranks: 4, anchor: FormationAnchor.Front), 10);
		AssertThat(ten.GroupBy(s => s.Y).Select(g => g.Count()).ToArray()).ContainsExactly(3, 3, 2, 2);
	}

	[TestCase]
	public void GridWithMoreRanksThanUnitsIsAColumn()
	{
		var slots = FormationSlots.Generate(Layout(FormationKind.Grid, spacing: 1f, ranks: 4, anchor: FormationAnchor.Front), 3);
		AssertSlot(slots[0], 0f, 0f);
		AssertSlot(slots[1], 0f, 1f);
		AssertSlot(slots[2], 0f, 2f);
	}

	[TestCase]
	public void WedgeHasTheTipInFrontThenLeftRightPairsAtSpacingAlongEachArm()
	{
		var slots = FormationSlots.Generate(Layout(FormationKind.Wedge, spacing: 2f, anchor: FormationAnchor.Front), 5);
		var step = 2f * MathF.Sqrt(0.5f);
		AssertSlot(slots[0], 0f, 0f);
		AssertSlot(slots[1], -step, step);
		AssertSlot(slots[2], step, step);
		AssertSlot(slots[3], -2f * step, 2f * step);
		AssertSlot(slots[4], 2f * step, 2f * step);
		AssertThat(Distance(slots[0], slots[1])).IsEqualApprox(2f, Tolerance);
		AssertThat(Distance(slots[1], slots[3])).IsEqualApprox(2f, Tolerance);
	}

	[TestCase]
	public void CircleStartsAtTheFrontGoesClockwiseAndKeepsChordSpacing()
	{
		var slots = FormationSlots.Generate(Layout(FormationKind.Circle, spacing: 3f), 6);
		// Six slots: the radius equals the chord.
		AssertSlot(slots[0], 0f, -3f);
		AssertThat(slots[1].X).IsGreater(0f);
		AssertThat(slots[1].Y).IsLess(0f);
		AssertSlot(slots[3], 0f, 3f);
		for (var i = 0; i < slots.Length; i++)
		{
			AssertThat(Distance(slots[i], slots[(i + 1) % slots.Length])).IsEqualApprox(3f, Tolerance);
			AssertThat(Distance(slots[i], new SlotOffset(0f, 0f))).IsEqualApprox(3f, Tolerance);
		}
		AssertThat(FormationSlots.Generate(Layout(FormationKind.Circle), 1)[0]).IsEqual(new SlotOffset(0f, 0f));
	}

	[TestCase(FormationKind.Line)]
	[TestCase(FormationKind.Grid)]
	[TestCase(FormationKind.Wedge)]
	[TestCase(FormationKind.Circle)]
	public void SymmetricShapesMirrorAcrossTheForwardAxis(FormationKind kind)
	{
		// Counts with no unpaired slot: every slot has a mirror (-x, y) in the set.
		var count = kind == FormationKind.Grid ? 6 : kind == FormationKind.Circle ? 8 : 7;
		var slots = FormationSlots.Generate(Layout(kind), count);
		foreach (var slot in slots)
		{
			AssertThat(slots.Any(other => MathF.Abs(other.X + slot.X) < Tolerance && MathF.Abs(other.Y - slot.Y) < Tolerance)).IsTrue();
		}
		AssertThat(slots.Sum(s => s.X)).IsEqualApprox(0f, Tolerance);
	}

	[TestCase]
	public void AnchorsMoveTheShapeAlongTheForwardAxisOnly()
	{
		var center = FormationSlots.Generate(Layout(FormationKind.Grid, ranks: 3), 9);
		var front = FormationSlots.Generate(Layout(FormationKind.Grid, ranks: 3, anchor: FormationAnchor.Front), 9);
		var back = FormationSlots.Generate(Layout(FormationKind.Grid, ranks: 3, anchor: FormationAnchor.Back), 9);
		AssertThat(center.Average(s => s.Y)).IsEqualApprox(0f, Tolerance);
		AssertThat(front.Min(s => s.Y)).IsEqualApprox(0f, Tolerance);
		AssertThat(back.Max(s => s.Y)).IsEqualApprox(0f, Tolerance);
		for (var i = 0; i < 9; i++)
		{
			AssertThat(front[i].X).IsEqual(center[i].X);
			AssertThat(back[i].X).IsEqual(center[i].X);
		}
	}

	[TestCase]
	public void OrientationRotatesClockwiseLikeVector2Rotated()
	{
		var slots = FormationSlots.Generate(Layout(FormationKind.Line, spacing: 2f, orientation: 90f), 2);
		// (-1, 0) and (1, 0) rotated by +90 degrees: (0, -1) and (0, 1).
		AssertSlot(slots[0], 0f, -1f);
		AssertSlot(slots[1], 0f, 1f);
	}

	[TestCase]
	public void PerSlotOffsetsNudgeBuiltInSlotsAfterAnchoring()
	{
		var slots = FormationSlots.Generate(Layout(FormationKind.Line, spacing: 2f, offsets: new SlotOffset(0f, 0.5f)), 3);
		AssertSlot(slots[0], -2f, 0.5f);
		AssertSlot(slots[1], 0f, 0f);
		AssertSlot(slots[2], 2f, 0f);
	}

	[TestCase]
	public void CustomLayoutUsesTheAuthoredOffsetsInOrder()
	{
		var p = Layout(FormationKind.Custom, spacing: 0f, anchor: FormationAnchor.Front,
			offsets: new[] { new SlotOffset(0f, 1f), new SlotOffset(-3f, 2f), new SlotOffset(4f, 5f) });
		var slots = FormationSlots.Generate(p, 10);
		AssertThat(slots.Length).IsEqual(3);
		AssertThat(FormationSlots.SlotCount(p, 10)).IsEqual(3);
		AssertSlot(slots[0], 0f, 0f);
		AssertSlot(slots[1], -3f, 1f);
		AssertSlot(slots[2], 4f, 4f);
		AssertThat(FormationSlots.Validate(p)).IsEmpty();
	}

	[TestCase]
	public void GenerationIsStableAndOnlyAFrontWedgeIsPrefixConsistent()
	{
		var frontWedge = Layout(FormationKind.Wedge, anchor: FormationAnchor.Front);
		var first = FormationSlots.Generate(frontWedge, 9);
		var second = FormationSlots.Generate(frontWedge, 9);
		AssertThat(first.SequenceEqual(second)).IsTrue();
		AssertThat(first.Take(6).SequenceEqual(FormationSlots.Generate(frontWedge, 6))).IsTrue();

		// A line is centred on the count, so its first slot moves when units join.
		var line = Layout(FormationKind.Line, spacing: 1f);
		AssertSlot(FormationSlots.Generate(line, 3)[0], -1f, 0f);
		AssertSlot(FormationSlots.Generate(line, 5)[0], -2f, 0f);
		AssertThat(FormationSlots.Generate(line, 5).Take(3).SequenceEqual(FormationSlots.Generate(line, 3))).IsFalse();

		// CENTER and BACK anchors shift every slot by an amount that depends on the count.
		foreach (var anchor in new[] { FormationAnchor.Center, FormationAnchor.Back })
		{
			var wedge = Layout(FormationKind.Wedge, anchor: anchor);
			var nine = FormationSlots.Generate(wedge, 9);
			var six = FormationSlots.Generate(wedge, 6);
			AssertThat(nine.Take(6).SequenceEqual(six)).OverrideFailureMessage($"{anchor} wedge kept its prefix").IsFalse();
			AssertThat(MathF.Abs(nine[0].Y - six[0].Y) > Tolerance).IsTrue();
		}
	}

	[TestCase]
	public void CountsAboveTheLimitAreClamped()
	{
		AssertThat(FormationSlots.Generate(Layout(FormationKind.Grid, maxSlots: 10), 50).Length).IsEqual(10);
		AssertThat(FormationSlots.SlotCount(Layout(FormationKind.Line, maxSlots: 5000), 5000)).IsEqual(FormationSlots.HardSlotLimit);
	}

	[TestCase]
	public void InvalidParametersWarnAndGenerateNothing()
	{
		var cases = new[]
		{
			(Layout(FormationKind.Line, spacing: 0f), "spacing"),
			(Layout(FormationKind.Circle, spacing: -1f), "spacing"),
			(Layout(FormationKind.Wedge, spacing: float.NaN), "spacing"),
			(Layout(FormationKind.Grid, ranks: 0), "ranks"),
			(Layout((FormationKind)42), "kind"),
			(Layout(FormationKind.Line, anchor: (FormationAnchor)9), "anchor"),
			(Layout(FormationKind.Line, orientation: float.PositiveInfinity), "orientation"),
			(Layout(FormationKind.Custom), "custom"),
			(Layout(FormationKind.Line, offsets: new SlotOffset(float.NaN, 0f)), "slot_offsets[0]"),
		};
		foreach (var (p, expected) in cases)
		{
			var warnings = FormationSlots.Validate(p);
			AssertThat(warnings.Any(w => w.Contains(expected))).OverrideFailureMessage($"no '{expected}' warning in [{string.Join("; ", warnings)}]").IsTrue();
			AssertThat(FormationSlots.Generate(p, 5).Length).IsEqual(0);
		}
	}

	[TestCase]
	public void LimitAndOverlapProblemsWarnButStillGenerate()
	{
		var tooMany = Layout(FormationKind.Line, maxSlots: 2, offsets: new[] { new SlotOffset(0f, 0f), new SlotOffset(0f, 0f), new SlotOffset(0f, 0f) });
		AssertThat(FormationSlots.Validate(tooMany).Any(w => w.Contains("more than max_slots"))).IsTrue();
		AssertThat(FormationSlots.Validate(Layout(FormationKind.Line, maxSlots: 0)).Any(w => w.Contains("max_slots"))).IsTrue();
		AssertThat(FormationSlots.Validate(Layout(FormationKind.Line, maxSlots: 2000)).Any(w => w.Contains("max_slots"))).IsTrue();
		var overlap = Layout(FormationKind.Line, spacing: 1f, offsets: new[] { new SlotOffset(1f, 0f) });
		AssertThat(FormationSlots.Validate(overlap).Any(w => w.Contains("slots 0 and 1 overlap"))).IsTrue();
		AssertThat(FormationSlots.Generate(overlap, 2).Length).IsEqual(2);
	}

	[TestCase]
	public void DefaultLayoutsAreValid()
	{
		foreach (var kind in new[] { FormationKind.Line, FormationKind.Grid, FormationKind.Wedge, FormationKind.Circle })
		{
			AssertThat(FormationSlots.Validate(Layout(kind))).IsEmpty();
		}
	}
}
