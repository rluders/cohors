using System;
using Godot;

namespace Cohors.Movement;

/// <summary>Which steering implementation <see cref="MovementBackend"/> uses (M3-05).</summary>
public enum SteeringImplementation
{
	/// <summary>Native when the cohors_native extension is loaded, else managed.</summary>
	Auto = 0,
	/// <summary>The C# <see cref="SteeringPipeline"/>: the reference and the fallback.</summary>
	Managed = 1,
	/// <summary>The C++ rts_core kernels through the CohorsSteering extension class.</summary>
	Native = 2,
}

/// <summary>
/// Bridges <see cref="MovementBackend"/> to the native CohorsSteering kernels (M3-05). The whole
/// desired-velocity pipeline of a batch (target, separation, avoidance, sum and cap) runs in C++ in
/// one boundary call; integration stays in C# (<see cref="MovementIntegrator"/>).
/// </summary>
public sealed class NativeSteering
{
	public const string ClassName = "CohorsSteering";

	private static readonly StringName CrowdMethod = "compute_crowd_velocities_2d";
	private static readonly StringName CrowdNeighborCountMethod = "get_crowd_neighbor_count";

	private readonly GodotObject _native;

	private NativeSteering(GodotObject native)
	{
		_native = native;
		HasCrowd = native.HasMethod(CrowdMethod);
	}

	public static bool Available => ClassDB.ClassExists(ClassName);

	/// <summary>A new native steering instance, or null when the extension is not loaded.</summary>
	public static NativeSteering? Create() =>
		Available && ClassDB.Instantiate(ClassName).AsGodotObject() is { } native ? new NativeSteering(native) : null;

	/// <summary>Copies the stage values of <paramref name="config"/>; false when the kernels reject them.</summary>
	public bool Configure(in SteeringConfig config) =>
		_native.Call("configure", config.MaxSpeed, config.ArrivalRadius, config.ArrivalTolerance, config.AgentRadius,
			config.SeparationRadius, config.SeparationWeight, config.AvoidanceLookahead, config.AvoidanceWeight).AsBool();

	/// <summary>One boundary call for the whole batch; the layout of <see cref="MovementBackend"/>.</summary>
	public Vector2[] Compute2D(Span<Vector2> positions, Span<Vector2> velocities, Span<Vector2> targets, Span<byte> modes,
		int[] neighborOffsets, int[] neighborIndices, float[] obstacles) =>
		_native.Call("compute_desired_velocities_2d", Variant.CreateFrom(positions), Variant.CreateFrom(velocities),
			Variant.CreateFrom(targets), Variant.CreateFrom(modes), neighborOffsets,
			neighborIndices, obstacles).AsVector2Array();

	/// <summary>False for an extension built before #568: the caller then finds the neighbours itself.</summary>
	public bool HasCrowd { get; }

	/// <summary>
	/// <see cref="Compute2D"/> over the batch's own neighbours within the configured separation radius.
	/// The neighbour rows never leave C++, which is most of the memory a crowd's tick would allocate.
	/// </summary>
	public Vector2[] ComputeCrowd2D(Span<Vector2> positions, Span<Vector2> velocities, Span<Vector2> targets,
		Span<byte> modes, float[] obstacles) =>
		_native.Call(CrowdMethod, Variant.CreateFrom(positions), Variant.CreateFrom(velocities),
			Variant.CreateFrom(targets), Variant.CreateFrom(modes), obstacles).AsVector2Array();

	/// <summary>The neighbours agent <paramref name="index"/> had in the last <see cref="ComputeCrowd2D"/>.</summary>
	public int CrowdNeighborCount(int index) => _native.Call(CrowdNeighborCountMethod, index).AsInt32();

	public Vector3[] Compute3D(Vector3[] positions, Vector3[] velocities, Vector3[] targets, byte[] modes,
		int[] neighborOffsets, int[] neighborIndices, float[] obstacles) =>
		_native.Call("compute_desired_velocities_3d", positions, velocities, targets, modes, neighborOffsets,
			neighborIndices, obstacles).AsVector3Array();
}
