namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using System.Linq;
using System.Reflection;
using Godot;

/// <summary>
/// Keeps the <see cref="CSharpScript"/> of every C# <see cref="RefCounted"/> type in this assembly loaded for the
/// whole test run (#528).
/// <para>
/// A RefCounted created from C# (<c>new DamageModelBridge()</c>) and dropped is freed by the .NET finalizer thread.
/// When it is the last instance of its type, its script goes with it, and the next <c>new</c> registers the script
/// again on the main thread. The engine's script registry is not safe for that overlap (godotengine/godot#87405):
/// the two threads can deadlock, and GdUnit4Net then hangs until VSTest's session timeout. With the scripts
/// pinned, a script is never torn down while the suite runs.
/// </para>
/// Call <see cref="KeepAll"/> from a <c>[Before]</c> of every suite that creates a C# RefCounted (bridges,
/// Resources); <c>CSharpScriptPinsTest</c> checks that they do.
/// </summary>
public static class CSharpScriptPins
{
	private static readonly object Gate = new();
	private static List<Script>? _scripts;

	/// <summary>Loads and keeps every script once; later calls do nothing. Returns how many scripts are kept.</summary>
	public static int KeepAll()
	{
		lock (Gate)
		{
			if (_scripts != null)
			{
				return _scripts.Count;
			}
			var scripts = new List<Script>();
			foreach (var (type, path) in PinnedTypes())
			{
				var script = ResourceLoader.Load<Script>(path);
				if (script == null)
				{
					throw new InvalidOperationException($"CSharpScriptPins: cannot load the script of {type.FullName} at {path}.");
				}
				scripts.Add(script);
			}
			_scripts = scripts;
			return scripts.Count;
		}
	}

	/// <summary>The C# RefCounted types with a script file, and the path of each script.</summary>
	public static IEnumerable<(Type Type, string Path)> PinnedTypes() =>
		typeof(CSharpScriptPins).Assembly.GetTypes()
			.Where(t => typeof(RefCounted).IsAssignableFrom(t) && !t.IsAbstract && !t.IsGenericTypeDefinition)
			.Select(t => (Type: t, Path: t.GetCustomAttribute<ScriptPathAttribute>()?.Path))
			.Where(p => !string.IsNullOrEmpty(p.Path))
			.Select(p => (p.Type, p.Path!));
}
