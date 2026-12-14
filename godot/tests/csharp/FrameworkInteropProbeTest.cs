namespace RTSFramework.Tests;

using GdUnit4;
using RTSFramework.Core;
using static GdUnit4.Assertions;

/// <summary>M0-04 C# smoke test: the interop probe's pure logic.</summary>
[TestSuite]
[RequireGodotRuntime]
public class FrameworkInteropProbeTest
{
	[TestCase(0, 7)]
	[TestCase(5, 162)]
	[TestCase(-1, -24)]
	public void ComputeChecksumIsDeterministic(int seed, int expected)
	{
		var probe = AutoFree(new FrameworkInteropProbe())!;
		AssertThat(probe.ComputeChecksum(seed)).IsEqual(expected);
		AssertThat(probe.ComputeChecksum(seed)).IsEqual(probe.ComputeChecksum(seed));
	}
}
