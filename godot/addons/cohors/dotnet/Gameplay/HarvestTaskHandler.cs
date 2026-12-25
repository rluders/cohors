namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Economy;
using Cohors.Tasks;

/// <summary>
/// Plugs <see cref="HarvestWorkflow"/> into the task scheduler (C-23, M8-03). Register it for a task kind; the task's
/// owner is the collector and its <see cref="TaskRequest.Payload"/> is the packed <see cref="EntityId"/> of the node to
/// gather from, or an invalid ID (0 or -1) to let <see cref="IHarvestPolicy.SelectNode"/> choose.
/// <para>
/// The load belongs to the collector, not to the task: the handler keeps one workflow per collector and every harvest
/// task that collector runs drives it. A new task for the same collector (reassignment) re-targets that workflow
/// through <see cref="HarvestWorkflow.Assign"/>, so the load is kept and a load of another type is delivered first.
/// Cancelling or failing a task stops the workflow and leaves the load with the collector (<see cref="Carried"/>);
/// what happens to it when the collector is destroyed is the game's choice (<see cref="Forget"/> hands it over),
/// never an implicit refund. The <c>deliveries</c> passed to <see cref="IHarvestPolicy.ShouldContinue"/> count the
/// collector's deliveries since its workflow was created, across tasks.
/// </para>
/// <para>
/// Outcomes: <see cref="HarvestResult.Completed"/> completes the task with reason <c>completed</c>; every other
/// result fails it with <see cref="ReasonOf"/> (<c>no_node_available</c>, <c>node_unreachable</c>,
/// <c>no_drop_off_available</c>, <c>collector_lost</c>). A payload node that is gone when the task starts is not a
/// failure: the policy picks another one. A collector is eligible when its <see cref="IHarvestPolicy.Capacity"/> is
/// above zero.
/// </para>
/// </summary>
public sealed class HarvestTaskHandler : ITaskHandler
{
	/// <summary>The kind the facade and the docs use; any other kind works too.</summary>
	public const string DefaultKind = "harvest";

	private readonly ResourceEconomy _economy;
	private readonly IHarvestHost _host;
	private readonly IHarvestPolicy _policy;
	private readonly Action<HarvestEvent>? _events;
	private readonly Dictionary<EntityId, HarvestWorkflow> _workflows = new();
	// The task each collector's workflow is bound to; a different task (or a resumed one) re-targets the workflow.
	private readonly Dictionary<EntityId, TaskId> _bound = new();
	// Tasks interrupted since their last update. TaskContext.Resumed stays true for the rest of a resumed run, so the
	// handler marks the interruption itself and re-targets the workflow only on the first update after it.
	private readonly HashSet<TaskId> _interrupted = new();

	/// <param name="events">Receives every <see cref="HarvestEvent"/> in order, right after the step that raised it.</param>
	public HarvestTaskHandler(ResourceEconomy economy, IHarvestHost host, IHarvestPolicy policy, Action<HarvestEvent>? events = null)
	{
		_economy = economy ?? throw new ArgumentNullException(nameof(economy));
		_host = host ?? throw new ArgumentNullException(nameof(host));
		_policy = policy ?? throw new ArgumentNullException(nameof(policy));
		_events = events;
	}

	/// <summary>The task reason for a terminal workflow result.</summary>
	public static string ReasonOf(HarvestResult result) => result switch
	{
		HarvestResult.Completed => "completed",
		HarvestResult.NoNodeAvailable => "no_node_available",
		HarvestResult.NodeUnreachable => "node_unreachable",
		HarvestResult.NoDropOffAvailable => "no_drop_off_available",
		HarvestResult.Cancelled => "collector_lost",
		_ => "failed",
	};

	/// <summary>The collector's workflow, or null when it never ran a harvest task (or was forgotten).</summary>
	public HarvestWorkflow? WorkflowOf(EntityId collector) => _workflows.GetValueOrDefault(collector);

	/// <summary>What the collector carries; 0 when it has no workflow.</summary>
	public int Carried(EntityId collector) => WorkflowOf(collector)?.Carried ?? 0;

	/// <summary>The carried resource type, or "".</summary>
	public string CarriedType(EntityId collector) => WorkflowOf(collector)?.CarriedType ?? "";

	/// <summary>
	/// Drops the collector's workflow (for example when the collector is destroyed) and hands its load to the caller,
	/// who decides what it becomes. Call it when the collector holds no harvest task; returns 0 when there was no load.
	/// </summary>
	public int Forget(EntityId collector, out string type)
	{
		type = "";
		if (!_workflows.Remove(collector, out var flow))
		{
			return 0;
		}
		_bound.Remove(collector);
		flow.Cancel();
		Forward(flow);
		return flow.TakeCarried(out type);
	}

	public bool IsEligible(EntityId owner, in TaskContext task) => _policy.Capacity(owner) > 0;

	public TaskOutcome Update(in TaskContext task)
	{
		var flow = Bind(task);
		flow.Step();
		Forward(flow);
		if (!flow.IsDone)
		{
			return TaskOutcome.Running;
		}
		_bound.Remove(task.Owner);
		return flow.Result == HarvestResult.Completed
			? TaskOutcome.Completed(ReasonOf(flow.Result))
			: TaskOutcome.Failed(ReasonOf(flow.Result));
	}

	/// <summary>
	/// The workflow keeps its phase and load; the resumed task's next update (or the next task this collector runs)
	/// re-targets it and asks movement again. The binding stays, so cancelling the interrupted task still stops it.
	/// </summary>
	public void OnInterrupted(in TaskContext task, string reason) => _interrupted.Add(task.Task);

	public void OnEnded(in TaskContext task, TaskState state, string reason)
	{
		_interrupted.Remove(task.Task);
		if (!task.Owner.IsValid || !_bound.TryGetValue(task.Owner, out var bound) || bound != task.Task)
		{
			return;
		}
		_bound.Remove(task.Owner);
		if (_workflows.TryGetValue(task.Owner, out var flow) && !flow.IsDone)
		{
			// Cancelled or failed from outside: stop, keep the load with the collector.
			flow.Cancel();
			Forward(flow);
		}
	}

	private HarvestWorkflow Bind(in TaskContext task)
	{
		if (!_workflows.TryGetValue(task.Owner, out var flow))
		{
			flow = new HarvestWorkflow(task.Owner, _economy, _host, _policy);
			_workflows.Add(task.Owner, flow);
		}
		var interrupted = _interrupted.Remove(task.Task);
		if (_bound.TryGetValue(task.Owner, out var bound) && bound == task.Task)
		{
			if (interrupted)
			{
				// The same collector resumes its own task: keep the phase and node, ask movement (and a drop-off on the way to one) again.
				flow.Resume();
			}
			return flow;
		}
		// A task new to this collector (first run, reassignment, or a task resumed on another owner).
		_bound[task.Owner] = task.Task;
		flow.Resume();
		var node = EntityId.FromGodot(task.Payload);
		if (node.IsValid)
		{
			flow.Assign(node);
		}
		return flow;
	}

	private void Forward(HarvestWorkflow flow)
	{
		if (flow.Events.Count == 0)
		{
			return;
		}
		var drained = flow.DrainEvents();
		if (_events == null)
		{
			return;
		}
		foreach (var e in drained)
		{
			_events(e);
		}
	}
}
