using System;
using Godot;

namespace Cohors.Tests.Fixtures;

/// <summary>
/// Lets a GDScript check drive the .NET GC (#497): collect, run every pending finalizer, and read the
/// managed heap size. A C# object whose wrapper was collected but not finalized yet keeps its native
/// object alive; at shutdown Godot no longer reaches it, reports "Leaked unsafe reference" and its
/// finalizer races the runtime teardown. Draining before quitting removes that race from a check.
/// Debug builds only, like every file under tests/.
/// </summary>
public partial class DotnetGc : RefCounted
{
	/// <summary>
	/// Collects every generation without waiting for finalizers: a collected C# Resource then waits in
	/// the finalizer queue, the window in which a cached load() brings it back.
	/// </summary>
	public void collect() => GC.Collect();

	/// <summary>Collects every generation and waits until the finalizer queue is empty.</summary>
	public void drain()
	{
		GC.Collect();
		GC.WaitForPendingFinalizers();
		GC.Collect();
	}

	/// <summary>The managed heap size in bytes, after a full collection when <paramref name="collect"/>.</summary>
	public long managed_bytes(bool collect) => GC.GetTotalMemory(collect);

	/// <summary>How many gen-0 collections ran so far.</summary>
	public int collections() => GC.CollectionCount(0);
}
