using System;
using Godot;
using Cohors.Core;
using Cohors.Movement;
using Cohors.Navigation;
using Cohors.Navigation.Grid;

namespace Cohors.Simulation.Hosting;

/// <summary>
/// Adapters from the Godot-free <see cref="SimulationWorld"/> to the C++ kernels (M4-08 follow-up): the batch
/// steering of M3-05 and the batch A* of M2-09. The world stays plain C#; the host injects these through
/// <see cref="SimulationConfig"/>. When the extension is not loaded, <see cref="Apply"/> leaves the config
/// alone and the world runs the C# code.
/// </summary>
public static class NativeSimulationKernels
{
	/// <summary>True when both kernels are loaded.</summary>
	public static bool Available => NativeSteering.Available && NativeGridPathfinder.Available;

	/// <summary>
	/// <paramref name="config"/> with the native kernels filled in where the config has none and the extension
	/// is loaded. A config that already names a kernel keeps it.
	/// </summary>
	public static SimulationConfig Apply(SimulationConfig config)
	{
		var steering = config.SteeringKernel ?? CreateSteering(config.Steering);
		var path = config.PathKernel ?? CreatePathfinder();
		return ReferenceEquals(steering, config.SteeringKernel) && ReferenceEquals(path, config.PathKernel)
			? config
			: config with { SteeringKernel = steering, PathKernel = path };
	}

	/// <summary>The native steering kernel for <paramref name="config"/>, or null when not loaded or rejected.</summary>
	public static ISteeringKernel? CreateSteering(in SteeringConfig config)
	{
		var native = NativeSteering.Create();
		return native != null && native.Configure(config) ? new SteeringKernel(native) : null;
	}

	/// <summary>The native pathfinder kernel, or null when the extension is not loaded.</summary>
	public static IPathKernel? CreatePathfinder() =>
		NativeGridPathfinder.Create() is { } native ? new PathKernel(native) : null;

	private sealed class SteeringKernel : ISteeringKernel
	{
		private static readonly float[] NoObstacles = Array.Empty<float>();
		private readonly NativeSteering _native;

		public SteeringKernel(NativeSteering native)
		{
			_native = native;
		}

		public void Compute(ReadOnlySpan<Vec2> positions, ReadOnlySpan<Vec2> velocities, ReadOnlySpan<Vec2> targets,
			ReadOnlySpan<byte> modes, int[] offsets, ReadOnlySpan<int> indices, Span<Vec2> desired)
		{
			var output = _native.Compute2D(ToVectors(positions), ToVectors(velocities), ToVectors(targets),
				modes.ToArray(), offsets, indices.ToArray(), NoObstacles);
			for (var i = 0; i < desired.Length; i++)
			{
				desired[i] = new Vec2(output[i].X, output[i].Y);
			}
		}

		private static Vector2[] ToVectors(ReadOnlySpan<Vec2> values)
		{
			var result = new Vector2[values.Length];
			for (var i = 0; i < result.Length; i++)
			{
				result[i] = new Vector2(values[i].X, values[i].Y);
			}
			return result;
		}
	}

	private sealed class PathKernel : IPathKernel
	{
		private readonly NativeGridPathfinder _native;

		public PathKernel(NativeGridPathfinder native)
		{
			_native = native;
		}

		public GridPathResult[] FindMany(NavigationWorld world, ReadOnlySpan<(CellCoord Start, CellCoord Goal)> queries, int maxExpansions) =>
			_native.FindMany(world, queries, GridSearchAlgorithm.AStar, DiagonalPolicy.NoCornerCutting, maxExpansions);
	}
}
