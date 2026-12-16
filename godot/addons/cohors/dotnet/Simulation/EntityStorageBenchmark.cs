#pragma warning disable IDE1006 // Method names are snake_case so GDScript can call them.
using Godot;

namespace RTSFramework.Simulation;

/// <summary>
/// GDScript handle for the <c>entity_storage</c> benchmark (M4-02): fills an <see cref="EntityStorage"/>
/// with units and runs one batch integration step over it, so the scenario crosses the language
/// boundary once per batch (ADR-009). Not part of the simulation API.
/// </summary>
public partial class EntityStorageBenchmark : RefCounted
{
	private EntityStorage _storage = new();

	/// <summary>Replaces the storage with <paramref name="count"/> units spread on a grid.</summary>
	public int populate(int count)
	{
		_storage = new EntityStorage(16);
		for (var n = 0; n < count; n++)
		{
			_storage.Create(n % 100, 0, n / 100, (ushort)(n & 1), 0.5f, 3f);
		}
		return _storage.Count;
	}

	/// <summary>Moves every unit with a velocity by dt; returns how many were visited.</summary>
	public int integrate(float dt)
	{
		var visited = 0;
		var px = _storage.PositionX;
		var pz = _storage.PositionZ;
		var vx = _storage.VelocityX;
		var vz = _storage.VelocityZ;
		var speed = _storage.Speed;
		foreach (var i in _storage.Live(EntityStorage.TransformBit | EntityStorage.VelocityBit))
		{
			vx[i] = speed[i] * 0.5f;
			vz[i] = speed[i] * 0.25f;
			px[i] += vx[i] * dt;
			pz[i] += vz[i] * dt;
			visited++;
		}
		return visited;
	}

	public Godot.Collections.Dictionary get_stats() => new()
	{
		["count"] = _storage.Count,
		["capacity"] = _storage.Capacity,
		["bytes_per_slot"] = EntityStorage.BytesPerSlot + 9,
		["memory_bytes"] = _storage.EstimatedBytes,
	};
}
