#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
using System;
using System.Collections.Generic;
using Godot;
using Cohors.Core;

namespace Cohors.Tasks;

/// <summary>
/// GDScript-facing handle on one <see cref="TaskScheduler"/> (C-23, M8-01). GDScript supplies task kinds as
/// handler objects and work as provider objects; the scheduler state, ordering and lifecycle stay in C#.
/// Entity and task IDs cross as packed <c>int</c>s. <see cref="step"/> is the only thing that advances state:
/// call it once per simulation tick (never from <c>_process</c>). See docs/tasks.md for the handler contract.
/// <para>
/// Handler object methods (all optional except <c>update</c>): <c>is_eligible(owner, task, payload, subject) -> bool</c>,
/// <c>update(task, owner, payload, tick, ticks_running, resumed)</c> returning <c>0</c>/<c>null</c> (running),
/// <c>1</c>/<c>true</c> (completed), <c>2</c> (failed) or a <c>String</c> (failed with that reason),
/// <c>on_interrupted(task, owner, reason)</c>, <c>on_ended(task, owner, state, reason)</c>.
/// Provider object method: <c>publish(tick) -> Array</c> of <c>{key, kind, payload, priority, subject, required_owner, discard_on_interrupt}</c>.
/// </para>
/// </summary>
[GlobalClass]
public partial class TaskSchedulerModel : RefCounted
{
	[Signal] public delegate void task_eventEventHandler(
		long sequence, string kind, long task, string task_kind, long owner, long subject, string state, long tick, string reason);

	private readonly TaskScheduler _scheduler;
	private readonly Dictionary<GodotObject, ProviderAdapter> _providers = new();

	public TaskSchedulerModel()
	{
		_scheduler = new TaskScheduler(OnEvent);
	}

	/// <summary>Registers the handler object for a task kind. False for an empty or duplicate kind, or an invalid object.</summary>
	public bool register_handler(string kind, GodotObject handler)
	{
		if (handler == null || !GodotObject.IsInstanceValid(handler) || !handler.HasMethod("update"))
		{
			GD.PushWarning("TaskSchedulerModel: handler must be a valid object with an update() method.");
			return false;
		}
		return _scheduler.RegisterHandler(kind, new ScriptHandler(handler));
	}

	public void add_provider(GodotObject provider)
	{
		if (provider == null || !provider.HasMethod("publish") || _providers.ContainsKey(provider))
		{
			GD.PushWarning("TaskSchedulerModel: provider must be a new object with a publish(tick) method.");
			return;
		}
		var adapter = new ProviderAdapter(provider);
		_providers.Add(provider, adapter);
		_scheduler.AddProvider(adapter);
	}

	public void remove_provider(GodotObject provider)
	{
		if (provider != null && _providers.Remove(provider, out var adapter)) { _scheduler.RemoveProvider(adapter); }
	}

	public void add_owner(long owner) => _scheduler.AddOwner(EntityId.FromGodot(owner));

	public void remove_owner(long owner) => _scheduler.RemoveOwner(EntityId.FromGodot(owner));

	/// <summary>Batched registration: one call for many workers.</summary>
	public void add_owners(long[] owners) { foreach (var o in owners) { add_owner(o); } }

	public void remove_owners(long[] owners) { foreach (var o in owners) { remove_owner(o); } }

	/// <summary>
	/// Stages a task and returns its ID (0 is never valid). Pass -1 for no subject / no required owner. Godot does not
	/// forward default arguments from GDScript, so every argument is required.
	/// </summary>
	public long submit(string kind, long payload, int priority, long subject, long required_owner,
		bool discard_on_interrupt) =>
		unchecked((long)_scheduler.Submit(new TaskRequest(kind, payload, priority, EntityId.FromGodot(subject),
			EntityId.FromGodot(required_owner),
			discard_on_interrupt ? InterruptPolicy.Discard : InterruptPolicy.Resume)).Value);

	public void cancel(long task, string reason) => _scheduler.Cancel(Id(task), reason);

	public void suspend(long task, string reason) => _scheduler.Suspend(Id(task), reason);

	public void interrupt(long task, string reason) => _scheduler.Interrupt(Id(task), reason);

	public void resume(long task) => _scheduler.Resume(Id(task));

	public void assign(long task, long owner) => _scheduler.Assign(Id(task), EntityId.FromGodot(owner));

	/// <summary>Advances one fixed simulation step. <paramref name="fixed_delta"/> is the tick length, not a frame delta.</summary>
	public void step(long tick, double fixed_delta) => _scheduler.Step(unchecked((ulong)tick), fixed_delta);

	/// <summary>"pending", "assigned", "running", "suspended", "completed", "failed", "cancelled", or "" when unknown.</summary>
	public string get_state(long task) => _scheduler.StateOf(Id(task)) is { } s ? s.ToString().ToLowerInvariant() : "";

	/// <summary>The task the owner holds, or 0.</summary>
	public long active_task_of(long owner) => unchecked((long)_scheduler.ActiveTaskOf(EntityId.FromGodot(owner)).Value);

	/// <summary>Terminal record <c>{task, kind, state, owner, tick, reason}</c>, empty while unfinished or evicted.</summary>
	public Godot.Collections.Dictionary get_result(long task)
	{
		var d = new Godot.Collections.Dictionary();
		if (_scheduler.TryGetResult(Id(task), out var r))
		{
			d["task"] = task;
			d["kind"] = r.TaskKind;
			d["state"] = r.State.ToString().ToLowerInvariant();
			d["owner"] = r.Owner.ToGodot();
			d["tick"] = unchecked((long)r.Tick);
			d["reason"] = r.Reason;
		}
		return d;
	}

	public int get_live_count() => _scheduler.LiveCount;

	private static TaskId Id(long task) => new(unchecked((ulong)task));

	private void OnEvent(in TaskEvent e) =>
		EmitSignal(SignalName.task_event, unchecked((long)e.Sequence), e.Kind.ToString().ToLowerInvariant(),
			unchecked((long)e.Task.Value), e.TaskKind, e.Owner.ToGodot(), e.Subject.ToGodot(),
			e.State.ToString().ToLowerInvariant(), unchecked((long)e.Tick), e.Reason);

	private sealed class ScriptHandler : ITaskHandler
	{
		private readonly GodotObject _target;

		public ScriptHandler(GodotObject target) => _target = target;

		public bool IsEligible(EntityId owner, in TaskContext task)
		{
			if (!_target.HasMethod("is_eligible")) { return true; }
			return _target.Call("is_eligible", owner.ToGodot(), Raw(task.Task), task.Payload, task.Subject.ToGodot()).AsBool();
		}

		public TaskOutcome Update(in TaskContext task)
		{
			var result = _target.Call("update", Raw(task.Task), task.Owner.ToGodot(), task.Payload,
				unchecked((long)task.Tick), task.TicksRunning, task.Resumed);
			switch (result.VariantType)
			{
				case Variant.Type.Nil: return TaskOutcome.Running;
				case Variant.Type.Bool: return result.AsBool() ? TaskOutcome.Completed() : TaskOutcome.Running;
				case Variant.Type.String: return TaskOutcome.Failed(result.AsString());
				case Variant.Type.Int:
					return result.AsInt64() switch
					{
						0 => TaskOutcome.Running,
						1 => TaskOutcome.Completed(),
						2 => TaskOutcome.Failed("failed"),
						_ => new TaskOutcome((TaskOutcomeKind)(-1)), // scheduler fails the task: invalid_handler_result
					};
				default: return new TaskOutcome((TaskOutcomeKind)(-1));
			}
		}

		public void OnInterrupted(in TaskContext task, string reason)
		{
			if (_target.HasMethod("on_interrupted")) { _target.Call("on_interrupted", Raw(task.Task), task.Owner.ToGodot(), reason); }
		}

		public void OnEnded(in TaskContext task, TaskState state, string reason)
		{
			if (_target.HasMethod("on_ended"))
			{
				_target.Call("on_ended", Raw(task.Task), task.Owner.ToGodot(), state.ToString().ToLowerInvariant(), reason);
			}
		}

		private static long Raw(TaskId id) => unchecked((long)id.Value);
	}

	private sealed class ProviderAdapter : ITaskProvider
	{
		private readonly GodotObject _target;

		public ProviderAdapter(GodotObject target) => _target = target;

		public void Publish(ulong tick, ITaskSink sink)
		{
			var offered = _target.Call("publish", unchecked((long)tick)).AsGodotArray();
			foreach (var item in offered)
			{
				var d = item.AsGodotDictionary();
				var request = new TaskRequest(
					Str(d, "kind", ""), Num(d, "payload", 0), (int)Num(d, "priority", 0),
					EntityId.FromGodot(Num(d, "subject", -1)), EntityId.FromGodot(Num(d, "required_owner", -1)),
					d.TryGetValue("discard_on_interrupt", out var disc) && disc.AsBool()
						? InterruptPolicy.Discard : InterruptPolicy.Resume);
				sink.Offer(Num(d, "key", 0), request);
			}
		}

		private static long Num(Godot.Collections.Dictionary d, string key, long fallback) =>
			d.TryGetValue(key, out var v) ? v.AsInt64() : fallback;

		private static string Str(Godot.Collections.Dictionary d, string key, string fallback) =>
			d.TryGetValue(key, out var v) ? v.AsString() : fallback;
	}
}
