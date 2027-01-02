#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using System.Diagnostics;
using Godot;
using Cohors.Attributes;
using Cohors.Core;
using Cohors.Spatial;

namespace Cohors.Movement;

/// <summary>
/// The GDScript-facing movement backend (C-09, M3-01): one call computes the desired velocities of a
/// whole batch of agents from packed arrays, and one call integrates them. It only converts packed
/// data and loops over agents in index order; the formulas live in <see cref="SteeringPipeline"/>
/// and <see cref="MovementIntegrator"/>.
///
/// Packed layout (every per-agent array has one entry per agent, in the same order):
/// <list type="bullet">
/// <item><c>positions</c>, <c>velocities</c>, <c>targets</c>: Vector2 (2D) or Vector3 (3D; steering
/// uses x and z, the output y is 0 for velocities and kept from the input for positions).</item>
/// <item><c>modes</c>: one byte per agent, <see cref="TargetMode"/> (0 none, 1 seek, 2 arrive).</item>
/// <item><c>neighbor_offsets</c> (agents + 1 entries) and <c>neighbor_indices</c>: agent i's
/// neighbours are <c>neighbor_indices[offsets[i] .. offsets[i + 1]]</c>, indices into the same batch,
/// applied in that order. Both empty means no neighbours. An agent listed as its own neighbour is
/// ignored. The agent index is the separation tie-break key.</item>
/// <item><c>obstacles</c>: circles shared by the batch, three floats each: x, y (z in 3D), radius.</item>
/// </list>
/// An unprepared backend returns an empty array. Malformed input (mismatched sizes, a bad offset or
/// index) returns an empty array and pushes an error; nothing is partially computed.
///
/// The profile's <c>steering_backend</c> (M3-05) selects where the desired velocities are computed:
/// the C# <see cref="SteeringPipeline"/> (managed) or the C++ kernels (<see cref="NativeSteering"/>,
/// the same stages and order in one boundary call per batch). Integration always runs in C#.
///
/// Speed limits from attributes (#342): <see cref="bind_attributes"/> binds an <see cref="AttributeBridge"/>
/// and the MovementSpeed (and optionally acceleration) attribute IDs. <see cref="resolve_limits"/> then reads,
/// per agent, the profile's max speed and max acceleration through the entity's modifiers
/// (<see cref="MovementAttributes"/>), and <see cref="integrate_limited_2d"/> integrates with those limits
/// instead of the profile's. The desired-velocity stages are linear in max speed, so the caller scales each
/// desired velocity by <c>limit / profile max_speed</c> to get what a profile with the agent's speed gives.
/// </summary>
[GlobalClass]
public partial class MovementBackend : Node
{
	private SteeringNeighbor[] _neighborScratch = Array.Empty<SteeringNeighbor>();
	private Vec2[] _planeScratch = Array.Empty<Vec2>();
	private NativeSteering? _native;
	private ISpatialIndex? _neighborIndex;
	private bool _crowdIsNative;
	private int[] _crowdOffsets = Array.Empty<int>();
	private long[] _neighborIds = Array.Empty<long>();
	private float[] _neighborXs = Array.Empty<float>();
	private float[] _neighborYs = Array.Empty<float>();
	private AttributeBridge? _attributes;
	private MovementAttributes _movementAttributes = MovementAttributes.None;

	/// <summary>The MovementProfile bound by <see cref="prepare"/>, or null.</summary>
	public Resource? Profile { get; private set; }

	/// <summary>The configuration read from <see cref="Profile"/> at <see cref="prepare"/>.</summary>
	public SteeringConfig Config { get; private set; } = SteeringConfig.Default;

	/// <summary>The steering implementation read from the profile's <c>steering_backend</c> at <see cref="prepare"/>.</summary>
	public SteeringImplementation Implementation { get; private set; } = SteeringImplementation.Auto;

	/// <summary>True when desired velocities run natively: the prepared native kernels are in use.</summary>
	public bool UsesNative => _native != null;

	public bool is_prepared() => Profile != null;

	/// <summary>"native" or "managed": what the next desired-velocity batch uses.</summary>
	public string get_steering_backend() => UsesNative ? "native" : "managed";

	/// <summary>
	/// "native" or "managed": the spatial index the last <see cref="neighbor_lists_2d"/> call or
	/// <c>MovementSystem</c> step used, or "none" before the first. It is the live instance, so a report records what ran, not what was
	/// requested.
	/// </summary>
	public string get_neighbor_index_backend() => _crowdIsNative ? "native" : _neighborIndex switch
	{
		null => "none",
		NativeSpatialIndex => "native",
		_ => "managed",
	};

	/// <summary>
	/// Binds the attribute set whose modifiers change this backend's speed limits (#342):
	/// <paramref name="max_speed_attribute"/> and <paramref name="max_acceleration_attribute"/> are attribute
	/// IDs of <paramref name="attributes"/>, -1 to keep that limit on the profile. Null unbinds. Returns "" or
	/// the error name ("NotConfigured" for an unconfigured bridge, "UnknownAttribute" for an ID its registry
	/// does not hold); on error the previous binding is kept. The binding survives <see cref="prepare"/>.
	/// </summary>
	public string bind_attributes(AttributeBridge? attributes, int max_speed_attribute, int max_acceleration_attribute)
	{
		if (attributes == null)
		{
			_attributes = null;
			_movementAttributes = MovementAttributes.None;
			return "";
		}
		var set = attributes.Set;
		if (set == null)
		{
			return "NotConfigured";
		}
		var speed = new AttributeId(max_speed_attribute);
		var acceleration = new AttributeId(max_acceleration_attribute);
		if ((!speed.IsNone && !set.Registry.Contains(speed)) || (!acceleration.IsNone && !set.Registry.Contains(acceleration)))
		{
			return AttributeError.UnknownAttribute.ToString();
		}
		_attributes = attributes;
		_movementAttributes = new MovementAttributes(speed, acceleration);
		return "";
	}

	/// <summary>True while an attribute set is bound (<see cref="bind_attributes"/>).</summary>
	public bool has_attributes() => _attributes != null;

	/// <summary>
	/// The speed limits of a batch: two floats per agent, <c>[max_speed, max_acceleration]</c>, in the order of
	/// <paramref name="entities"/> (EntityId values). Each is the profile value through the agent's modifiers
	/// (<see cref="MovementAttributes.Resolve"/>); an entity the bound set does not know, or no binding, gives
	/// the profile values. One read per agent, no allocation beyond the returned array. Unprepared: empty.
	/// </summary>
	public float[] resolve_limits(long[] entities)
	{
		if (!IsReady())
		{
			return Array.Empty<float>();
		}
		var output = new float[entities.Length * 2];
		var set = _attributes?.Set;
		for (var i = 0; i < entities.Length; i++)
		{
			var config = set == null ? Config : _movementAttributes.Resolve(set, EntityId.FromGodot(entities[i]), Config);
			output[2 * i] = config.MaxSpeed;
			output[2 * i + 1] = config.MaxAcceleration;
		}
		return output;
	}

	/// <summary>
	/// Binds a MovementProfile and reads its values; call again after editing the profile. False (and
	/// unprepared) when the profile is null or invalid, or when it asks for the native backend and
	/// the cohors_native extension is not loaded.
	/// </summary>
	public bool prepare(Resource? profile)
	{
		Profile = null;
		_native = null;
		if (profile == null)
		{
			return false;
		}
		var config = ConfigFrom(profile);
		var implementation = ImplementationFrom(profile);
		if (config.Validate().Count > 0 || !Enum.IsDefined(implementation))
		{
			return false;
		}
		NativeSteering? native = null;
		if (implementation == SteeringImplementation.Native
			|| (implementation == SteeringImplementation.Auto && NativeSteering.Available))
		{
			native = NativeSteering.Create();
			if (native == null)
			{
				return Fail("steering_backend is Native but the cohors_native extension (CohorsSteering) is not loaded");
			}
			if (!native.Configure(config))
			{
				return Fail("the native steering kernels rejected the profile");
			}
		}
		Config = config;
		Implementation = implementation;
		_native = native;
		Profile = profile;
		return true;
	}

	/// <summary>The profile's <c>steering_backend</c>; Auto when the resource has no such property.</summary>
	public static SteeringImplementation ImplementationFrom(Resource profile)
	{
		var value = profile.Get("steering_backend");
		return value.VariantType == Variant.Type.Nil ? SteeringImplementation.Auto : (SteeringImplementation)value.AsInt32();
	}

	/// <summary>Reads a MovementProfile (or any Resource with the same properties) into plain data.</summary>
	public static SteeringConfig ConfigFrom(Resource profile) => new(
		MaxSpeed: (float)profile.Get("max_speed"),
		MaxAcceleration: (float)profile.Get("max_acceleration"),
		ArrivalRadius: (float)profile.Get("arrival_radius"),
		ArrivalTolerance: (float)profile.Get("arrival_tolerance"),
		WaypointTolerance: (float)profile.Get("waypoint_tolerance"),
		AgentRadius: (float)profile.Get("agent_radius"),
		SeparationRadius: (float)profile.Get("separation_radius"),
		SeparationWeight: (float)profile.Get("separation_weight"),
		AvoidanceLookahead: (float)profile.Get("avoidance_lookahead"),
		AvoidanceWeight: (float)profile.Get("avoidance_weight"));

	/// <summary>Desired velocities for a 2D batch; see the class summary for the layout.</summary>
	public Vector2[] compute_desired_velocities_2d(Vector2[] positions, Vector2[] velocities, Vector2[] targets,
		byte[] modes, int[] neighbor_offsets, int[] neighbor_indices, float[] obstacles)
	{
		var output = new Vector2[positions.Length];
		return DesiredVelocities(positions, velocities, targets, modes, neighbor_offsets, neighbor_indices, obstacles, output)
			? output : Array.Empty<Vector2>();
	}

	/// <summary>
	/// <see cref="compute_desired_velocities_2d"/> into a caller buffer of the batch's size. False, with
	/// <paramref name="output"/> unspecified, when the backend is unprepared or rejects the batch.
	/// </summary>
	internal bool DesiredVelocities(Span<Vector2> positions, Span<Vector2> velocities, Span<Vector2> targets,
		Span<byte> modes, int[] offsets, int[] indices, float[] obstacles, Span<Vector2> output)
	{
		var n = positions.Length;
		if (_native != null && IsReady())
		{
			var native = _native.Compute2D(positions, velocities, targets, modes, offsets, indices, obstacles);
			if (native.Length != n)
			{
				return false;
			}
			native.CopyTo(output);
			return true;
		}
		if (!CheckBatch(n, velocities.Length, targets.Length, modes.Length, offsets, indices, obstacles))
		{
			return false;
		}
		if (_planeScratch.Length < n)
		{
			_planeScratch = new Vec2[n];
		}
		for (var i = 0; i < n; i++)
		{
			_planeScratch[i] = new Vec2(positions[i].X, positions[i].Y);
		}
		var obstacleData = Obstacles(obstacles);
		for (var i = 0; i < n; i++)
		{
			var v = Desired(i, _planeScratch, new Vec2(velocities[i].X, velocities[i].Y), new Vec2(targets[i].X, targets[i].Y),
				modes[i], offsets, indices, obstacleData);
			output[i] = new Vector2(v.X, v.Y);
		}
		return true;
	}

	/// <summary>
	/// Desired velocities of a crowd over its own neighbours within the separation radius: the result of
	/// <see cref="neighbor_lists_2d"/> followed by <see cref="compute_desired_velocities_2d"/>, in one
	/// boundary call when steering runs natively. <paramref name="neighborTicks"/> is the Stopwatch time
	/// of a separate neighbour query, 0 for the single call. False as <see cref="DesiredVelocities"/>.
	/// </summary>
	internal bool CrowdVelocities(Span<Vector2> positions, Span<Vector2> velocities, Span<Vector2> targets,
		Span<byte> modes, float[] obstacles, Span<Vector2> output, out long neighborTicks)
	{
		neighborTicks = 0;
		if (_native is { HasCrowd: true } native && IsReady())
		{
			_crowdIsNative = true;
			var desired = native.ComputeCrowd2D(positions, velocities, targets, modes, obstacles);
			if (desired.Length != positions.Length)
			{
				return false;
			}
			desired.CopyTo(output);
			return true;
		}
		_crowdIsNative = false;
		var started = Stopwatch.GetTimestamp();
		var (offsets, indices) = Config.SeparationWeight > 0f
			? NeighborRows(positions, Config.SeparationRadius)
			: (Array.Empty<int>(), Array.Empty<int>());
		_crowdOffsets = offsets;
		neighborTicks = Stopwatch.GetTimestamp() - started;
		return DesiredVelocities(positions, velocities, targets, modes, offsets, indices, obstacles, output);
	}

	/// <summary>True when agent <paramref name="index"/> of the last <see cref="CrowdVelocities"/> batch had neighbours.</summary>
	internal bool HasCrowdNeighbors(int index) => _crowdIsNative
		? _native!.CrowdNeighborCount(index) > 0
		: index + 1 < _crowdOffsets.Length && _crowdOffsets[index + 1] > _crowdOffsets[index];

	/// <summary>Desired velocities for a 3D batch on the (x, z) plane; output y is 0.</summary>
	public Vector3[] compute_desired_velocities_3d(Vector3[] positions, Vector3[] velocities, Vector3[] targets,
		byte[] modes, int[] neighbor_offsets, int[] neighbor_indices, float[] obstacles)
	{
		if (_native != null && IsReady())
		{
			return _native.Compute3D(positions, velocities, targets, modes, neighbor_offsets, neighbor_indices, obstacles);
		}
		var n = positions.Length;
		if (!CheckBatch(n, velocities.Length, targets.Length, modes.Length, neighbor_offsets, neighbor_indices, obstacles))
		{
			return Array.Empty<Vector3>();
		}
		var pos = new Vec2[n];
		for (var i = 0; i < n; i++)
		{
			pos[i] = new Vec2(positions[i].X, positions[i].Z);
		}
		var output = new Vector3[n];
		var obstacleData = Obstacles(obstacles);
		for (var i = 0; i < n; i++)
		{
			var v = Desired(i, pos, new Vec2(velocities[i].X, velocities[i].Z), new Vec2(targets[i].X, targets[i].Z),
				modes[i], neighbor_offsets, neighbor_indices, obstacleData);
			output[i] = new Vector3(v.X, 0f, v.Y);
		}
		return output;
	}

	/// <summary>
	/// The integration step for a 2D batch: returns <c>[positions, velocities, facings]</c> (three
	/// PackedVector2Array; facings are unit vectors, kept from the input while an agent is stopped).
	/// </summary>
	public Godot.Collections.Array integrate_2d(Vector2[] positions, Vector2[] velocities, Vector2[] desired, Vector2[] facings, float delta) =>
		integrate_limited_2d(positions, velocities, desired, facings, Array.Empty<float>(), delta);

	/// <summary>
	/// <see cref="integrate_2d"/> with per-agent limits: <paramref name="limits"/> holds
	/// <c>[max_speed, max_acceleration]</c> per agent (the layout of <see cref="resolve_limits"/>), or is empty
	/// for the profile's. A max speed of 0 holds the agent where it is.
	/// </summary>
	public Godot.Collections.Array integrate_limited_2d(Vector2[] positions, Vector2[] velocities, Vector2[] desired, Vector2[] facings,
		float[] limits, float delta)
	{
		var n = positions.Length;
		if (!CheckIntegrate(n, velocities.Length, desired.Length, facings.Length, limits.Length))
		{
			return new Godot.Collections.Array();
		}
		var outPositions = new Vector2[n];
		var outVelocities = new Vector2[n];
		var outFacings = new Vector2[n];
		var config = Config;
		for (var i = 0; i < n; i++)
		{
			if (limits.Length > 0)
			{
				config = Config with { MaxSpeed = limits[2 * i], MaxAcceleration = limits[2 * i + 1] };
			}
			var r = MovementIntegrator.Step(new Vec2(positions[i].X, positions[i].Y), new Vec2(velocities[i].X, velocities[i].Y),
				new Vec2(facings[i].X, facings[i].Y), new Vec2(desired[i].X, desired[i].Y), config, delta);
			outPositions[i] = new Vector2(r.Position.X, r.Position.Y);
			outVelocities[i] = new Vector2(r.Velocity.X, r.Velocity.Y);
			outFacings[i] = new Vector2(r.Facing.X, r.Facing.Y);
		}
		return new Godot.Collections.Array { outPositions, outVelocities, outFacings };
	}

	/// <summary>
	/// The positions and velocities of <see cref="integrate_limited_2d"/>, into caller buffers of the
	/// batch's size. <paramref name="limits"/> is empty or holds two floats per agent.
	/// </summary>
	internal void Integrate(ReadOnlySpan<Vector2> positions, ReadOnlySpan<Vector2> velocities, ReadOnlySpan<Vector2> desired,
		ReadOnlySpan<float> limits, float delta, Span<Vector2> newPositions, Span<Vector2> newVelocities)
	{
		var config = Config;
		for (var i = 0; i < positions.Length; i++)
		{
			if (limits.Length > 0)
			{
				config = Config with { MaxSpeed = limits[2 * i], MaxAcceleration = limits[2 * i + 1] };
			}
			var r = MovementIntegrator.Step(new Vec2(positions[i].X, positions[i].Y), new Vec2(velocities[i].X, velocities[i].Y),
				Vec2.Zero, new Vec2(desired[i].X, desired[i].Y), config, delta);
			newPositions[i] = new Vector2(r.Position.X, r.Position.Y);
			newVelocities[i] = new Vector2(r.Velocity.X, r.Velocity.Y);
		}
	}

	/// <summary>
	/// The integration step for a 3D batch on the (x, z) plane: returns <c>[positions, velocities,
	/// facings]</c> (three PackedVector3Array); positions keep their y, velocities and facings have y 0.
	/// </summary>
	public Godot.Collections.Array integrate_3d(Vector3[] positions, Vector3[] velocities, Vector3[] desired, Vector3[] facings, float delta) =>
		integrate_limited_3d(positions, velocities, desired, facings, Array.Empty<float>(), delta);

	/// <summary><see cref="integrate_3d"/> with per-agent limits, as <see cref="integrate_limited_2d"/>.</summary>
	public Godot.Collections.Array integrate_limited_3d(Vector3[] positions, Vector3[] velocities, Vector3[] desired, Vector3[] facings,
		float[] limits, float delta)
	{
		var n = positions.Length;
		if (!CheckIntegrate(n, velocities.Length, desired.Length, facings.Length, limits.Length))
		{
			return new Godot.Collections.Array();
		}
		var outPositions = new Vector3[n];
		var outVelocities = new Vector3[n];
		var outFacings = new Vector3[n];
		var config = Config;
		for (var i = 0; i < n; i++)
		{
			if (limits.Length > 0)
			{
				config = Config with { MaxSpeed = limits[2 * i], MaxAcceleration = limits[2 * i + 1] };
			}
			var r = MovementIntegrator.Step(new Vec2(positions[i].X, positions[i].Z), new Vec2(velocities[i].X, velocities[i].Z),
				new Vec2(facings[i].X, facings[i].Z), new Vec2(desired[i].X, desired[i].Z), config, delta);
			outPositions[i] = new Vector3(r.Position.X, positions[i].Y, r.Position.Y);
			outVelocities[i] = new Vector3(r.Velocity.X, 0f, r.Velocity.Y);
			outFacings[i] = new Vector3(r.Facing.X, 0f, r.Facing.Y);
		}
		return new Godot.Collections.Array { outPositions, outVelocities, outFacings };
	}

	/// <summary>
	/// Neighbour lists for a batch on the simulation plane, from the spatial hash (C-10): for every
	/// agent, each other agent within <paramref name="radius"/> (inclusive, the C-10 rule; separation
	/// ignores a neighbour at exactly the radius), ordered by distance, then by index, as
	/// <c>[neighbor_offsets, neighbor_indices]</c> (PackedInt32Array, the layout
	/// <see cref="compute_desired_velocities_2d"/> takes). One <c>SetPositions</c> and one
	/// <c>QueryNeighbors</c> batch per call. The hash follows the steering backend (M3-05): the C++
	/// <see cref="NativeSpatialIndex"/> (M3-04) when desired velocities run natively, the C#
	/// <see cref="SpatialHash"/> when they run managed, and native when the extension is loaded while
	/// unprepared. Both give identical rows. A radius at or below zero, or fewer than two agents, gives
	/// two empty arrays (no neighbours). It reads no profile, so it also works unprepared.
	/// </summary>
	public Godot.Collections.Array neighbor_lists_2d(Vector2[] positions, float radius)
	{
		var (offsets, indices) = NeighborRows(positions, radius);
		return new Godot.Collections.Array { offsets, indices };
	}

	/// <summary><see cref="neighbor_lists_2d"/> for C# callers: <c>(neighbor_offsets, neighbor_indices)</c>.</summary>
	internal (int[] Offsets, int[] Indices) NeighborRows(ReadOnlySpan<Vector2> positions, float radius)
	{
		var n = positions.Length;
		if (n < 2 || !(radius > 0f) || !float.IsFinite(radius))
		{
			return (Array.Empty<int>(), Array.Empty<int>());
		}
		_crowdIsNative = false;
		var index = NeighborIndex(radius, n);
		if (_neighborIds.Length < n)
		{
			_neighborIds = new long[n];
			_neighborXs = new float[n];
			_neighborYs = new float[n];
		}
		var ids = _neighborIds.AsSpan(0, n);
		for (var i = 0; i < n; i++)
		{
			// The ID is the batch index as a first-generation EntityId (C-01), so ties sort by index.
			ids[i] = new EntityId((uint)i, EntityId.FirstGeneration).ToGodot();
			_neighborXs[i] = positions[i].X;
			_neighborYs[i] = positions[i].Y;
		}
		index.SetPositions(ids, _neighborXs.AsSpan(0, n), _neighborYs.AsSpan(0, n));
		var rows = index.QueryNeighbors(ids, radius);
		var indices = new int[rows.Ids.Length];
		for (var k = 0; k < indices.Length; k++)
		{
			indices[k] = (int)EntityId.FromGodot(rows.Ids[k]).Index;
		}
		return (rows.Offsets, indices);
	}

	/// <summary>
	/// The neighbour index for one batch: emptied, on the backend that matches the steering backend,
	/// with cells of the query radius and a cap that never truncates a row (at most n - 1 neighbours).
	/// </summary>
	private ISpatialIndex NeighborIndex(float radius, int count)
	{
		var useNative = Profile == null ? NativeSpatialIndex.Available : _native != null;
		if (_neighborIndex == null || (_neighborIndex is NativeSpatialIndex) != useNative)
		{
			_neighborIndex = useNative ? NativeSpatialIndex.Create(radius, count) : null;
			_neighborIndex ??= new SpatialHash(radius, count);
		}
		else
		{
			_neighborIndex.Clear();
			if (_neighborIndex.CellSize != radius)
			{
				_neighborIndex.SetCellSize(radius);
			}
			if (_neighborIndex.MaxResults < count)
			{
				_neighborIndex.MaxResults = count;
			}
		}
		return _neighborIndex;
	}

	private Vec2 Desired(int i, Vec2[] positions, Vec2 velocity, Vec2 target, byte mode,
		int[] offsets, int[] indices, SteeringObstacle[] obstacles)
	{
		var count = 0;
		if (offsets.Length > 0)
		{
			var start = offsets[i];
			var end = offsets[i + 1];
			if (_neighborScratch.Length < end - start)
			{
				_neighborScratch = new SteeringNeighbor[end - start];
			}
			for (var k = start; k < end; k++)
			{
				var j = indices[k];
				if (j != i)
				{
					_neighborScratch[count++] = new SteeringNeighbor(positions[j], j);
				}
			}
		}
		return SteeringPipeline.DesiredVelocity(positions[i], velocity, i, target, (TargetMode)mode,
			_neighborScratch.AsSpan(0, count), obstacles, Config);
	}

	private static SteeringObstacle[] Obstacles(float[] data)
	{
		var obstacles = new SteeringObstacle[data.Length / 3];
		for (var k = 0; k < obstacles.Length; k++)
		{
			obstacles[k] = new SteeringObstacle(new Vec2(data[3 * k], data[3 * k + 1]), data[3 * k + 2]);
		}
		return obstacles;
	}

	private bool CheckBatch(int n, int velocities, int targets, int modes, int[] offsets, int[] indices, float[] obstacles)
	{
		if (!IsReady())
		{
			return false;
		}
		if (velocities != n || targets != n || modes != n)
		{
			return Fail($"positions, velocities, targets and modes must have the same size ({n}, {velocities}, {targets}, {modes})");
		}
		if (obstacles.Length % 3 != 0)
		{
			return Fail($"obstacles must hold x, y, radius triples (size {obstacles.Length})");
		}
		if (offsets.Length == 0)
		{
			return indices.Length == 0 || Fail("neighbor_indices without neighbor_offsets");
		}
		if (offsets.Length != n + 1 || offsets[0] != 0 || offsets[n] != indices.Length)
		{
			return Fail($"neighbor_offsets must have {n + 1} entries, start at 0 and end at {indices.Length}");
		}
		for (var i = 0; i < n; i++)
		{
			if (offsets[i + 1] < offsets[i])
			{
				return Fail($"neighbor_offsets must not decrease (at {i})");
			}
		}
		foreach (var j in indices)
		{
			if (j < 0 || j >= n)
			{
				return Fail($"neighbor index {j} is outside the batch of {n}");
			}
		}
		return true;
	}

	private bool CheckIntegrate(int n, int velocities, int desired, int facings, int limits)
	{
		if (!IsReady())
		{
			return false;
		}
		if (limits != 0 && limits != 2 * n)
		{
			return Fail($"limits must be empty or hold two floats per agent ({2 * n}, is {limits})");
		}
		return (velocities == n && desired == n && facings == n)
			|| Fail($"positions, velocities, desired and facings must have the same size ({n}, {velocities}, {desired}, {facings})");
	}

	/// <summary>Unprepared is a defined state (empty results, no error), as for navigation backends.</summary>
	private bool IsReady() => is_prepared();

	private static bool Fail(string message)
	{
		GD.PushError($"MovementBackend: {message}");
		return false;
	}
}
