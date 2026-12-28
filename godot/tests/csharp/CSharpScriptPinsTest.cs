namespace Cohors.Tests;

using System;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using GdUnit4;
using Godot;
using Cohors.Combat;
using static GdUnit4.Assertions;

/// <summary>#528: the C# suite keeps its RefCounted scripts loaded, so the finalizer never frees one mid-run.</summary>
[TestSuite]
[RequireGodotRuntime]
public class CSharpScriptPinsTest
{
	[TestCase]
	public void TheScriptOutlivesTheLastInstanceFreedByTheFinalizer()
	{
		CSharpScriptPins.KeepAll();
		ulong script = CreateAndDropBridge();
		for (int i = 0; i < 2; i++)
		{
			GC.Collect();
			GC.WaitForPendingFinalizers();
		}
		// Without the pin, the finalizer frees the bridge and then its script, and the next `new` registers the
		// script again while another bridge may be finalized: the hang of #528.
		AssertThat(GodotObject.IsInstanceIdValid(script))
			.OverrideFailureMessage("the DamageModelBridge script was freed with its last instance").IsTrue();
		var again = new DamageModelBridge();
		AssertThat(((GodotObject)again.GetScript()).GetInstanceId()).IsEqual(script);
	}

	[TestCase]
	public void EveryRefCountedTypeWithAScriptIsPinned()
	{
		var pinned = CSharpScriptPins.PinnedTypes().Select(p => p.Type).ToList();
		AssertThat(pinned.Contains(typeof(DamageModelBridge))).IsTrue();
		AssertThat(CSharpScriptPins.KeepAll()).IsEqual(pinned.Count);
	}

	[TestCase]
	public void EverySuiteThatCreatesACSharpRefCountedKeepsTheScripts()
	{
		var names = string.Join("|", CSharpScriptPins.PinnedTypes().Select(p => Regex.Escape(p.Type.Name)));
		var creates = new Regex($@"\bnew\s+(?:[\w.]+\.)?(?:{names})\s*[({{]");
		var folder = ProjectSettings.GlobalizePath("res://tests/csharp");
		var missing = Directory.GetFiles(folder, "*Test.cs")
			.Where(f => Path.GetFileName(f) != nameof(CSharpScriptPinsTest) + ".cs")
			.Where(f =>
			{
				var source = File.ReadAllText(f);
				return creates.IsMatch(source) && !source.Contains("CSharpScriptPins.KeepAll()");
			})
			.Select(Path.GetFileName)
			.ToList();
		AssertThat(missing.Count)
			.OverrideFailureMessage($"add `[Before] public void KeepCSharpScripts() => CSharpScriptPins.KeepAll();` to: {string.Join(", ", missing)}")
			.IsEqual(0);
	}

	private static ulong CreateAndDropBridge()
	{
		var bridge = new DamageModelBridge();
		bridge.configure(10, true);
		return ((GodotObject)bridge.GetScript()).GetInstanceId();
	}
}
