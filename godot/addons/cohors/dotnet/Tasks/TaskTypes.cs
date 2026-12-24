namespace Cohors.Tasks;

using System;
using Cohors.Core;

/// <summary>
/// Stable identity of a task for its whole life and after it ends. Issued by <see cref="TaskScheduler"/> from
/// a counter starting at 1, so the same call sequence yields the same IDs. 0 is invalid.
/// </summary>
public readonly record struct TaskId(ulong Value)
{
	public static readonly TaskId Invalid = new(0);

	public bool IsValid => Value != 0;

	public override string ToString() => IsValid ? $"task:{Value}" : "task:invalid";
}

/// <summary>
/// Lifecycle states (see docs/tasks.md). <see cref="Completed"/>, <see cref="Failed"/> and
/// <see cref="Cancelled"/> are terminal: a task never leaves them.
/// </summary>
public enum TaskState
{
	/// <summary>Available for assignment; no owner.</summary>
	Pending,
	/// <summary>Claimed exclusively by one owner; the handler has not run yet.</summary>
	Assigned,
	/// <summary>The owner's handler runs once per tick.</summary>
	Running,
	/// <summary>Held back (explicit suspend, or interrupted with a resume policy): no owner, not schedulable until resumed.</summary>
	Suspended,
	Completed,
	Failed,
	Cancelled,
}

/// <summary>What happens to a task when something interrupts it (suspend, owner lost).</summary>
public enum InterruptPolicy
{
	/// <summary>Keep the task: it can be scheduled again (Pending) and its handler is told it resumed.</summary>
	Resume,
	/// <summary>Drop the work: the task is Cancelled.</summary>
	Discard,
}

/// <summary>
/// Work offered to the scheduler. <see cref="Kind"/> picks the handler; <see cref="Payload"/> is an opaque
/// game-owned value the framework never interprets (an entity ID, a handle, a packed cell...).
/// </summary>
public readonly record struct TaskRequest(
	string Kind,
	long Payload = 0,
	int Priority = 0,
	EntityId Subject = default,
	EntityId RequiredOwner = default,
	InterruptPolicy OnInterrupt = InterruptPolicy.Resume)
{
	/// <summary>Priority range accepted by the scheduler; higher runs first.</summary>
	public const int MaxPriority = 1_000_000;
}

/// <summary>What a handler reports for one tick.</summary>
public enum TaskOutcomeKind
{
	Running,
	Completed,
	Failed,
}

/// <summary>A handler's answer for one tick. Anything but these three factories is an invalid result.</summary>
public readonly record struct TaskOutcome(TaskOutcomeKind Kind, string Reason = "")
{
	public static readonly TaskOutcome Running = new(TaskOutcomeKind.Running);

	public static TaskOutcome Completed(string reason = "") => new(TaskOutcomeKind.Completed, reason);

	public static TaskOutcome Failed(string reason) => new(TaskOutcomeKind.Failed, reason);
}

/// <summary>
/// Read-only view a handler receives each call. It carries no scheduler or world reference: a handler reaches
/// movement, economy and the rest through capabilities it was constructed with.
/// </summary>
public readonly record struct TaskContext(
	TaskId Task,
	string Kind,
	long Payload,
	EntityId Subject,
	EntityId Owner,
	ulong Tick,
	double FixedDelta,
	int TicksRunning,
	bool Resumed);

/// <summary>Scheduling and lifecycle rules for one task kind. Implement this to add a task type.</summary>
public interface ITaskHandler
{
	/// <summary>Whether <paramref name="owner"/> may take the task. Must be a pure function of its inputs.</summary>
	bool IsEligible(EntityId owner, in TaskContext task) => true;

	/// <summary>Called once per simulation tick while the task is Running, including the first tick.</summary>
	TaskOutcome Update(in TaskContext task);

	/// <summary>The task left Running or Assigned without ending (suspend or owner loss). Retain state to resume.</summary>
	void OnInterrupted(in TaskContext task, string reason) { }

	/// <summary>The task ended (completed, failed or cancelled). Release anything held for it.</summary>
	void OnEnded(in TaskContext task, TaskState state, string reason) { }
}

/// <summary>Where a provider offers work during <see cref="ITaskProvider.Publish"/>.</summary>
public interface ITaskSink
{
	/// <summary>
	/// Offers a task. <paramref name="key"/> is stable per provider: while a task from the same provider and key
	/// is not finished, the offer is ignored, so a provider may re-offer every tick.
	/// </summary>
	void Offer(long key, in TaskRequest request);
}

/// <summary>Game code's extension point for exposing available work. Called at the start of every Step.</summary>
public interface ITaskProvider
{
	void Publish(ulong tick, ITaskSink sink);
}

/// <summary>Scheduler configuration as data.</summary>
public sealed record TaskPolicy
{
	public const int DefaultRetainedResults = 1024;

	/// <summary>How many finished tasks stay queryable through <see cref="TaskScheduler.TryGetResult"/>.</summary>
	public int RetainedResults { get; init; } = DefaultRetainedResults;

	public const int DefaultMaxEligibilityChecksPerStep = 10_000;

	/// <summary>
	/// Most <see cref="ITaskHandler.IsEligible"/> calls one Step makes (0 = unlimited). Pending tasks no free owner
	/// accepts would otherwise cost pending x free owners every tick. When the budget runs out the remaining tasks
	/// wait, and the next Step resumes at the first one it did not reach, so none starves; priority order holds
	/// within a pass, not across a budget cut.
	/// </summary>
	public int MaxEligibilityChecksPerStep { get; init; } = DefaultMaxEligibilityChecksPerStep;

	/// <summary>"" when valid, else the reason.</summary>
	public string Validate() =>
		RetainedResults < 0 ? "RetainedResults must not be negative"
		: MaxEligibilityChecksPerStep < 0 ? "MaxEligibilityChecksPerStep must not be negative" : "";
}

/// <summary>Kinds of lifecycle event. Every kind except <see cref="Rejected"/> is a state transition.</summary>
public enum TaskEventKind
{
	/// <summary>Task created, now Pending.</summary>
	Created,
	Assigned,
	/// <summary>First tick of a run: Assigned -> Running.</summary>
	Started,
	/// <summary>Running/Assigned -> Suspended.</summary>
	Suspended,
	/// <summary>Running/Assigned -> Pending: the owner released the claim (owner lost, unassigned).</summary>
	Unassigned,
	/// <summary>Suspended -> Pending.</summary>
	Resumed,
	Completed,
	Failed,
	Cancelled,
	/// <summary>A request was refused; the task state did not change.</summary>
	Rejected,
}

/// <summary>
/// One lifecycle event, delivered synchronously and in order. <see cref="Sequence"/> counts events from 1.
/// <see cref="Reason"/> is a short machine-friendly string (see docs/tasks.md for the built-in ones).
/// </summary>
public readonly record struct TaskEvent(
	ulong Sequence,
	TaskEventKind Kind,
	TaskId Task,
	string TaskKind,
	EntityId Owner,
	EntityId Subject,
	TaskState State,
	ulong Tick,
	string Reason);

/// <summary>Where a scheduler sends lifecycle events.</summary>
public delegate void TaskEventSink(in TaskEvent taskEvent);

/// <summary>Terminal record kept for <see cref="TaskScheduler.TryGetResult"/>.</summary>
public readonly record struct TaskResult(
	TaskId Task, string TaskKind, TaskState State, EntityId Owner, ulong Tick, string Reason);

/// <summary>Snapshot of a live task for <see cref="TaskScheduler.TryGetTask"/>.</summary>
public readonly record struct TaskInfo(
	TaskId Task, string TaskKind, TaskState State, EntityId Owner, int Priority, long Payload, EntityId Subject);

/// <summary>The lifecycle table, public so games and tests can check a transition without a scheduler.</summary>
public static class TaskLifecycle
{
	public static bool IsTerminal(TaskState state) =>
		state is TaskState.Completed or TaskState.Failed or TaskState.Cancelled;

	public static bool CanTransition(TaskState from, TaskState to) => from switch
	{
		TaskState.Pending => to is TaskState.Assigned or TaskState.Suspended or TaskState.Failed
			or TaskState.Cancelled,
		TaskState.Assigned => to is TaskState.Running or TaskState.Pending or TaskState.Suspended
			or TaskState.Failed or TaskState.Cancelled,
		TaskState.Running => to is TaskState.Completed or TaskState.Failed or TaskState.Cancelled
			or TaskState.Suspended or TaskState.Pending,
		TaskState.Suspended => to is TaskState.Pending or TaskState.Failed or TaskState.Cancelled,
		_ => false,
	};
}
