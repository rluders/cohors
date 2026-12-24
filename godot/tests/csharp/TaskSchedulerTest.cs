namespace Cohors.Tests;

using System;
using System.Collections.Generic;
using GdUnit4;
using Cohors.Core;
using Cohors.Tasks;
using static GdUnit4.Assertions;

/// <summary>M8-01: task lifecycle and exclusive scheduling (C-19).</summary>
[TestSuite]
public class TaskSchedulerTest
{
	private const double Dt = 1.0 / 30.0;
	private static readonly EntityId A = new(1, 1);
	private static readonly EntityId B = new(2, 1);
	private static readonly EntityId C = new(3, 1);

	/// <summary>Test task: runs for <c>payload</c> ticks, then completes. Only owners in <see cref="Allowed"/> may take it.</summary>
	private sealed class CountdownHandler : ITaskHandler
	{
		public HashSet<EntityId>? Allowed;
		public readonly List<string> Calls = new();
		public int FailAtTick = -1;
		public bool Throw;
		public TaskOutcome? Forced;

		public bool IsEligible(EntityId owner, in TaskContext task) => Allowed == null || Allowed.Contains(owner);

		public TaskOutcome Update(in TaskContext task)
		{
			Calls.Add($"update:{task.Tick}:{task.TicksRunning}:{task.Resumed}");
			if (Throw) { throw new InvalidOperationException("boom"); }
			if (Forced.HasValue) { return Forced.Value; }
			if (task.TicksRunning == FailAtTick) { return TaskOutcome.Failed("blocked"); }
			return task.TicksRunning + 1 >= task.Payload ? TaskOutcome.Completed() : TaskOutcome.Running;
		}

		public void OnInterrupted(in TaskContext task, string reason) => Calls.Add("interrupted:" + reason);

		public void OnEnded(in TaskContext task, TaskState state, string reason) => Calls.Add($"ended:{state}:{reason}");
	}

	private sealed class Fixture
	{
		public readonly List<TaskEvent> Events = new();
		public readonly CountdownHandler Handler = new();
		public readonly TaskScheduler Scheduler;
		public ulong Tick;

		public Fixture(Func<EntityId, bool>? alive = null, TaskPolicy? policy = null)
		{
			Scheduler = new TaskScheduler((in TaskEvent e) => Events.Add(e), alive, policy);
			Scheduler.RegisterHandler("count", Handler);
		}

		public void Step(int n = 1)
		{
			for (var i = 0; i < n; i++) { Scheduler.Step(++Tick, Dt); }
		}

		public TaskId Submit(long ticks, int priority = 0, EntityId subject = default, EntityId required = default,
			InterruptPolicy policy = InterruptPolicy.Resume) =>
			Scheduler.Submit(new TaskRequest("count", ticks, priority, subject, required, policy));

		public string Log()
		{
			var parts = new List<string>();
			foreach (var e in Events) { parts.Add($"{e.Sequence}:{e.Kind}:{e.Task.Value}:{e.Owner}:{e.Tick}:{e.Reason}"); }
			return string.Join("|", parts);
		}

		public int Count(TaskEventKind kind)
		{
			var n = 0;
			foreach (var e in Events) { if (e.Kind == kind) { n++; } }
			return n;
		}
	}

	// ---- lifecycle -----------------------------------------------------------------------------------

	[TestCase]
	public void LifecycleTableRejectsTransitionsOutOfTerminalStates()
	{
		foreach (var terminal in new[] { TaskState.Completed, TaskState.Failed, TaskState.Cancelled })
		{
			foreach (TaskState to in Enum.GetValues(typeof(TaskState)))
			{
				AssertThat(TaskLifecycle.CanTransition(terminal, to)).IsFalse();
			}
		}
		AssertThat(TaskLifecycle.CanTransition(TaskState.Pending, TaskState.Running)).IsFalse();
		AssertThat(TaskLifecycle.CanTransition(TaskState.Pending, TaskState.Completed)).IsFalse();
		AssertThat(TaskLifecycle.CanTransition(TaskState.Suspended, TaskState.Running)).IsFalse();
		AssertThat(TaskLifecycle.CanTransition(TaskState.Assigned, TaskState.Running)).IsTrue();
	}

	[TestCase]
	public void CustomTaskRunsFromSubmitToCompletionOverTicks()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(A);
		var id = f.Submit(3);
		AssertThat(f.Scheduler.StateOf(id)).IsNull(); // staged, not applied yet
		f.Step();
		AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Running);
		AssertThat(f.Scheduler.ActiveTaskOf(A)).IsEqual(id);
		f.Step(2);
		AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Completed);
		AssertThat(f.Scheduler.TryGetResult(id, out var result)).IsTrue();
		AssertThat(result.State).IsEqual(TaskState.Completed);
		AssertThat(result.Owner).IsEqual(A);
		AssertThat(f.Scheduler.ActiveTaskOf(A)).IsEqual(TaskId.Invalid);
		var kinds = new List<TaskEventKind>();
		foreach (var e in f.Events) { kinds.Add(e.Kind); }
		AssertThat(kinds).ContainsExactly(
			TaskEventKind.Created, TaskEventKind.Assigned, TaskEventKind.Started, TaskEventKind.Completed);
		AssertThat(f.Handler.Calls).ContainsExactly(
			"update:1:0:False", "update:2:1:False", "update:3:2:False", "ended:Completed:completed");
	}

	[TestCase]
	public void TaskProgressUsesTicksNotTheFixedDelta()
	{
		var a = new Fixture();
		a.Scheduler.AddOwner(A);
		a.Submit(5);
		var b = new Fixture();
		b.Scheduler.AddOwner(A);
		b.Submit(5);
		a.Step(5);
		for (var i = 0; i < 5; i++) { b.Scheduler.Step(++b.Tick, 10.0); } // a huge delta must not shorten the task
		AssertThat(a.Log()).IsEqual(b.Log());
	}

	[TestCase]
	public void HandlerFailureIsTerminalAndCarriesReason()
	{
		var f = new Fixture();
		f.Handler.FailAtTick = 1;
		f.Scheduler.AddOwner(A);
		var id = f.Submit(10);
		f.Step(3);
		AssertThat(f.Scheduler.TryGetResult(id, out var r)).IsTrue();
		AssertThat(r.State).IsEqual(TaskState.Failed);
		AssertThat(r.Reason).IsEqual("blocked");
		AssertThat(f.Count(TaskEventKind.Failed)).IsEqual(1);
		AssertThat(f.Scheduler.ActiveTaskOf(A)).IsEqual(TaskId.Invalid);
	}

	[TestCase]
	public void InvalidHandlerResultAndExceptionFailTheTask()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(A);
		f.Handler.Forced = new TaskOutcome((TaskOutcomeKind)99);
		var bad = f.Submit(1);
		f.Step();
		f.Scheduler.TryGetResult(bad, out var r1);
		AssertThat(r1.State).IsEqual(TaskState.Failed);
		AssertThat(r1.Reason).IsEqual("invalid_handler_result");

		f.Handler.Forced = null;
		f.Handler.Throw = true;
		var thrown = f.Submit(1);
		f.Step();
		f.Scheduler.TryGetResult(thrown, out var r2);
		AssertThat(r2.State).IsEqual(TaskState.Failed);
		AssertThat(r2.Reason.StartsWith("handler_exception")).IsTrue();
	}

	[TestCase]
	public void UnknownKindAndBadPriorityFailAtCreation()
	{
		var f = new Fixture();
		var unknown = f.Scheduler.Submit(new TaskRequest("nope"));
		var bad = f.Scheduler.Submit(new TaskRequest("count", 1, int.MaxValue));
		f.Step();
		f.Scheduler.TryGetResult(unknown, out var r1);
		f.Scheduler.TryGetResult(bad, out var r2);
		AssertThat(r1.Reason).IsEqual("unknown_kind");
		AssertThat(r2.Reason).IsEqual("invalid_priority");
		AssertThat(r1.State).IsEqual(TaskState.Failed);
	}

	// ---- cancel, suspend, interrupt ------------------------------------------------------------------

	[TestCase]
	public void CancelRunningTaskIsTerminalAndFreesTheOwner()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(A);
		var id = f.Submit(100);
		var next = f.Submit(1);
		f.Step(2);
		f.Scheduler.Cancel(id, "player_cancel");
		f.Step();
		f.Scheduler.TryGetResult(id, out var r);
		AssertThat(r.State).IsEqual(TaskState.Cancelled);
		AssertThat(r.Reason).IsEqual("player_cancel");
		AssertThat(f.Handler.Calls).Contains("interrupted:player_cancel", "ended:Cancelled:player_cancel");
		AssertThat(f.Scheduler.StateOf(next)).IsEqual(TaskState.Completed); // owner picked the next task up in the same tick
		f.Scheduler.Cancel(id);
		f.Step();
		var last = f.Events[^1];
		AssertThat(last.Kind).IsEqual(TaskEventKind.Rejected);
		AssertThat(last.Reason).IsEqual("already_terminal");
		AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Cancelled);
	}

	[TestCase]
	public void SuspendKeepsTheTaskAndResumeSchedulesItAgain()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(A);
		var id = f.Submit(3);
		f.Step(2);
		f.Scheduler.Suspend(id, "urgent");
		f.Step(2);
		AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Suspended);
		AssertThat(f.Scheduler.ActiveTaskOf(A)).IsEqual(TaskId.Invalid);
		f.Scheduler.Resume(id);
		f.Step(); // resume -> pending -> assigned -> running, one update
		AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Completed);
		AssertThat(f.Handler.Calls).Contains("interrupted:urgent");
		AssertThat(f.Handler.Calls).Contains("update:5:2:True"); // continues from tick 2, flagged resumed
	}

	[TestCase]
	public void InterruptFollowsThePolicyOfTheTask()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(A);
		f.Scheduler.AddOwner(B);
		var keep = f.Submit(50, policy: InterruptPolicy.Resume);
		var drop = f.Submit(50, policy: InterruptPolicy.Discard);
		f.Step(2);
		f.Scheduler.Interrupt(keep, "enemy");
		f.Scheduler.Interrupt(drop, "enemy");
		f.Step();
		AssertThat(f.Scheduler.StateOf(keep)).IsEqual(TaskState.Suspended);
		AssertThat(f.Scheduler.StateOf(drop)).IsEqual(TaskState.Cancelled);
	}

	[TestCase]
	public void ResumeRejectedWhenNotSuspended()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(A);
		var id = f.Submit(10);
		f.Step();
		f.Scheduler.Resume(id);
		f.Step();
		AssertThat(f.Events[^1].Kind).IsEqual(TaskEventKind.Rejected);
		AssertThat(f.Events[^1].Reason).IsEqual("not_suspended");
		AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Running);
	}

	// ---- assignment: eligibility, priority, exclusivity ----------------------------------------------

	[TestCase]
	public void EligibilityDecidesWhoMayTakeTheTask()
	{
		var f = new Fixture();
		f.Handler.Allowed = new HashSet<EntityId> { B };
		f.Scheduler.AddOwner(A);
		f.Scheduler.AddOwner(B);
		var id = f.Submit(5);
		f.Step();
		AssertThat(f.Scheduler.ActiveTaskOf(B)).IsEqual(id);
		AssertThat(f.Scheduler.ActiveTaskOf(A)).IsEqual(TaskId.Invalid);

		var g = new Fixture();
		g.Handler.Allowed = new HashSet<EntityId>();
		g.Scheduler.AddOwner(A);
		var stuck = g.Submit(5);
		g.Step(3);
		AssertThat(g.Scheduler.StateOf(stuck)).IsEqual(TaskState.Pending);
	}

	[TestCase]
	public void RequiredOwnerRestrictsTheClaim()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(A);
		f.Scheduler.AddOwner(B);
		var id = f.Submit(5, required: B);
		f.Step();
		AssertThat(f.Scheduler.ActiveTaskOf(B)).IsEqual(id);
	}

	[TestCase]
	public void HigherPriorityIsAssignedFirstThenCreationOrder()
	{
		var f = new Fixture();
		var low = f.Submit(10, 1);
		var highA = f.Submit(10, 9);
		var highB = f.Submit(10, 9);
		f.Scheduler.AddOwner(A);
		f.Scheduler.AddOwner(B);
		f.Step();
		AssertThat(f.Scheduler.ActiveTaskOf(A)).IsEqual(highA);
		AssertThat(f.Scheduler.ActiveTaskOf(B)).IsEqual(highB);
		AssertThat(f.Scheduler.StateOf(low)).IsEqual(TaskState.Pending);
	}

	[TestCase]
	public void CreationOrderBreaksPriorityTiesBeforeSubject()
	{
		// Same priority, same provider (none), distinct creation order: creation order wins over Subject.
		var f = new Fixture();
		var first = f.Submit(10, 0, C);
		var second = f.Submit(10, 0, A);
		f.Scheduler.AddOwner(B);
		f.Step();
		AssertThat(f.Scheduler.ActiveTaskOf(B)).IsEqual(first);
		AssertThat(f.Scheduler.StateOf(second)).IsEqual(TaskState.Pending);
	}

	[TestCase]
	public void CompetingOwnersNeverShareAnExclusiveTask()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(C);
		f.Scheduler.AddOwner(A);
		f.Scheduler.AddOwner(B);
		var id = f.Submit(4);
		f.Step();
		var holders = 0;
		foreach (var o in new[] { A, B, C }) { if (f.Scheduler.ActiveTaskOf(o) == id) { holders++; } }
		AssertThat(holders).IsEqual(1);
		AssertThat(f.Scheduler.ActiveTaskOf(A)).IsEqual(id); // lowest packed EntityId wins the claim
		AssertThat(f.Count(TaskEventKind.Assigned)).IsEqual(1);
	}

	[TestCase]
	public void ManyWorkersSplitManyTasksWithoutOverlap()
	{
		var f = new Fixture();
		var owners = new List<EntityId>();
		for (uint i = 1; i <= 8; i++) { owners.Add(new EntityId(i, 1)); f.Scheduler.AddOwner(owners[^1]); }
		var ids = new List<TaskId>();
		for (var i = 0; i < 20; i++) { ids.Add(f.Submit(3)); }
		for (var t = 0; t < 12; t++)
		{
			f.Step();
			var active = new HashSet<TaskId>();
			foreach (var o in owners)
			{
				var task = f.Scheduler.ActiveTaskOf(o);
				if (task.IsValid) { AssertThat(active.Add(task)).IsTrue(); }
			}
		}
		foreach (var id in ids) { AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Completed); }
		AssertThat(f.Count(TaskEventKind.Assigned)).IsEqual(20);
	}

	[TestCase]
	public void ExplicitAssignRespectsEligibilityAndBusyOwners()
	{
		var f = new Fixture();
		f.Handler.Allowed = new HashSet<EntityId> { A };
		f.Scheduler.AddOwner(A);
		f.Scheduler.AddOwner(B);
		var id = f.Submit(50);
		f.Step(); // A takes it by the normal rules
		var other = f.Submit(50);
		f.Scheduler.Assign(other, B);
		f.Step();
		AssertThat(f.Events[^1].Reason).IsEqual("not_eligible");
		f.Scheduler.Assign(other, A);
		f.Step();
		AssertThat(f.Events[^1].Reason).IsEqual("owner_busy");
		f.Scheduler.Assign(id, A);
		f.Step();
		AssertThat(f.Events[^1].Reason).IsEqual("not_pending");
		f.Scheduler.Assign(other, C);
		f.Step();
		AssertThat(f.Events[^1].Reason).IsEqual("unknown_owner");
	}

	// ---- owners, providers ---------------------------------------------------------------------------

	[TestCase]
	public void OwnerLossReturnsResumableWorkToPending()
	{
		var alive = new HashSet<EntityId> { A, B };
		var f = new Fixture(e => alive.Contains(e));
		f.Scheduler.AddOwner(A);
		var id = f.Submit(6);
		f.Step(2);
		alive.Remove(A);
		f.Step();
		AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Pending);
		AssertThat(f.Scheduler.HasOwner(A)).IsFalse();
		AssertThat(f.Handler.Calls).Contains("interrupted:owner_lost");
		f.Scheduler.AddOwner(B);
		f.Step();
		AssertThat(f.Scheduler.ActiveTaskOf(B)).IsEqual(id);
		AssertThat(f.Handler.Calls).Contains("update:4:2:True");
		AssertThat(f.Count(TaskEventKind.Unassigned)).IsEqual(1);
	}

	[TestCase]
	public void OwnerLossCancelsDiscardableWork()
	{
		var alive = new HashSet<EntityId> { A };
		var f = new Fixture(e => alive.Contains(e));
		f.Scheduler.AddOwner(A);
		var id = f.Submit(6, policy: InterruptPolicy.Discard);
		f.Step();
		alive.Clear();
		f.Step();
		f.Scheduler.TryGetResult(id, out var r);
		AssertThat(r.State).IsEqual(TaskState.Cancelled);
		AssertThat(r.Reason).IsEqual("owner_lost");
	}

	[TestCase]
	public void RemovedOwnerReleasesItsTask()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(A);
		var id = f.Submit(6);
		f.Step();
		f.Scheduler.RemoveOwner(A);
		f.Step();
		AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Pending);
		AssertThat(f.Events[^1].Reason).IsEqual("owner_unregistered");
	}

	private sealed class OneShotProvider : ITaskProvider
	{
		public int Offers;
		public readonly List<(long Key, TaskRequest Request)> Work = new();

		public void Publish(ulong tick, ITaskSink sink)
		{
			foreach (var (key, request) in Work) { sink.Offer(key, request); Offers++; }
		}
	}

	[TestCase]
	public void ProviderCanReofferEveryTickWithoutDuplicates()
	{
		var f = new Fixture();
		var p = new OneShotProvider();
		p.Work.Add((7, new TaskRequest("count", 2)));
		f.Scheduler.AddProvider(p);
		f.Scheduler.AddOwner(A);
		f.Step();
		AssertThat(f.Scheduler.LiveCount).IsEqual(1);
		f.Step(3); // task completed at tick 2; the key is free again at tick 3 and the offer creates task #2
		AssertThat(f.Count(TaskEventKind.Created)).IsEqual(2);
		AssertThat(f.Count(TaskEventKind.Completed)).IsEqual(2);
	}

	[TestCase]
	public void ProviderOrderBreaksPriorityTiesAndRemovalCancelsItsWork()
	{
		var f = new Fixture();
		var p1 = new OneShotProvider();
		var p2 = new OneShotProvider();
		p1.Work.Add((1, new TaskRequest("count", 50)));
		p2.Work.Add((1, new TaskRequest("count", 50)));
		f.Scheduler.AddProvider(p1);
		f.Scheduler.AddProvider(p2);
		f.Scheduler.AddOwner(A);
		f.Step();
		var held = f.Scheduler.ActiveTaskOf(A);
		f.Scheduler.TryGetTask(held, out var info);
		AssertThat(info.State).IsEqual(TaskState.Running);
		AssertThat(f.Events[0].Task).IsEqual(held); // first registered provider published, and won, first
		f.Scheduler.RemoveProvider(p1);
		f.Step();
		f.Scheduler.TryGetResult(held, out var res);
		AssertThat(res.State).IsEqual(TaskState.Cancelled);
		AssertThat(res.Reason).IsEqual("provider_removed");
		AssertThat(f.Scheduler.ActiveTaskOf(A)).IsNotEqual(held); // owner moved on to the other provider's task
	}

	private sealed class ThrowingProvider : ITaskProvider
	{
		public void Publish(ulong tick, ITaskSink sink) => throw new InvalidOperationException("freed");
	}

	[TestCase]
	public void ProviderOfferingAnInvalidKindFailsOnceAndKeepsEarlierResults()
	{
		var f = new Fixture();
		f.Scheduler.AddOwner(A);
		var real = f.Submit(1);
		f.Step(2);
		AssertThat(f.Scheduler.TryGetResult(real, out _)).IsTrue();
		var p = new OneShotProvider();
		p.Work.Add((1, new TaskRequest("nope")));
		f.Scheduler.AddProvider(p);
		f.Step(10);
		AssertThat(f.Count(TaskEventKind.Failed)).IsEqual(1);
		AssertThat(f.Count(TaskEventKind.Created)).IsEqual(2);
		AssertThat(f.Scheduler.TryGetResult(real, out _)).IsTrue();
		// Once the provider stops offering it and offers it again, it is judged again.
		p.Work.Clear();
		f.Step(2);
		p.Work.Add((1, new TaskRequest("nope")));
		f.Step();
		AssertThat(f.Count(TaskEventKind.Failed)).IsEqual(2);
	}

	[TestCase]
	public void ThrowingProviderDoesNotStopTheTick()
	{
		var f = new Fixture();
		f.Scheduler.AddProvider(new ThrowingProvider());
		f.Scheduler.AddOwner(A);
		var id = f.Submit(2);
		f.Step(3);
		AssertThat(f.Scheduler.StateOf(id)).IsEqual(TaskState.Completed);
		AssertThat(f.Count(TaskEventKind.Rejected)).IsEqual(3);
		AssertThat(f.Events[1].Reason.StartsWith("provider_exception")).IsTrue();
	}

	private sealed class CountingHandler : ITaskHandler
	{
		public int Checks;
		public EntityId Only;

		public bool IsEligible(EntityId owner, in TaskContext task) { Checks++; return owner == Only; }

		public TaskOutcome Update(in TaskContext task) => TaskOutcome.Completed();
	}

	[TestCase]
	public void EligibilityChecksPerStepAreBoundedAndNoTaskStarves()
	{
		var handler = new CountingHandler { Only = new EntityId(9, 1) };
		var s = new TaskScheduler(null, null, new TaskPolicy { MaxEligibilityChecksPerStep = 20 });
		s.RegisterHandler("c", handler);
		for (uint i = 1; i <= 5; i++) { s.AddOwner(new EntityId(i, 1)); }
		s.AddOwner(handler.Only);
		for (var i = 0; i < 40; i++) { s.Submit(new TaskRequest("c", 0, 1)); } // each scans five ineligible owners before the sixth takes it
		s.Step(1, Dt);
		AssertThat(handler.Checks).IsLessEqual(20);
		for (ulong t = 2; t < 80 && s.LiveCount > 0; t++)
		{
			handler.Checks = 0;
			s.Step(t, Dt);
			AssertThat(handler.Checks).IsLessEqual(20);
		}
		AssertThat(s.LiveCount).IsEqual(0);
	}

	[TestCase]
	public void IneligibleTasksBehindTheBudgetDoNotBlockEligibleOnes()
	{
		var handler = new CountingHandler { Only = new EntityId(9, 1) };
		var s = new TaskScheduler(null, null, new TaskPolicy { MaxEligibilityChecksPerStep = 6 });
		s.RegisterHandler("c", handler);
		s.AddOwner(new EntityId(1, 1));
		s.AddOwner(new EntityId(2, 1));
		for (var i = 0; i < 10; i++) { s.Submit(new TaskRequest("c", 0, 5)); } // nobody eligible, higher priority
		s.AddOwner(handler.Only);
		var ok = s.Submit(new TaskRequest("c", 0, 0, RequiredOwner: handler.Only));
		for (ulong t = 1; t <= 12; t++) { s.Step(t, Dt); }
		AssertThat(s.StateOf(ok)).IsNotEqual(TaskState.Pending);
	}

	private sealed class PickyHandler : ITaskHandler
	{
		public readonly HashSet<EntityId> Never = new();
		public readonly Dictionary<long, EntityId> Only = new();

		public bool IsEligible(EntityId owner, in TaskContext task) =>
			!Never.Contains(owner) && (!Only.TryGetValue(task.Payload, out var o) || o == owner);

		public TaskOutcome Update(in TaskContext task) => TaskOutcome.Completed();
	}

	private static TaskScheduler PickyScheduler(PickyHandler h, int budget, int owners)
	{
		var s = new TaskScheduler(null, null, new TaskPolicy { MaxEligibilityChecksPerStep = budget });
		s.RegisterHandler("p", h);
		for (uint i = 1; i <= owners; i++) { s.AddOwner(new EntityId(i, 1)); }
		return s;
	}

	[TestCase]
	public void UnacceptedTaskWithAsManyFreeOwnersAsTheBudgetDoesNotBlockLaterTasks()
	{
		var h = new PickyHandler();
		var s = PickyScheduler(h, 2, 3);
		h.Only[1] = new EntityId(99, 1); // nobody accepts payload 1
		var stuck = s.Submit(new TaskRequest("p", 1, 9));
		var easy = s.Submit(new TaskRequest("p", 2, 0));
		for (ulong t = 1; t <= 6; t++) { s.Step(t, Dt); }
		AssertThat(s.StateOf(easy)).IsEqual(TaskState.Completed);
		AssertThat(s.StateOf(stuck)).IsEqual(TaskState.Pending);
	}

	[TestCase]
	public void TaskOnlyTheLastOwnerAcceptsIsEventuallyAssignedWhenOwnersExceedTheBudget()
	{
		var h = new PickyHandler();
		var s = PickyScheduler(h, 3, 8);
		h.Only[1] = new EntityId(8, 1);
		var id = s.Submit(new TaskRequest("p", 1, 5));
		var pinned = s.Submit(new TaskRequest("p", 3, 0, RequiredOwner: new EntityId(2, 1)));
		for (ulong t = 1; t <= 8; t++) { s.Step(t, Dt); }
		AssertThat(s.StateOf(id)).IsEqual(TaskState.Completed);
		AssertThat(s.StateOf(pinned)).IsEqual(TaskState.Completed);
	}

	// ---- determinism ---------------------------------------------------------------------------------

	private static string RunScenario()
	{
		var f = new Fixture();
		var p = new OneShotProvider();
		for (var i = 0; i < 6; i++) { p.Work.Add((i, new TaskRequest("count", 2 + i % 3, i % 2, new EntityId((uint)(10 - i), 1)))); }
		f.Scheduler.AddProvider(p);
		for (uint i = 5; i >= 1; i--) { f.Scheduler.AddOwner(new EntityId(i, 1)); }
		var manual = f.Submit(4, 3);
		f.Step(3);
		f.Scheduler.Interrupt(manual, "x");
		f.Step(2);
		f.Scheduler.Resume(manual);
		f.Step(10);
		return f.Log();
	}

	[TestCase]
	public void SameInputsAndTicksGiveIdenticalEventStreams()
	{
		var first = RunScenario();
		AssertThat(first.Length).IsGreater(0);
		AssertThat(RunScenario()).IsEqual(first);
	}

	[TestCase]
	public void RetainedResultsAreBounded()
	{
		var f = new Fixture(policy: new TaskPolicy { RetainedResults = 2 });
		f.Scheduler.AddOwner(A);
		var ids = new List<TaskId>();
		for (var i = 0; i < 4; i++) { ids.Add(f.Submit(1)); }
		f.Step(5);
		AssertThat(f.Scheduler.TryGetResult(ids[0], out _)).IsFalse();
		AssertThat(f.Scheduler.TryGetResult(ids[3], out _)).IsTrue();
	}

	[TestCase]
	public void StepRejectsNonPositiveDelta()
	{
		var f = new Fixture();
		AssertThrown(() => f.Scheduler.Step(1, 0)).IsInstanceOf<ArgumentOutOfRangeException>();
	}
}
