namespace Cohors.Tasks;

using System;
using System.Collections.Generic;
using Cohors.Core;

/// <summary>
/// Task lifecycle and exclusive assignment (C-23, M8-01). The scheduler owns task state and who holds which
/// task; it never owns behavior: a registered <see cref="ITaskHandler"/> per task kind does the work through
/// capabilities the game gave it. Plain C#: no Node, no SceneTree, no frame delta, no global RNG.
/// <para>
/// Every external call (<see cref="Submit"/>, <see cref="Cancel"/>, owner and provider registration...) is
/// staged and applied at the start of the next <see cref="Step"/>, in call order. <see cref="Step"/> is the
/// only thing that advances state: apply staged calls, let providers publish, drop stale owners, assign
/// pending tasks, run each active task once. Same staged calls and ticks give the same events in the same
/// order. Not thread-safe.
/// </para>
/// </summary>
public sealed class TaskScheduler
{
	private enum OpKind { Submit, Cancel, Suspend, Interrupt, Resume, Assign, AddOwner, RemoveOwner, AddProvider, RemoveProvider }

	private readonly record struct Op(OpKind Kind, TaskId Task = default, EntityId Owner = default,
		string Reason = "", TaskRequest Request = default, ITaskProvider? Provider = null);

	private sealed class Record
	{
		public TaskId Id;
		public TaskRequest Request;
		public TaskState State;
		public EntityId Owner = EntityId.Invalid;
		public int ProviderSeq;
		public long Key;
		public ulong CreateSeq;
		public int TicksRunning;
		public bool HasRun;
		public bool WasInterrupted;
	}

	private sealed class ProviderSlot
	{
		public ITaskProvider Provider = null!;
		public int Seq;
	}

	private readonly Dictionary<string, ITaskHandler> _handlers = new();
	private readonly Dictionary<TaskId, Record> _live = new();
	private readonly Dictionary<(int Provider, long Key), TaskId> _keys = new();
	private readonly Dictionary<(int Provider, long Key), ulong> _rejectedOffers = new();
	private readonly Dictionary<TaskId, TaskResult> _results = new();
	private readonly Queue<TaskId> _resultOrder = new();
	private readonly List<Op> _staged = new();
	private readonly List<ProviderSlot> _providers = new();
	private readonly List<EntityId> _owners = new();
	private readonly Dictionary<EntityId, Record?> _active = new();
	private readonly TaskPolicy _policy;
	private readonly Func<EntityId, bool>? _isAlive;
	private readonly TaskEventSink? _sink;
	private readonly Sink _offerSink;
	private readonly List<Record> _scratch = new();
	private readonly List<(int Provider, long Key)> _scratchKeys = new();
	private readonly List<EntityId> _free = new();
	private SortKey? _resume;
	private ulong? _resumeAfterOwner;
	private ulong? _cutAfter;
	private bool _cut;
	private int _budget;
	private ulong _nextTask = 1;
	private ulong _nextCreate = 1;
	private int _nextProvider = 1;
	private ulong _eventSeq;
	private double _delta;

	/// <param name="isAlive">Optional liveness check (e.g. an entity registry view). An owner it rejects is dropped.</param>
	public TaskScheduler(TaskEventSink? sink = null, Func<EntityId, bool>? isAlive = null, TaskPolicy? policy = null)
	{
		_policy = policy ?? new TaskPolicy();
		var problem = _policy.Validate();
		if (problem.Length > 0)
		{
			throw new ArgumentException(problem, nameof(policy));
		}
		_sink = sink;
		_isAlive = isAlive;
		_offerSink = new Sink(this);
	}

	/// <summary>Tick of the last <see cref="Step"/>.</summary>
	public ulong Tick { get; private set; }

	public int OwnerCount => _owners.Count;

	/// <summary>Tasks that have not reached a terminal state (staged submissions not counted until applied).</summary>
	public int LiveCount => _live.Count;

	public int Count(TaskState state)
	{
		var n = 0;
		foreach (var r in _live.Values) { if (r.State == state) { n++; } }
		return n;
	}

	// ---- configuration -------------------------------------------------------------------------------

	/// <summary>Registers the handler for a task kind (immediate; do it at setup). False for an empty kind or a duplicate.</summary>
	public bool RegisterHandler(string kind, ITaskHandler handler)
	{
		ArgumentNullException.ThrowIfNull(handler);
		return !string.IsNullOrEmpty(kind) && _handlers.TryAdd(kind, handler);
	}

	public bool HasHandler(string kind) => _handlers.ContainsKey(kind);

	// ---- staged calls --------------------------------------------------------------------------------

	/// <summary>Stages a task and returns its ID now. It exists, Pending, after the next Step starts.</summary>
	public TaskId Submit(in TaskRequest request)
	{
		var id = new TaskId(_nextTask++);
		_staged.Add(new Op(OpKind.Submit, id, Request: request));
		return id;
	}

	/// <summary>Stages a terminal cancel of any unfinished task.</summary>
	public void Cancel(TaskId task, string reason = "cancelled") => _staged.Add(new Op(OpKind.Cancel, task, Reason: reason));

	/// <summary>Stages a hold: the task becomes Suspended (owner released) until <see cref="Resume"/>.</summary>
	public void Suspend(TaskId task, string reason = "suspended") => _staged.Add(new Op(OpKind.Suspend, task, Reason: reason));

	/// <summary>Stages an interruption resolved by the task's <see cref="TaskRequest.OnInterrupt"/> policy: Suspended or Cancelled.</summary>
	public void Interrupt(TaskId task, string reason = "interrupted") => _staged.Add(new Op(OpKind.Interrupt, task, Reason: reason));

	/// <summary>Stages Suspended -> Pending; the task competes for an owner again.</summary>
	public void Resume(TaskId task) => _staged.Add(new Op(OpKind.Resume, task, Reason: "resumed"));

	/// <summary>Stages a direct assignment of a Pending task, bypassing priority order but not eligibility.</summary>
	public void Assign(TaskId task, EntityId owner) => _staged.Add(new Op(OpKind.Assign, task, owner));

	public void AddOwner(EntityId owner) => _staged.Add(new Op(OpKind.AddOwner, Owner: owner));

	/// <summary>Stages removal of an owner; its task is released by the task's interrupt policy ("owner_unregistered").</summary>
	public void RemoveOwner(EntityId owner) => _staged.Add(new Op(OpKind.RemoveOwner, Owner: owner));

	public void AddProvider(ITaskProvider provider)
	{
		ArgumentNullException.ThrowIfNull(provider);
		_staged.Add(new Op(OpKind.AddProvider, Provider: provider));
	}

	/// <summary>Stages removal; every unfinished task the provider published is cancelled ("provider_removed").</summary>
	public void RemoveProvider(ITaskProvider provider)
	{
		ArgumentNullException.ThrowIfNull(provider);
		_staged.Add(new Op(OpKind.RemoveProvider, Provider: provider));
	}

	// ---- queries -------------------------------------------------------------------------------------

	public bool TryGetTask(TaskId task, out TaskInfo info)
	{
		if (_live.TryGetValue(task, out var r))
		{
			info = new TaskInfo(r.Id, r.Request.Kind, r.State, r.Owner, r.Request.Priority, r.Request.Payload, r.Request.Subject);
			return true;
		}
		info = default;
		return false;
	}

	/// <summary>The terminal record of a finished task, kept for the last <see cref="TaskPolicy.RetainedResults"/> tasks.</summary>
	public bool TryGetResult(TaskId task, out TaskResult result) => _results.TryGetValue(task, out result);

	/// <summary>Current state of a live or retained task, or null when unknown (or evicted).</summary>
	public TaskState? StateOf(TaskId task)
	{
		if (_live.TryGetValue(task, out var r)) { return r.State; }
		return _results.TryGetValue(task, out var res) ? res.State : null;
	}

	/// <summary>The task the owner holds (Assigned or Running), or <see cref="TaskId.Invalid"/>.</summary>
	public TaskId ActiveTaskOf(EntityId owner) =>
		_active.TryGetValue(owner, out var r) && r != null ? r.Id : TaskId.Invalid;

	public bool HasOwner(EntityId owner) => _active.ContainsKey(owner);

	// ---- the tick ------------------------------------------------------------------------------------

	/// <summary>Advances the scheduler by one fixed simulation step.</summary>
	public void Step(ulong tick, double fixedDelta)
	{
		if (!double.IsFinite(fixedDelta) || fixedDelta <= 0)
		{
			throw new ArgumentOutOfRangeException(nameof(fixedDelta), "step must be positive");
		}
		Tick = tick;
		_delta = fixedDelta;
		ApplyStaged();
		for (var i = 0; i < _providers.Count; i++)
		{
			_offerSink.Current = _providers[i].Seq;
			try { _providers[i].Provider.Publish(tick, _offerSink); }
			catch (Exception e)
			{
				EmitRejected(TaskId.Invalid, $"provider_exception: {e.GetType().Name}: {e.Message}");
			}
		}
		SweepRejectedOffers(tick);
		DropStaleOwners();
		AssignPending();
		RunActive();
		TrimResults();
	}

	private void ApplyStaged()
	{
		// Ops staged by handlers or sinks during this apply land in the next tick.
		var ops = _staged.ToArray();
		_staged.Clear();
		foreach (var op in ops)
		{
			switch (op.Kind)
			{
				case OpKind.Submit: Create(op.Task, op.Request, 0, 0); break;
				case OpKind.Cancel: ApplyCancel(op); break;
				case OpKind.Suspend: ApplySuspend(op, op.Reason); break;
				case OpKind.Interrupt: ApplyInterrupt(op); break;
				case OpKind.Resume: ApplyResume(op); break;
				case OpKind.Assign: ApplyAssign(op); break;
				case OpKind.AddOwner: ApplyAddOwner(op.Owner); break;
				case OpKind.RemoveOwner: ApplyRemoveOwner(op.Owner, "owner_unregistered"); break;
				case OpKind.AddProvider: _providers.Add(new ProviderSlot { Provider = op.Provider!, Seq = _nextProvider++ }); break;
				case OpKind.RemoveProvider: ApplyRemoveProvider(op.Provider!); break;
			}
		}
	}

	// ---- creation ------------------------------------------------------------------------------------

	private void Create(TaskId id, in TaskRequest request, int providerSeq, long key)
	{
		var rec = new Record
		{
			Id = id,
			Request = request,
			State = TaskState.Pending,
			ProviderSeq = providerSeq,
			Key = key,
			CreateSeq = _nextCreate++,
		};
		_live.Add(id, rec);
		if (providerSeq != 0) { _keys[(providerSeq, key)] = id; }
		Emit(TaskEventKind.Created, rec, "created");
		var problem = ValidateRequest(request);
		if (problem.Length > 0) { Finish(rec, TaskState.Failed, problem); }
	}

	/// <summary>Forgets rejected offers a provider stopped offering, so the table stays bounded and a later offer is judged again.</summary>
	private void SweepRejectedOffers(ulong tick)
	{
		if (_rejectedOffers.Count == 0) { return; }
		_scratchKeys.Clear();
		foreach (var kv in _rejectedOffers) { if (kv.Value != tick) { _scratchKeys.Add(kv.Key); } }
		foreach (var k in _scratchKeys) { _rejectedOffers.Remove(k); }
	}

	private string ValidateRequest(in TaskRequest r)
	{
		if (string.IsNullOrEmpty(r.Kind) || !_handlers.ContainsKey(r.Kind)) { return "unknown_kind"; }
		if (r.Priority < -TaskRequest.MaxPriority || r.Priority > TaskRequest.MaxPriority) { return "invalid_priority"; }
		if (!Enum.IsDefined(r.OnInterrupt)) { return "invalid_interrupt_policy"; }
		return "";
	}

	private sealed class Sink : ITaskSink
	{
		private readonly TaskScheduler _owner;
		public int Current;

		public Sink(TaskScheduler owner) => _owner = owner;

		public void Offer(long key, in TaskRequest request)
		{
			if (_owner._keys.ContainsKey((Current, key))) { return; }
			if (_owner._rejectedOffers.ContainsKey((Current, key)))
			{
				_owner._rejectedOffers[(Current, key)] = _owner.Tick; // still offered: already failed once, stay quiet
				return;
			}
			if (_owner.ValidateRequest(request).Length > 0) { _owner._rejectedOffers[(Current, key)] = _owner.Tick; }
			var id = new TaskId(_owner._nextTask++);
			_owner.Create(id, request, Current, key);
		}
	}

	// ---- staged operations ---------------------------------------------------------------------------

	private bool TryLive(in Op op, out Record rec)
	{
		if (_live.TryGetValue(op.Task, out rec!)) { return true; }
		var reason = _results.ContainsKey(op.Task) ? "already_terminal" : "unknown_task";
		EmitRejected(op.Task, reason);
		return false;
	}

	private void ApplyCancel(in Op op)
	{
		if (TryLive(op, out var rec)) { Interrupted(rec, op.Reason); Finish(rec, TaskState.Cancelled, op.Reason); }
	}

	private void ApplySuspend(in Op op, string reason)
	{
		if (!TryLive(op, out var rec)) { return; }
		if (!TaskLifecycle.CanTransition(rec.State, TaskState.Suspended)) { EmitRejected(op.Task, "invalid_transition", rec); return; }
		Interrupted(rec, reason);
		Release(rec);
		Move(rec, TaskState.Suspended);
		Emit(TaskEventKind.Suspended, rec, reason);
		rec.Owner = EntityId.Invalid;
	}

	private void ApplyInterrupt(in Op op)
	{
		if (!TryLive(op, out var rec)) { return; }
		if (rec.Request.OnInterrupt == InterruptPolicy.Discard) { ApplyCancel(op); }
		else { ApplySuspend(op, op.Reason); }
	}

	private void ApplyResume(in Op op)
	{
		if (!TryLive(op, out var rec)) { return; }
		if (rec.State != TaskState.Suspended) { EmitRejected(op.Task, "not_suspended", rec); return; }
		Move(rec, TaskState.Pending);
		Emit(TaskEventKind.Resumed, rec, op.Reason);
	}

	private void ApplyAssign(in Op op)
	{
		if (!TryLive(op, out var rec)) { return; }
		if (rec.State != TaskState.Pending) { EmitRejected(op.Task, "not_pending", rec); return; }
		if (!_active.TryGetValue(op.Owner, out var held)) { EmitRejected(op.Task, "unknown_owner", rec); return; }
		if (held != null) { EmitRejected(op.Task, "owner_busy", rec); return; }
		if (rec.Request.RequiredOwner.IsValid && rec.Request.RequiredOwner != op.Owner) { EmitRejected(op.Task, "owner_not_allowed", rec); return; }
		var eligible = CheckEligible(rec, op.Owner, out var failed);
		if (failed) { return; }
		if (!eligible) { EmitRejected(op.Task, "not_eligible", rec); return; }
		Claim(rec, op.Owner);
	}

	private void ApplyAddOwner(EntityId owner)
	{
		if (!owner.IsValid || _active.ContainsKey(owner)) { return; }
		var at = _owners.BinarySearch(owner, PackedOrder.Instance);
		_owners.Insert(~at, owner);
		_active.Add(owner, null);
	}

	private void ApplyRemoveOwner(EntityId owner, string reason)
	{
		if (!_active.TryGetValue(owner, out var held)) { return; }
		if (held != null) { ReleaseByPolicy(held, reason); }
		_active.Remove(owner);
		_owners.Remove(owner);
	}

	private void ApplyRemoveProvider(ITaskProvider provider)
	{
		var index = _providers.FindIndex(p => ReferenceEquals(p.Provider, provider));
		if (index < 0) { return; }
		var seq = _providers[index].Seq;
		_providers.RemoveAt(index);
		_scratch.Clear();
		foreach (var r in _live.Values) { if (r.ProviderSeq == seq) { _scratch.Add(r); } }
		_scratch.Sort((a, b) => a.CreateSeq.CompareTo(b.CreateSeq));
		foreach (var r in _scratch.ToArray()) { Interrupted(r, "provider_removed"); Finish(r, TaskState.Cancelled, "provider_removed"); }
	}

	// ---- tick phases ---------------------------------------------------------------------------------

	private void DropStaleOwners()
	{
		if (_isAlive == null) { return; }
		for (var i = _owners.Count - 1; i >= 0; i--)
		{
			var owner = _owners[i];
			if (!_isAlive(owner)) { ApplyRemoveOwner(owner, "owner_lost"); }
		}
	}

	private void AssignPending()
	{
		_free.Clear();
		foreach (var o in _owners) { if (_active[o] == null) { _free.Add(o); } }
		if (_free.Count == 0) { return; }
		_scratch.Clear();
		foreach (var r in _live.Values) { if (r.State == TaskState.Pending) { _scratch.Add(r); } }
		if (_scratch.Count == 0) { return; }
		_scratch.Sort(ByPriority);
		var pending = _scratch.ToArray();
		var start = 0;
		var resumeKey = _resume;
		var resumeAfter = _resumeAfterOwner;
		if (resumeKey.HasValue)
		{
			while (start < pending.Length && CompareKey(KeyOf(pending[start]), resumeKey.Value) < 0) { start++; }
			if (start == pending.Length) { start = 0; }
			_resume = null;
			_resumeAfterOwner = null;
		}
		_budget = _policy.MaxEligibilityChecksPerStep > 0 ? _policy.MaxEligibilityChecksPerStep : int.MaxValue;
		for (var n = 0; n < pending.Length && _free.Count > 0; n++)
		{
			var rec = pending[(start + n) % pending.Length];
			if (rec.State != TaskState.Pending) { continue; }
			// Only the task a previous tick cut off continues from the owner it stopped at.
			var after = n == 0 && resumeKey.HasValue && CompareKey(KeyOf(rec), resumeKey.Value) == 0 ? resumeAfter : null;
			_cutAfter = null;
			_cut = false;
			TryAssign(rec, after);
			if (_cut) { _resume = KeyOf(rec); _resumeAfterOwner = _cutAfter; return; } // budget spent: continue here next tick
		}
	}

	/// <summary>
	/// Offers the task to free owners in order, starting after <paramref name="afterOwner"/>. Sets <see cref="_cut"/>
	/// (and where it stopped) when the budget ran out with owners left, so the next tick moves forward, not back.
	/// </summary>
	private bool TryAssign(Record rec, ulong? afterOwner)
	{
		if (rec.Request.RequiredOwner.IsValid)
		{
			var index = _free.BinarySearch(rec.Request.RequiredOwner, PackedOrder.Instance);
			if (index < 0) { return false; }
			if (_budget <= 0) { _cut = true; return false; }
			return TryClaimIfEligible(rec, index);
		}
		var i = 0;
		if (afterOwner.HasValue)
		{
			var at = _free.BinarySearch(EntityId.FromPacked(afterOwner.Value), PackedOrder.Instance);
			i = at >= 0 ? at + 1 : ~at;
		}
		for (; i < _free.Count; i++)
		{
			if (_budget <= 0)
			{
				_cut = true;
				_cutAfter = i > 0 ? _free[i - 1].Packed : null;
				return false;
			}
			if (TryClaimIfEligible(rec, i)) { return true; }
			if (rec.State != TaskState.Pending) { return false; } // the eligibility check failed the task
		}
		return false;
	}

	private readonly record struct SortKey(int Priority, int Provider, ulong Create, ulong Subject);

	private static SortKey KeyOf(Record r) => new(r.Request.Priority, r.ProviderSeq, r.CreateSeq, r.Request.Subject.Packed);

	private static int CompareKey(SortKey a, SortKey b)
	{
		var c = b.Priority.CompareTo(a.Priority);
		if (c != 0) { return c; }
		c = a.Provider.CompareTo(b.Provider);
		if (c != 0) { return c; }
		c = a.Create.CompareTo(b.Create);
		return c != 0 ? c : a.Subject.CompareTo(b.Subject);
	}

	private bool TryClaimIfEligible(Record rec, int freeIndex)
	{
		var owner = _free[freeIndex];
		_budget--;
		var eligible = CheckEligible(rec, owner, out var failed);
		if (failed || !eligible) { return false; }
		_free.RemoveAt(freeIndex);
		Claim(rec, owner);
		return true;
	}

	private void RunActive()
	{
		foreach (var owner in _owners.ToArray())
		{
			if (!_active.TryGetValue(owner, out var rec) || rec == null) { continue; }
			if (rec.State == TaskState.Assigned)
			{
				Move(rec, TaskState.Running);
				Emit(TaskEventKind.Started, rec, rec.WasInterrupted ? "resumed" : "started");
			}
			var ctx = Context(rec);
			TaskOutcome outcome;
			try { outcome = _handlers[rec.Request.Kind].Update(ctx); }
			catch (Exception e) { Finish(rec, TaskState.Failed, $"handler_exception: {e.GetType().Name}: {e.Message}"); continue; }
			rec.HasRun = true;
			rec.TicksRunning++;
			switch (outcome.Kind)
			{
				case TaskOutcomeKind.Running: break;
				case TaskOutcomeKind.Completed: Finish(rec, TaskState.Completed, outcome.Reason.Length > 0 ? outcome.Reason : "completed"); break;
				case TaskOutcomeKind.Failed: Finish(rec, TaskState.Failed, outcome.Reason.Length > 0 ? outcome.Reason : "failed"); break;
				default: Finish(rec, TaskState.Failed, "invalid_handler_result"); break;
			}
		}
	}

	private void TrimResults()
	{
		while (_resultOrder.Count > _policy.RetainedResults)
		{
			_results.Remove(_resultOrder.Dequeue());
		}
	}

	// ---- transitions ---------------------------------------------------------------------------------

	private static int ByPriority(Record a, Record b) => CompareKey(KeyOf(a), KeyOf(b));

	private bool CheckEligible(Record rec, EntityId owner, out bool failed)
	{
		failed = false;
		try { return _handlers[rec.Request.Kind].IsEligible(owner, Context(rec, owner)); }
		catch (Exception e)
		{
			failed = true;
			Finish(rec, TaskState.Failed, $"handler_exception: {e.GetType().Name}: {e.Message}");
			return false;
		}
	}

	private void Claim(Record rec, EntityId owner)
	{
		rec.Owner = owner;
		_active[owner] = rec;
		Move(rec, TaskState.Assigned);
		Emit(TaskEventKind.Assigned, rec, "assigned");
	}

	/// <summary>Takes the task's owner slot back without touching the state.</summary>
	private void Release(Record rec)
	{
		if (rec.Owner.IsValid && _active.TryGetValue(rec.Owner, out var held) && ReferenceEquals(held, rec))
		{
			_active[rec.Owner] = null;
		}
	}

	/// <summary>Owner went away: the task's interrupt policy decides between Pending and Cancelled.</summary>
	private void ReleaseByPolicy(Record rec, string reason)
	{
		Interrupted(rec, reason);
		if (rec.Request.OnInterrupt == InterruptPolicy.Discard)
		{
			Finish(rec, TaskState.Cancelled, reason);
			return;
		}
		Release(rec);
		Move(rec, TaskState.Pending);
		Emit(TaskEventKind.Unassigned, rec, reason);
		rec.Owner = EntityId.Invalid;
	}

	/// <summary>Notifies the handler that work that had started is being interrupted or ended early.</summary>
	private void Interrupted(Record rec, string reason)
	{
		if (!rec.HasRun || rec.State is TaskState.Pending or TaskState.Suspended) { return; }
		rec.WasInterrupted = true;
		SafeNotify(() => _handlers[rec.Request.Kind].OnInterrupted(Context(rec), reason));
	}

	private void Finish(Record rec, TaskState state, string reason)
	{
		Release(rec);
		Move(rec, state);
		var kind = state switch
		{
			TaskState.Completed => TaskEventKind.Completed,
			TaskState.Failed => TaskEventKind.Failed,
			_ => TaskEventKind.Cancelled,
		};
		Emit(kind, rec, reason);
		SafeNotify(() => { if (_handlers.TryGetValue(rec.Request.Kind, out var h)) { h.OnEnded(Context(rec), state, reason); } });
		_live.Remove(rec.Id);
		if (rec.ProviderSeq != 0) { _keys.Remove((rec.ProviderSeq, rec.Key)); }
		if (_policy.RetainedResults > 0)
		{
			_results[rec.Id] = new TaskResult(rec.Id, rec.Request.Kind, state, rec.Owner, Tick, reason);
			_resultOrder.Enqueue(rec.Id);
		}
	}

	private void Move(Record rec, TaskState to)
	{
		if (!TaskLifecycle.CanTransition(rec.State, to))
		{
			throw new InvalidOperationException($"invalid task transition {rec.State} -> {to} for {rec.Id}");
		}
		rec.State = to;
	}

	private TaskContext Context(Record rec) => Context(rec, rec.Owner);

	private TaskContext Context(Record rec, EntityId owner) =>
		new(rec.Id, rec.Request.Kind, rec.Request.Payload, rec.Request.Subject, owner, Tick, _delta, rec.TicksRunning,
			rec.WasInterrupted);

	/// <summary>Handler callbacks must not break the tick; a throw becomes a Rejected event naming it.</summary>
	private void SafeNotify(Action notify)
	{
		try { notify(); }
		catch (Exception e)
		{
			EmitRejected(TaskId.Invalid, $"handler_exception: {e.GetType().Name}: {e.Message}");
		}
	}

	private void Emit(TaskEventKind kind, Record rec, string reason)
	{
		var e = new TaskEvent(++_eventSeq, kind, rec.Id, rec.Request.Kind, rec.Owner, rec.Request.Subject, rec.State, Tick, reason);
		_sink?.Invoke(e);
	}

	private void EmitRejected(TaskId task, string reason, Record? rec = null)
	{
		var e = new TaskEvent(++_eventSeq, TaskEventKind.Rejected, task, rec?.Request.Kind ?? "",
			rec?.Owner ?? EntityId.Invalid, rec?.Request.Subject ?? EntityId.Invalid, rec?.State ?? TaskState.Pending, Tick, reason);
		_sink?.Invoke(e);
	}

	private sealed class PackedOrder : IComparer<EntityId>
	{
		public static readonly PackedOrder Instance = new();

		public int Compare(EntityId x, EntityId y) => x.Packed.CompareTo(y.Packed);
	}
}
