#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using Cohors.Navigation;
using Godot;

namespace Cohors.Movement;

/// <summary>
/// The per-unit state of the Node movement path (C-09, M3-02, #568). Every mover registered with a
/// <c>MovementSystem</c> owns one slot here: its host node, order state, path and cursor, velocity,
/// facing, effective max speed, and timers live in arrays indexed by that slot and stay here between
/// ticks. GDScript only sends changes (a new order, a path, an external velocity) and receives events,
/// so a steady tick runs no GDScript per unit and crosses the language boundary once per group
/// (ADR-009).
///
/// <see cref="step_group"/> advances one movement group through a whole tick: path cursors, neighbour
/// lists, desired velocities, attribute scaling and stuck side-steps, integration, the walkability
/// clamp, host transforms, timers and orders. Units are processed in registration order, which keeps
/// the sums and the events deterministic. <c>UnitMover</c> is the public per-unit API over a slot.
/// Main thread only: it reads and writes host nodes.
///
/// The stage buffers are shared by every group and only grow, so each stage must take a span of the
/// group's size, never a whole buffer: a small group stepped after a large one sees stale tails.
/// </summary>
[GlobalClass]
public partial class MoverBatchWorkspace : RefCounted
{
	/// <summary>The values of <c>UnitMover.State</c>.</summary>
	public const byte StateIdle = 0;
	public const byte StatePending = 1;
	public const byte StateMoving = 2;

	/// <summary>The event codes <see cref="step_group"/> returns.</summary>
	public const int EventFinished = 0;
	public const int EventPassiveStarted = 1;
	public const int EventPassiveFinished = 2;

	private readonly Stack<int> _freeSlots = new();
	private int _slotCount;
	private int _pendingCount;
	private long _nextSequence;

	// Per slot, kept between ticks.
	private Node3D?[] _host3D = Array.Empty<Node3D?>();
	private Node2D?[] _host2D = Array.Empty<Node2D?>();
	private long[] _sequence = Array.Empty<long>();
	private byte[] _state = Array.Empty<byte>();
	private int[] _cursor = Array.Empty<int>();
	private Vector2[][] _path = Array.Empty<Vector2[]>();
	private double[] _maxSpeed = Array.Empty<double>();
	private Vector2[] _velocity = Array.Empty<Vector2>();
	private Vector2[] _facing = Array.Empty<Vector2>();
	private Vector2[] _lastPosition = Array.Empty<Vector2>();
	private bool[] _hasLastPosition = Array.Empty<bool>();
	private bool[] _passive = Array.Empty<bool>();
	private double[] _speedSum = Array.Empty<double>();
	private double[] _expectedSum = Array.Empty<double>();
	private double[] _expectedSpeed = Array.Empty<double>();
	private int[] _sideTicksLeft = Array.Empty<int>();
	private float[][] _speedRings = Array.Empty<float[]>();
	private double[][] _expectedRings = Array.Empty<double[]>();
	private int[] _stuckHead = Array.Empty<int>();
	private int[] _stuckCount = Array.Empty<int>();
	private int[] _stuckCapacity = Array.Empty<int>();
	private Vector2[][] _directionRings = Array.Empty<Vector2[]>();
	private Vector2[] _directionSum = Array.Empty<Vector2>();
	private int[] _directionHead = Array.Empty<int>();
	private int[] _directionCount = Array.Empty<int>();
	private int[] _directionCapacity = Array.Empty<int>();

	// Per group, replaced by set_group() and set_group_limits().
	private readonly List<int[]> _groupSlots = new();
	private readonly List<float[]> _groupLimits = new();
	private readonly List<double[]> _groupScales = new();

	// Stage buffers, per unit of the group being stepped. They only grow.
	private Vector2[] _positions = Array.Empty<Vector2>();
	private Vector2[] _velocities = Array.Empty<Vector2>();
	private Vector2[] _targets = Array.Empty<Vector2>();
	private byte[] _modes = Array.Empty<byte>();
	private float[] _heights = Array.Empty<float>();
	private Vector2[] _desired = Array.Empty<Vector2>();
	private Vector2[] _newPositions = Array.Empty<Vector2>();
	private Vector2[] _newVelocities = Array.Empty<Vector2>();
	private int[] _clampIndices = Array.Empty<int>();
	private int[] _events = Array.Empty<int>();
	private int _eventCount;

	private readonly long[] _phaseTicks = new long[6];
	private long _lastAllocatedBytes;
	private int _lastGen0;
	private int _lastGen1;
	private int _lastGen2;

	/// <summary>
	/// Microseconds the last <see cref="step_group"/> spent per phase: gather, neighbors, steering,
	/// integrate, clamp, apply (<c>MovementSystem.STEP_PHASES</c> after "paths"). With the native kernels the
	/// neighbour query is part of the steering call: its time is in steering, and neighbors is 0.
	/// </summary>
	public long[] get_last_phase_timings_us()
	{
		var output = new long[_phaseTicks.Length];
		for (var i = 0; i < output.Length; i++)
		{
			output[i] = (long)(_phaseTicks[i] * 1_000_000.0 / Stopwatch.Frequency);
		}
		return output;
	}

	/// <summary>
	/// Managed allocation and GC counts since the previous call, as <c>[bytes, gen0, gen1, gen2]</c>
	/// (bytes of this thread). Diagnostic only.
	/// </summary>
	public long[] get_allocation_delta()
	{
		var bytes = GC.GetAllocatedBytesForCurrentThread();
		var gen0 = GC.CollectionCount(0);
		var gen1 = GC.CollectionCount(1);
		var gen2 = GC.CollectionCount(2);
		var delta = new long[] { bytes - _lastAllocatedBytes, gen0 - _lastGen0, gen1 - _lastGen1, gen2 - _lastGen2 };
		_lastAllocatedBytes = bytes;
		_lastGen0 = gen0;
		_lastGen1 = gen1;
		_lastGen2 = gen2;
		return delta;
	}

	/// <summary>Reserves a slot for a mover whose host is a <c>Node2D</c> or <c>Node3D</c>; -1 for any other host.</summary>
	public int acquire_slot(GodotObject host)
	{
		if (host is not (Node2D or Node3D))
		{
			GD.PushError("MoverBatchWorkspace: a mover needs a Node2D or Node3D host");
			return -1;
		}
		if (!_freeSlots.TryPop(out var slot))
		{
			slot = _slotCount++;
			if (_sequence.Length < _slotCount)
			{
				GrowTo(Math.Max(16, _sequence.Length * 2));
			}
		}
		ResetSlot(slot);
		_host2D[slot] = host as Node2D;
		_host3D[slot] = host as Node3D;
		_sequence[slot] = _nextSequence++;
		return slot;
	}

	/// <summary>Returns a slot when its mover unregisters. The groups must be set again before the next step.</summary>
	public void release_slot(int slot)
	{
		ResetSlot(slot);
		_freeSlots.Push(slot);
	}

	/// <summary>True when a registered host was freed without unregistering.</summary>
	public bool has_freed_hosts()
	{
		for (var slot = 0; slot < _slotCount; slot++)
		{
			if ((_host3D[slot] is { } host3D && !IsInstanceValid(host3D)) || (_host2D[slot] is { } host2D && !IsInstanceValid(host2D)))
			{
				return true;
			}
		}
		return false;
	}

	/// <summary>Sets a slot's order: its state, path, and cursor. Restarts the stuck timers.</summary>
	public void set_order(int slot, int state, Vector2[] path, int cursor)
	{
		SetState(slot, (byte)state);
		_path[slot] = path;
		_cursor[slot] = cursor;
		ResetStuck(slot);
	}

	/// <summary>The slots waiting for a path, in registration order.</summary>
	public int[] get_pending_slots()
	{
		if (_pendingCount == 0)
		{
			return Array.Empty<int>();
		}
		var slots = new int[_pendingCount];
		var order = new long[_pendingCount];
		var count = 0;
		for (var slot = 0; slot < _slotCount; slot++)
		{
			if (_state[slot] == StatePending)
			{
				slots[count] = slot;
				order[count++] = _sequence[slot];
			}
		}
		Array.Sort(order, slots);
		return slots;
	}

	public int get_cursor(int slot) => _cursor[slot];

	public Vector2 get_velocity(int slot) => _velocity[slot];

	public void set_velocity(int slot, Vector2 velocity) => _velocity[slot] = velocity;

	public Vector2 get_facing(int slot) => _facing[slot];

	public void set_facing(int slot, Vector2 facing) => _facing[slot] = facing;

	/// <summary>The speed limit of the slot's last step.</summary>
	public double get_max_speed(int slot) => _maxSpeed[slot];

	public void set_max_speed(int slot, double maxSpeed) => _maxSpeed[slot] = maxSpeed;

	/// <summary>Drops every group; <see cref="set_group"/> then defines them again, from 0.</summary>
	public void clear_groups()
	{
		_groupSlots.Clear();
		_groupLimits.Clear();
		_groupScales.Clear();
	}

	/// <summary>Adds the next group: the slots stepped together, in registration order.</summary>
	public void add_group(int[] slots)
	{
		_groupSlots.Add(slots);
		_groupLimits.Add(Array.Empty<float>());
		_groupScales.Add(Array.Empty<double>());
	}

	/// <summary>
	/// The attribute limits of a group (<see cref="MovementBackend.resolve_limits"/>: max speed and max
	/// acceleration per unit) and each unit's effective / profile speed. Empty arrays use the profile.
	/// </summary>
	public void set_group_limits(int group, float[] limits, double[] scales)
	{
		_groupLimits[group] = limits;
		_groupScales[group] = scales;
	}

	/// <summary>
	/// Advances one group through a tick. Returns its events in order, as <c>slot, code</c> pairs;
	/// empty on most ticks.
	/// </summary>
	public int[] step_group(
		int group, MovementBackend backend, GodotObject? walkability, float[] obstacles,
		double profileSpeed, double waypointTolerance, double arrivalTolerance, double arrivalRadius,
		double restSpeed, int stuckWindow, double stuckSpeedFraction, int stuckSideTicks, int facingWindow,
		float delta)
	{
		var slots = _groupSlots[group];
		var limits = _groupLimits[group];
		var scales = _groupScales[group];
		var count = slots.Length;
		var limited = limits.Length == 2 * count;
		EnsureStageBuffers(count);
		_eventCount = 0;
		Array.Clear(_phaseTicks);
		var mark = Stopwatch.GetTimestamp();

		// 1. Host positions, path cursors, steering targets, and the expected speed.
		var tolerance = Math.Max(waypointTolerance, 0.000001);
		var toleranceSquared = tolerance * tolerance;
		for (var i = 0; i < count; i++)
		{
			var slot = slots[i];
			EnsureRings(slot, stuckWindow, facingWindow);
			var position = HostPosition(slot, out _heights[i]);
			if (_hasLastPosition[slot] && !position.IsEqualApprox(_lastPosition[slot]))
			{
				// Something else moved the host: the old directions say nothing about its facing.
				_directionHead[slot] = 0;
				_directionCount[slot] = 0;
				_directionSum[slot] = Vector2.Zero;
			}
			var maxSpeed = limited ? limits[2 * i] : profileSpeed;
			_maxSpeed[slot] = maxSpeed;
			var mode = TargetMode.None;
			var target = position;
			var expected = 0.0;
			var path = _path[slot];
			if (_state[slot] == StateMoving && path.Length > 0)
			{
				var cursor = _cursor[slot];
				while (cursor < path.Length - 1 && (double)path[cursor].DistanceSquaredTo(position) <= toleranceSquared)
				{
					cursor++;
				}
				_cursor[slot] = cursor;
				target = path[cursor];
				if (cursor < path.Length - 1)
				{
					mode = TargetMode.Seek;
					expected = maxSpeed;
				}
				else
				{
					mode = TargetMode.Arrive;
					var distance = (double)target.DistanceTo(position);
					if (distance > arrivalTolerance)
					{
						expected = maxSpeed * (arrivalRadius > 0.0 ? Math.Clamp(distance / arrivalRadius, 0.0, 1.0) : 1.0);
					}
				}
			}
			_expectedSpeed[slot] = expected;
			_positions[i] = position;
			_velocities[i] = _velocity[slot];
			_targets[i] = target;
			_modes[i] = (byte)mode;
		}
		var positions = _positions.AsSpan(0, count);
		var velocities = _velocities.AsSpan(0, count);
		var desired = _desired.AsSpan(0, count);
		var newPositions = _newPositions.AsSpan(0, count);
		var newVelocities = _newVelocities.AsSpan(0, count);
		EndPhase(0, ref mark);

		// 2 and 3. Neighbours and desired velocities.
		if (!backend.CrowdVelocities(positions, velocities, _targets.AsSpan(0, count), _modes.AsSpan(0, count),
			obstacles, desired, out var neighborTicks))
		{
			// An unprepared backend (its profile was edited to an invalid one) holds its units, silently.
			if (backend.is_prepared())
			{
				GD.PushError($"MoverBatchWorkspace: the movement backend rejected a batch of {count}; its units did not move this tick");
			}
			return Array.Empty<int>();
		}
		EndPhase(2, ref mark);
		_phaseTicks[1] = neighborTicks;
		_phaseTicks[2] -= neighborTicks;

		// 4. Attribute scaling and stuck side-steps.
		for (var i = 0; i < count; i++)
		{
			if (limited)
			{
				desired[i] *= (float)scales[i];
			}
			var slot = slots[i];
			if (_state[slot] == StateMoving && _sideTicksLeft[slot] > 0)
			{
				_sideTicksLeft[slot]--;
				desired[i] = SideStep(slot, positions[i], desired[i]);
			}
		}
		EndPhase(0, ref mark);

		// 5. Integration.
		backend.Integrate(positions, velocities, desired, limits, delta, newPositions, newVelocities);
		EndPhase(3, ref mark);

		// 6. Walkability clamp, on the backend of the group's domain.
		if (walkability != null && IsInstanceValid(walkability) && delta > 0f)
		{
			ClampToWalkable(walkability, slots, positions, newPositions, newVelocities, delta);
		}
		EndPhase(4, ref mark);

		// 7. Host transforms, timers, orders, and events.
		var passiveThreshold = Math.Max(restSpeed, 0.000001);
		for (var i = 0; i < count; i++)
		{
			var slot = slots[i];
			var position = newPositions[i];
			var velocity = newVelocities[i];
			var moved = velocity != Vector2.Zero || velocities[i] != Vector2.Zero || position != _lastPosition[slot];
			_velocity[slot] = velocity;
			var speed = (double)velocity.Length();
			var smoothed = SmoothedFacing(slot, velocity, speed, restSpeed, facingWindow);
			if (smoothed != Vector2.Zero)
			{
				_facing[slot] = smoothed;
			}
			if (moved)
			{
				ApplyTransform(slot, position, _heights[i], smoothed);
			}
			_hasLastPosition[slot] = true;
			_lastPosition[slot] = position;
			if (_state[slot] == StateMoving)
			{
				UpdateOrder(slot, position, speed, backend, i,
					arrivalTolerance, arrivalRadius, stuckWindow, stuckSpeedFraction, stuckSideTicks);
			}
			var passive = _state[slot] == StateIdle && _velocity[slot].Length() > passiveThreshold;
			if (passive != _passive[slot])
			{
				_passive[slot] = passive;
				QueueEvent(slot, passive ? EventPassiveStarted : EventPassiveFinished);
			}
		}
		EndPhase(5, ref mark);
		return _eventCount == 0 ? Array.Empty<int>() : _events.AsSpan(0, _eventCount).ToArray();
	}

	private void EndPhase(int phase, ref long mark)
	{
		var now = Stopwatch.GetTimestamp();
		_phaseTicks[phase] += now - mark;
		mark = now;
	}

	/// <summary>The side-step of a stuck unit: across its direction, away from the previous path point.</summary>
	private Vector2 SideStep(int slot, Vector2 position, Vector2 desired)
	{
		var path = _path[slot];
		var cursor = _cursor[slot];
		var direction = (path[cursor] - position).Normalized();
		if (direction == Vector2.Zero)
		{
			return desired;
		}
		var side = new Vector2(direction.Y, -direction.X);
		if (cursor > 0)
		{
			var previous = path[cursor - 1];
			if (!((position + side).DistanceTo(previous) > (position - side).DistanceTo(previous)))
			{
				side = -side;
			}
		}
		return side * (float)_maxSpeed[slot];
	}

	/// <summary>Finishes an order at its goal, or handles a stuck unit: finish near the goal, skip a passed point, or side-step.</summary>
	private void UpdateOrder(int slot, Vector2 position, double speed, MovementBackend backend, int index,
		double arrivalTolerance, double arrivalRadius, int stuckWindow, double stuckSpeedFraction, int stuckSideTicks)
	{
		var path = _path[slot];
		var cursor = _cursor[slot];
		var onLast = cursor == path.Length - 1;
		var distance = (double)position.DistanceTo(path[^1]);
		if (onLast && distance <= arrivalTolerance)
		{
			Complete(slot);
		}
		else if (UpdateStuck(slot, (float)speed, stuckWindow, stuckSpeedFraction))
		{
			if (onLast && distance <= Math.Max(arrivalRadius, arrivalTolerance))
			{
				Complete(slot);
			}
			else if (!onLast && position.DistanceTo(path[cursor + 1]) < path[cursor].DistanceTo(path[cursor + 1]))
			{
				_cursor[slot]++;
			}
			else if (!backend.HasCrowdNeighbors(index))
			{
				_sideTicksLeft[slot] = stuckSideTicks;
			}
		}
	}

	private void Complete(int slot)
	{
		ClearOrder(slot);
		_velocity[slot] = Vector2.Zero;
		QueueEvent(slot, EventFinished);
	}

	private void ClearOrder(int slot)
	{
		SetState(slot, StateIdle);
		_path[slot] = Array.Empty<Vector2>();
		_cursor[slot] = -1;
		ResetStuck(slot);
	}

	private void SetState(int slot, byte state)
	{
		_pendingCount += (state == StatePending ? 1 : 0) - (_state[slot] == StatePending ? 1 : 0);
		_state[slot] = state;
	}

	private void QueueEvent(int slot, int code)
	{
		if (_events.Length < _eventCount + 2)
		{
			Array.Resize(ref _events, Math.Max(16, _events.Length * 2));
		}
		_events[_eventCount++] = slot;
		_events[_eventCount++] = code;
	}

	/// <summary>Clears the stuck window and side-step timer of a slot (order accepted or ended).</summary>
	private void ResetStuck(int slot)
	{
		_stuckHead[slot] = 0;
		_stuckCount[slot] = 0;
		_speedSum[slot] = 0.0;
		_expectedSum[slot] = 0.0;
		_sideTicksLeft[slot] = 0;
	}

	private bool UpdateStuck(int slot, float speed, int window, double fraction)
	{
		if (window <= 0)
		{
			return false;
		}
		var head = _stuckHead[slot];
		var count = _stuckCount[slot];
		var cap = _stuckCapacity[slot];
		// Add, then subtract, as in SmoothedFacing.
		_speedSum[slot] += speed;
		_expectedSum[slot] += _expectedSpeed[slot];
		if (count == cap)
		{
			_speedSum[slot] -= _speedRings[slot][head];
			_expectedSum[slot] -= _expectedRings[slot][head];
		}
		else
		{
			count++;
			_stuckCount[slot] = count;
		}
		_speedRings[slot][head] = speed;
		_expectedRings[slot][head] = _expectedSpeed[slot];
		_stuckHead[slot] = (head + 1) % cap;

		if (count < window || _expectedSum[slot] <= 0.000001 ||
			_speedSum[slot] >= _expectedSum[slot] * fraction)
		{
			return false;
		}
		ResetStuck(slot);
		return true;
	}

	private Vector2 SmoothedFacing(int slot, Vector2 velocity, double speed, double restSpeed, int window)
	{
		if (speed < restSpeed || speed <= 0.0)
		{
			return Vector2.Zero;
		}
		var direction = velocity / (float)speed;
		if (window <= 1)
		{
			return direction;
		}
		var head = _directionHead[slot];
		var count = _directionCount[slot];
		var cap = _directionCapacity[slot];
		// Add, then subtract: the sum keeps its rounding between ticks, so the order is part of the result.
		_directionSum[slot] += direction;
		if (count == cap)
		{
			_directionSum[slot] -= _directionRings[slot][head];
		}
		else
		{
			count++;
			_directionCount[slot] = count;
		}
		_directionRings[slot][head] = direction;
		_directionHead[slot] = (head + 1) % cap;

		if (count < window)
		{
			return direction;
		}
		var mean = _directionSum[slot] / window;
		return mean.Length() > 0.000001f ? mean.Normalized() : direction;
	}

	private Vector2 HostPosition(int slot, out float height)
	{
		if (_host3D[slot] is { } host)
		{
			var position = host.GlobalPosition;
			height = position.Y;
			return new Vector2(position.X, position.Z);
		}
		height = 0f;
		return _host2D[slot]!.GlobalPosition;
	}

	/// <summary>The SpatialAdapter rules: 3D keeps the height, pitch and roll; a zero facing keeps the rotation.</summary>
	private void ApplyTransform(int slot, Vector2 position, float height, Vector2 forward)
	{
		if (_host3D[slot] is { } host)
		{
			host.GlobalPosition = new Vector3(position.X, height, position.Y);
			if (!forward.IsZeroApprox())
			{
				var rotation = host.GlobalRotation;
				rotation.Y = Mathf.Atan2(-forward.X, -forward.Y);
				host.GlobalRotation = rotation;
			}
			return;
		}
		var flat = _host2D[slot]!;
		flat.GlobalPosition = position;
		if (!forward.IsZeroApprox())
		{
			flat.GlobalRotation = forward.Angle();
		}
	}

	private void ClampToWalkable(GodotObject walkability, int[] slots, ReadOnlySpan<Vector2> before,
		Span<Vector2> after, Span<Vector2> velocities, float delta)
	{
		var native = walkability as NavigationBackend;
		var is2D = (native?.get_dimension() ?? walkability.Call("get_dimension").AsInt32()) == 2;
		var count = 0;
		for (var i = 0; i < before.Length; i++)
		{
			if (after[i] != before[i] && (_host2D[slots[i]] != null) == is2D)
			{
				_clampIndices[count++] = i;
			}
		}
		if (count == 0)
		{
			return;
		}
		var moving = _clampIndices.AsSpan(0, count);
		if (native != null)
		{
			if (!native.BeginClamp())
			{
				return;
			}
			foreach (var i in moving)
			{
				SetClamped(i, native.ClampOnPlane(before[i], after[i], _heights[i]), before, after, velocities, delta);
			}
			return;
		}
		// A backend written in GDScript (C-07): one clamp_moves call with its dimension's packed arrays.
		if (is2D)
		{
			var froms = new Vector2[count];
			var tos = new Vector2[count];
			for (var k = 0; k < count; k++)
			{
				froms[k] = before[moving[k]];
				tos[k] = after[moving[k]];
			}
			var points = walkability.Call("clamp_moves", froms, tos).AsVector2Array();
			for (var k = 0; k < count && points.Length == count; k++)
			{
				SetClamped(moving[k], points[k], before, after, velocities, delta);
			}
		}
		else
		{
			var froms = new Vector3[count];
			var tos = new Vector3[count];
			for (var k = 0; k < count; k++)
			{
				var i = moving[k];
				froms[k] = new Vector3(before[i].X, _heights[i], before[i].Y);
				tos[k] = new Vector3(after[i].X, _heights[i], after[i].Y);
			}
			var points = walkability.Call("clamp_moves", froms, tos).AsVector3Array();
			for (var k = 0; k < count && points.Length == count; k++)
			{
				SetClamped(moving[k], new Vector2(points[k].X, points[k].Z), before, after, velocities, delta);
			}
		}
	}

	private static void SetClamped(int i, Vector2 point, ReadOnlySpan<Vector2> before, Span<Vector2> after,
		Span<Vector2> velocities, float delta)
	{
		if (point != after[i])
		{
			after[i] = point;
			velocities[i] = (point - before[i]) / delta;
		}
	}

	private void EnsureStageBuffers(int count)
	{
		if (_positions.Length >= count)
		{
			return;
		}
		var size = Math.Max(count, _positions.Length * 2);
		_positions = new Vector2[size];
		_velocities = new Vector2[size];
		_targets = new Vector2[size];
		_modes = new byte[size];
		_heights = new float[size];
		_desired = new Vector2[size];
		_newPositions = new Vector2[size];
		_newVelocities = new Vector2[size];
		_clampIndices = new int[size];
	}

	private void GrowTo(int capacity)
	{
		Array.Resize(ref _host3D, capacity);
		Array.Resize(ref _host2D, capacity);
		Array.Resize(ref _sequence, capacity);
		Array.Resize(ref _state, capacity);
		Array.Resize(ref _cursor, capacity);
		Array.Resize(ref _path, capacity);
		Array.Resize(ref _maxSpeed, capacity);
		Array.Resize(ref _velocity, capacity);
		Array.Resize(ref _facing, capacity);
		Array.Resize(ref _lastPosition, capacity);
		Array.Resize(ref _hasLastPosition, capacity);
		Array.Resize(ref _passive, capacity);
		Array.Resize(ref _speedSum, capacity);
		Array.Resize(ref _expectedSum, capacity);
		Array.Resize(ref _expectedSpeed, capacity);
		Array.Resize(ref _sideTicksLeft, capacity);
		Array.Resize(ref _speedRings, capacity);
		Array.Resize(ref _expectedRings, capacity);
		Array.Resize(ref _stuckHead, capacity);
		Array.Resize(ref _stuckCount, capacity);
		Array.Resize(ref _stuckCapacity, capacity);
		Array.Resize(ref _directionRings, capacity);
		Array.Resize(ref _directionSum, capacity);
		Array.Resize(ref _directionHead, capacity);
		Array.Resize(ref _directionCount, capacity);
		Array.Resize(ref _directionCapacity, capacity);
	}

	private void ResetSlot(int slot)
	{
		SetState(slot, StateIdle);
		_host3D[slot] = null;
		_host2D[slot] = null;
		_path[slot] = Array.Empty<Vector2>();
		_cursor[slot] = -1;
		_maxSpeed[slot] = 0.0;
		_velocity[slot] = Vector2.Zero;
		_facing[slot] = Vector2.Zero;
		_lastPosition[slot] = new Vector2(float.PositiveInfinity, float.PositiveInfinity);
		_hasLastPosition[slot] = false;
		_passive[slot] = false;
		_expectedSpeed[slot] = 0.0;
		ResetStuck(slot);
		_stuckCapacity[slot] = 0;
		_directionCapacity[slot] = 0;
	}

	private void EnsureRings(int slot, int stuckWindow, int facingWindow)
	{
		var stuckNeeded = Math.Max(1, stuckWindow);
		if (_stuckCapacity[slot] != stuckNeeded)
		{
			_speedRings[slot] = new float[stuckNeeded];
			_expectedRings[slot] = new double[stuckNeeded];
			_stuckCapacity[slot] = stuckNeeded;
			_stuckHead[slot] = 0;
			_stuckCount[slot] = 0;
			_speedSum[slot] = 0.0;
			_expectedSum[slot] = 0.0;
		}
		var facingNeeded = Math.Max(2, facingWindow);
		if (_directionCapacity[slot] != facingNeeded)
		{
			_directionRings[slot] = new Vector2[facingNeeded];
			_directionCapacity[slot] = facingNeeded;
			_directionHead[slot] = 0;
			_directionCount[slot] = 0;
			_directionSum[slot] = Vector2.Zero;
		}
	}
}
