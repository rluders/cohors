#pragma warning disable IDE1006 // Contract method names are snake_case so GDScript can call them.
namespace Cohors.Gameplay;

using System.Collections.Generic;
using Godot;
using Cohors.Core;
using Cohors.Economy;
using Cohors.Tasks;

/// <summary>
/// GDScript face of the harvest task (M8-03): a <see cref="HarvestTaskHandler"/> over the economy of an
/// <c>EconomyModule</c>, with the host and the policy supplied as GDScript objects. The object is itself a
/// <c>TaskSchedulerModel</c> handler: <c>tasks.register_handler("harvest", harvest)</c>, then submit tasks whose
/// owner is the collector and whose payload is the node (or -1 to let the policy choose). Gathering, carrying and
/// delivering stay in C#; IDs cross as packed <c>int</c>s and drop-offs resolve to <c>EconomyModule</c> stock handles.
/// <para>
/// Host object: <c>is_alive(entity) -> bool</c>, <c>move_to(collector, target) -> bool</c> (false = unreachable),
/// <c>in_range(collector, target, range) -> bool</c>.
/// Policy object (the same decisions as <see cref="IHarvestPolicy"/>):
/// <c>select_node(collector, carried_type, excluded: PackedInt64Array) -> int</c>, <c>resource_type(collector, node) -> String</c>,
/// <c>capacity(collector) -> int</c>, <c>collect_amount(collector, node) -> int</c>,
/// <c>interaction_range(collector, target) -> float</c>, <c>select_drop_off(collector, type, excluded) -> int</c>,
/// <c>drop_off_stock(drop_off, type) -> int</c> (an <c>EconomyModule</c> stock handle, -1 when not a valid drop-off),
/// <c>should_continue(collector, deliveries) -> bool</c>. Return -1 from a select method for "none".
/// </para>
/// <para>
/// The host and policy run on every active harvest task each tick, so this face suits a demo or a few dozen collectors;
/// keep large crowds on a C# <see cref="IHarvestHost"/> and <see cref="IHarvestPolicy"/>. See docs/economy.md.
/// </para>
/// </summary>
[GlobalClass]
public partial class HarvestModel : RefCounted
{
	/// <summary>
	/// One workflow event: kind is <c>node_assigned</c>, <c>gathered</c>, <c>delivered</c> or <c>finished</c>;
	/// result is "" until <c>finished</c>, then <c>completed</c>, <c>cancelled</c>, <c>no_node_available</c>,
	/// <c>node_unreachable</c> or <c>no_drop_off_available</c>.
	/// </summary>
	[Signal] public delegate void harvest_eventEventHandler(
		string kind, long collector, long node, long drop_off, string type, int amount, string result);

	private static readonly string[] HostMethods = { "is_alive", "move_to", "in_range" };
	private static readonly string[] PolicyMethods =
	{
		"select_node", "resource_type", "capacity", "collect_amount", "interaction_range", "select_drop_off",
		"drop_off_stock", "should_continue",
	};

	private HarvestTaskHandler? _handler;

	/// <summary>
	/// Binds the economy, host and policy; replaces any earlier configuration and forgets every collector's load
	/// (call it before the first task). False, with a warning, when an object lacks a method.
	/// </summary>
	public bool configure(RefCounted economy, GodotObject host, GodotObject policy)
	{
		if (economy is not EconomyModule module)
		{
			GD.PushWarning("HarvestModel: economy must be an EconomyModule.");
			return false;
		}
		if (!HasAll(host, HostMethods, "host") || !HasAll(policy, PolicyMethods, "policy"))
		{
			return false;
		}
		_handler = new HarvestTaskHandler(module.Economy, new ScriptHost(host), new ScriptPolicy(policy, module), OnEvent);
		return true;
	}

	public bool is_configured() => _handler != null;

	// --- TaskSchedulerModel handler methods ---------------------------------------------------------------

	public bool is_eligible(long owner, long task, long payload, long subject) =>
		_handler != null && _handler.IsEligible(EntityId.FromGodot(owner), Context(task, owner, payload, 0, 0, false));

	/// <summary>0 while running, 1 when completed, or the failure reason (see <see cref="HarvestTaskHandler.ReasonOf"/>).</summary>
	public Variant update(long task, long owner, long payload, long tick, int ticks_running, bool resumed)
	{
		if (_handler == null)
		{
			return "harvest_not_configured";
		}
		var outcome = _handler.Update(Context(task, owner, payload, tick, ticks_running, resumed));
		return outcome.Kind switch
		{
			TaskOutcomeKind.Running => 0,
			TaskOutcomeKind.Completed => 1,
			_ => outcome.Reason,
		};
	}

	public void on_interrupted(long task, long owner, string reason) =>
		_handler?.OnInterrupted(Context(task, owner, 0, 0, 0, false), reason);

	public void on_ended(long task, long owner, string state, string reason) =>
		_handler?.OnEnded(Context(task, owner, 0, 0, 0, false), state switch
		{
			"completed" => TaskState.Completed,
			"failed" => TaskState.Failed,
			_ => TaskState.Cancelled,
		}, reason);

	// --- Collector queries ----------------------------------------------------------------------------------

	/// <summary>What the collector carries (0 when it never harvested).</summary>
	public int get_carried(long collector) => _handler?.Carried(EntityId.FromGodot(collector)) ?? 0;

	public string get_carried_type(long collector) => _handler?.CarriedType(EntityId.FromGodot(collector)) ?? "";

	/// <summary><c>selecting</c>, <c>moving_to_node</c>, <c>gathering</c>, <c>moving_to_drop_off</c>, <c>delivering</c>, <c>done</c>, or "".</summary>
	public string get_phase(long collector) =>
		Flow(collector)?.Phase switch
		{
			HarvestPhase.Selecting => "selecting",
			HarvestPhase.MovingToNode => "moving_to_node",
			HarvestPhase.Gathering => "gathering",
			HarvestPhase.MovingToDropOff => "moving_to_drop_off",
			HarvestPhase.Delivering => "delivering",
			HarvestPhase.Done => "done",
			_ => "",
		};

	/// <summary>The node the collector works, or -1.</summary>
	public long get_node(long collector) => Flow(collector) is { } f && f.Node.IsValid ? f.Node.ToGodot() : -1;

	public int get_deliveries(long collector) => Flow(collector)?.Deliveries ?? 0;

	/// <summary>
	/// Drops the collector (for example when it is destroyed; call it when it holds no harvest task) and returns its
	/// load as <c>{type, amount}</c>. The game decides what the load becomes: nothing is refunded for it.
	/// </summary>
	public Godot.Collections.Dictionary forget(long collector)
	{
		var type = "";
		var amount = _handler == null ? 0 : _handler.Forget(EntityId.FromGodot(collector), out type);
		return new Godot.Collections.Dictionary { ["type"] = amount > 0 ? type : "", ["amount"] = amount };
	}

	private HarvestWorkflow? Flow(long collector) => _handler?.WorkflowOf(EntityId.FromGodot(collector));

	private static TaskContext Context(long task, long owner, long payload, long tick, int ticksRunning, bool resumed) =>
		new(new TaskId(unchecked((ulong)task)), HarvestTaskHandler.DefaultKind, payload, EntityId.Invalid,
			EntityId.FromGodot(owner), unchecked((ulong)tick), 0, ticksRunning, resumed);

	private static bool HasAll(GodotObject target, string[] methods, string role)
	{
		if (target == null || !GodotObject.IsInstanceValid(target))
		{
			GD.PushWarning($"HarvestModel: {role} must be a valid object.");
			return false;
		}
		foreach (var method in methods)
		{
			if (!target.HasMethod(method))
			{
				GD.PushWarning($"HarvestModel: {role} has no {method}() method.");
				return false;
			}
		}
		return true;
	}

	private void OnEvent(HarvestEvent e) =>
		EmitSignal(SignalName.harvest_event, Snake(e.Kind), e.Collector.ToGodot(), Packed(e.Node), Packed(e.DropOff),
			e.Type, e.Amount, ResultName(e.Result));

	private static long Packed(EntityId id) => id.IsValid ? id.ToGodot() : -1;

	private static string Snake(HarvestEventKind kind) => kind switch
	{
		HarvestEventKind.NodeAssigned => "node_assigned",
		HarvestEventKind.Gathered => "gathered",
		HarvestEventKind.Delivered => "delivered",
		_ => "finished",
	};

	private static string ResultName(HarvestResult result) => result switch
	{
		HarvestResult.None => "",
		HarvestResult.Cancelled => "cancelled",
		_ => HarvestTaskHandler.ReasonOf(result),
	};

	private static long[] Ids(ISet<EntityId> set)
	{
		var ids = new long[set.Count];
		var i = 0;
		foreach (var id in set) { ids[i++] = id.ToGodot(); }
		System.Array.Sort(ids);
		return ids;
	}

	private sealed class ScriptHost : IHarvestHost
	{
		private readonly GodotObject _target;

		public ScriptHost(GodotObject target) => _target = target;

		public bool IsAlive(EntityId entity) => _target.Call("is_alive", entity.ToGodot()).AsBool();

		public bool MoveTo(EntityId collector, EntityId target) =>
			_target.Call("move_to", collector.ToGodot(), target.ToGodot()).AsBool();

		public bool InRange(EntityId collector, EntityId target, float range) =>
			_target.Call("in_range", collector.ToGodot(), target.ToGodot(), range).AsBool();
	}

	private sealed class ScriptPolicy : IHarvestPolicy
	{
		private readonly GodotObject _target;
		private readonly EconomyModule _economy;

		public ScriptPolicy(GodotObject target, EconomyModule economy)
		{
			_target = target;
			_economy = economy;
		}

		public EntityId SelectNode(EntityId collector, string carriedType, ISet<EntityId> excluded) =>
			EntityId.FromGodot(_target.Call("select_node", collector.ToGodot(), carriedType, Ids(excluded)).AsInt64());

		public string ResourceType(EntityId collector, EntityId node) =>
			_target.Call("resource_type", collector.ToGodot(), node.ToGodot()).AsString();

		public int Capacity(EntityId collector) => _target.Call("capacity", collector.ToGodot()).AsInt32();

		public int CollectAmount(EntityId collector, EntityId node) =>
			_target.Call("collect_amount", collector.ToGodot(), node.ToGodot()).AsInt32();

		public float InteractionRange(EntityId collector, EntityId target) =>
			_target.Call("interaction_range", collector.ToGodot(), target.ToGodot()).AsSingle();

		public EntityId SelectDropOff(EntityId collector, string type, ISet<EntityId> excluded) =>
			EntityId.FromGodot(_target.Call("select_drop_off", collector.ToGodot(), type, Ids(excluded)).AsInt64());

		public ResourceStock? StockOf(EntityId dropOff, string type) =>
			_economy.StockAt(_target.Call("drop_off_stock", dropOff.ToGodot(), type).AsInt32());

		public bool ShouldContinue(EntityId collector, int deliveries) =>
			_target.Call("should_continue", collector.ToGodot(), deliveries).AsBool();
	}
}
