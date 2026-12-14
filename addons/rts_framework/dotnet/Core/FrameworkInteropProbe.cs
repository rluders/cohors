using Godot;

namespace RTSFramework.Core;

/// <summary>
/// Minimal C# node that proves the GDScript to C# interop path (M0-02).
/// It has no scene-tree dependencies, so its logic can also run under a plain dotnet test.
/// </summary>
[GlobalClass]
public partial class FrameworkInteropProbe : Node
{
	/// <summary>Pure and deterministic: the same seed always returns the same value.</summary>
	public int ComputeChecksum(int seed)
	{
		return unchecked(seed * 31 + 7);
	}
}
