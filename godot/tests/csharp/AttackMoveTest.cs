namespace RTSFramework.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using RTSFramework.Combat;
using RTSFramework.Core;
using RTSFramework.Movement;
using RTSFramework.Simulation;
using RTSFramework.Spatial;
using static GdUnit4.Assertions;

/// <summary>
/// #340: attack-move and hold position. The AttackMove and Hold orders of the world (queueing, hold until the next
/// order), Engage and Resume (the route goes on from where the unit stands), the acquisition order modes, the
/// AttackMoveDriver end to end against a world, and replay of a log with engagements.
/// </summary>
[TestSuite]
public class AttackMoveTest
{
	private const int Blue = 0;
	private const int Red = 1;
	private static readonly Vec2 Start = new(0f, 0f);
	private static readonly Vec2 A = new(6f, 0f);
	private static readonly Vec2 B = new(6f, 6f);
	private static readonly Vec2 Far = new(40f, 0f);
	private static readonly Vec2 EnemyAt = new(20f, 3f);
	private static readonly AttackProfile Rifle = new(5f, 10, 1f);

	private static List<OrderEvent> Events(SimulationWorld world)
	{
		var events = new List<OrderEvent>();
		world.DrainOrderEvents(events);
		return events;
	}

	private static List<OrderInfo> Orders(SimulationWorld world, EntityId id)
	{
		var orders = new List<OrderInfo>();
		AssertThat(world.TryGetOrders(id, orders)).IsTrue();
		return orders;
	}

	private static void Run(SimulationWorld world, int steps)
	{
		for (var i = 0; i < steps; i++)
		{
			world.Step();
		}
	}

	private static (SimulationWorld World, EntityId Id) One()
	{
		var world = new SimulationWorld();
		return (world, world.CreateUnits(new[] { Start })[0]);
	}

	private static Vec2 Position(SimulationWorld world, EntityId id)
	{
		AssertThat(world.TryGetPosition(id, out var position)).IsTrue();
		return position;
	}

	[TestCase]
	public void AnAttackMoveWalksLikeAMoveAndKeepsItsKind()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.AttackMove(new[] { id }, A) });
		world.Step();
		var orders = Orders(world, id);
		AssertThat(orders.Count).IsEqual(1);
		AssertThat(orders[0].Kind).IsEqual(SimCommandKind.AttackMove);
		Run(world, 400);
		AssertThat((Position(world, id) - A).Length < 1f).IsTrue();
		AssertThat(Orders(world, id).Count).IsEqual(0);
		AssertThat(Events(world).Any(e => e.Kind == OrderEventKind.Completed && e.Command == SimCommandKind.AttackMove)).IsTrue();
	}

	[TestCase]
	public void AttackMoveLegsQueueBehindMovesInOrder()
	{
		var (world, id) = One();
		world.SubmitCommands(new[]
		{
			SimCommand.Move(id, A),
			SimCommand.AttackMove(new[] { id }, B, OrderPolicy.Append),
			SimCommand.Hold(new[] { id }, OrderPolicy.Append),
		});
		world.Step();
		AssertThat(Orders(world, id).Select(o => o.Kind).ToArray())
			.IsEqual(new[] { SimCommandKind.Move, SimCommandKind.AttackMove, SimCommandKind.Hold });
		Run(world, 900);
		// Both legs done; the hold that closes the route stays active and the unit stands at B.
		var orders = Orders(world, id);
		AssertThat(orders.Count).IsEqual(1);
		AssertThat(orders[0].Kind).IsEqual(SimCommandKind.Hold);
		AssertThat(orders[0].State).IsEqual(OrderState.Active);
		AssertThat((Position(world, id) - B).Length < 1f).IsTrue();
	}

	[TestCase]
	public void HoldStopsTheUnitAndLastsUntilTheNextOrder()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.Move(id, Far), SimCommand.Move(id, B, OrderPolicy.Append) });
		Run(world, 20);
		Events(world);
		world.SubmitCommands(new[] { SimCommand.Hold(new[] { id }) });
		Run(world, 60);
		var held = Position(world, id);
		Run(world, 300);
		AssertThat((Position(world, id) - held).Length < 0.01f).IsTrue();
		AssertThat(world.GetSnapshot().Velocities[0].Length < 0.01f).IsTrue();
		var events = Events(world);
		AssertThat(events.Count(e => e.Kind == OrderEventKind.Cancelled && e.Reason == OrderReasons.Replaced)).IsEqual(2);
		AssertThat(events.Any(e => e.Kind == OrderEventKind.Completed)).IsFalse();
		AssertThat(Orders(world, id).Single().Kind).IsEqual(SimCommandKind.Hold);
		// The next order ends the hold, even when it is appended (Shift).
		world.SubmitCommands(new[] { SimCommand.Move(id, A, OrderPolicy.Append) });
		Run(world, 400);
		events = Events(world);
		AssertThat(events.Any(e => e.Kind == OrderEventKind.Completed && e.Command == SimCommandKind.Hold)).IsTrue();
		AssertThat((Position(world, id) - A).Length < 1f).IsTrue();
	}

	[TestCase]
	public void StopCancelsAHold()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.Hold(new[] { id }) });
		world.Step();
		world.SubmitCommands(new[] { SimCommand.Stop(id) });
		world.Step();
		AssertThat(Orders(world, id).Count).IsEqual(0);
		AssertThat(Events(world).Any(e => e.Kind == OrderEventKind.Cancelled && e.Command == SimCommandKind.Hold && e.Reason == OrderReasons.Stopped)).IsTrue();
	}

	[TestCase]
	public void EngageSuspendsTheAttackMoveAndResumeGoesOnFromWhereTheUnitStands()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.AttackMove(new[] { id }, Far) });
		Run(world, 30);
		var engagedAt = Position(world, id);
		world.SubmitCommands(new[] { SimCommand.Engage(new[] { id }, new Vec2(engagedAt.X, 8f)) });
		Run(world, 400);
		// The unit chased to the engage point and the order is still active: an engagement never completes it.
		AssertThat((Position(world, id) - new Vec2(engagedAt.X, 8f)).Length < 1f).IsTrue();
		var orders = Orders(world, id);
		AssertThat(orders.Single().Kind).IsEqual(SimCommandKind.AttackMove);
		AssertThat(orders.Single().State).IsEqual(OrderState.Active);
		AssertThat(Events(world).Any(e => e.Kind is OrderEventKind.Completed or OrderEventKind.Failed)).IsFalse();
		world.SubmitCommands(new[] { SimCommand.Resume(new[] { id }) });
		var resumedFrom = Position(world, id);
		world.Step();
		world.Step();
		// It heads for the destination from where it stands, not back to where it left the route.
		var heading = Position(world, id) - resumedFrom;
		var toFar = Far - resumedFrom;
		AssertThat(heading.X * toFar.X + heading.Y * toFar.Y > 0f).IsTrue();
		Run(world, 900);
		AssertThat((Position(world, id) - Far).Length < 1f).IsTrue();
		AssertThat(Orders(world, id).Count).IsEqual(0);
	}

	[TestCase]
	public void EngageNeedsAnActiveAttackMove()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.Move(id, Far) });
		world.Step();
		Events(world);
		world.SubmitCommands(new[] { SimCommand.Engage(new[] { id }, Start) });
		world.Step();
		var rejected = Events(world).Single(e => e.Kind == OrderEventKind.Rejected);
		AssertThat(rejected.Reason).IsEqual(OrderReasons.NotAttackMoving);
		AssertThat(world.RejectedCommands).IsEqual(1);
		// A resume of a unit that is not engaged changes nothing.
		world.SubmitCommands(new[] { SimCommand.Resume(new[] { id }) });
		world.Step();
		AssertThat(Events(world).Count).IsEqual(0);
		AssertThat(Orders(world, id).Single().Kind).IsEqual(SimCommandKind.Move);
	}

	[TestCase]
	public void ANewOrderEndsTheEngagement()
	{
		var (world, id) = One();
		world.SubmitCommands(new[] { SimCommand.AttackMove(new[] { id }, Far) });
		Run(world, 10);
		world.SubmitCommands(new[] { SimCommand.Engage(new[] { id }, Position(world, id)) });
		Run(world, 10);
		world.SubmitCommands(new[] { SimCommand.Move(id, A) });
		Run(world, 400);
		AssertThat((Position(world, id) - A).Length < 1f).IsTrue();
		AssertThat(Orders(world, id).Count).IsEqual(0);
	}

	[TestCase]
	public void TheCommandLogKeepsTheNewKinds()
	{
		var id = new EntityId(3, 1);
		var log = new CommandLog();
		log.Record(0, new[]
		{
			SimCommand.AttackMove(new[] { id }, A, OrderPolicy.Append), SimCommand.Hold(new[] { id }, OrderPolicy.Append),
			SimCommand.Engage(new[] { id }, B), SimCommand.Resume(new[] { id }),
		});
		var parsed = CommandLog.Parse(log.Serialize());
		AssertThat(parsed.Batches[0].Commands.Select(c => (c.Kind, c.Policy, c.Target)).ToArray()).IsEqual(new[]
		{
			(SimCommandKind.AttackMove, OrderPolicy.Append, A), (SimCommandKind.Hold, OrderPolicy.Append, Vec2.Zero),
			(SimCommandKind.Engage, OrderPolicy.Replace, B), (SimCommandKind.Resume, OrderPolicy.Replace, Vec2.Zero),
		});
	}

	// --- acquisition order modes ---

	private sealed class Table
	{
		public readonly SpatialHash Index = new(4f);
		public readonly AreaTargetTable Targets = new();
		public readonly TargetAcquisition Acquisition;

		public Table()
		{
			Acquisition = new TargetAcquisition(Index, Targets, TeamVisibility.All) { ScanIntervalTicks = 1 };
		}

		public EntityId Add(uint index, Vec2 at, int team)
		{
			var id = new EntityId(index, 1);
			Set(id, at, team, true);
			return id;
		}

		public void Set(EntityId id, Vec2 at, int team, bool alive)
		{
			Targets.Set(id, new TargetState(at, 0f, team, alive));
			Index.Set(id.ToGodot(), at.X, at.Y);
		}

		public StanceDecision Update(UnitStanceState unit, Vec2 at, ulong tick = 0) =>
			Acquisition.Update(unit, new AttackerState(at, 0f, Blue), Rifle, tick);
	}

	[TestCase]
	public void AnAttackMoveAcquiresWhateverTheStance()
	{
		var table = new Table();
		var unit = table.Add(1, Start, Blue);
		var enemy = table.Add(2, new Vec2(4f, 0f), Red);
		var state = new UnitStanceState(unit, UnitStance.Passive);
		AssertThat(table.Update(state, Start).Action).IsEqual(StanceAction.Idle);
		state.OrderMode = UnitOrderMode.AttackMove;
		var decision = table.Update(state, Start);
		AssertThat(decision.Action).IsEqual(StanceAction.Attack);
		AssertThat(decision.Target).IsEqual(enemy);
		// The order ends: the passive stance is back.
		state.OrderMode = UnitOrderMode.None;
		AssertThat(state.Stance).IsEqual(UnitStance.Passive);
		AssertThat(table.Update(state, Start).Action).IsEqual(StanceAction.Idle);
	}

	[TestCase]
	public void AnAttackMoveMeasuresItsLeashFromWhereItLeftTheRouteAndNeverReturns()
	{
		var table = new Table();
		var unit = table.Add(1, Start, Blue);
		var state = new UnitStanceState(unit) { AcquisitionRadius = 8f, Leash = 4f, OrderMode = UnitOrderMode.AttackMove };
		// Walking the route with nothing around: the anchor follows the unit.
		AssertThat(table.Update(state, Start).Action).IsEqual(StanceAction.Idle);
		var onRoute = new Vec2(30f, 0f);
		AssertThat(table.Update(state, onRoute).Action).IsEqual(StanceAction.Idle);
		AssertThat(state.Anchor == onRoute).IsTrue();
		// An enemy 7 away, out of weapon range: chase it.
		var enemy = table.Add(2, new Vec2(37f, 0f), Red);
		AssertThat(table.Update(state, onRoute).Action).IsEqual(StanceAction.Chase);
		// It runs beyond the leash (4 + 5 from where the unit left the route): dropped, and Idle, not Return.
		table.Set(enemy, new Vec2(45f, 0f), Red, true);
		var dropped = table.Update(state, new Vec2(33f, 0f));
		AssertThat(dropped.Action).IsEqual(StanceAction.Idle);
		AssertThat(state.Returning).IsFalse();
	}

	[TestCase]
	public void AHoldOrderFiresInRangeAndNeverChases()
	{
		var table = new Table();
		var unit = table.Add(1, Start, Blue);
		var state = new UnitStanceState(unit) { AcquisitionRadius = 10f, Leash = 10f, OrderMode = UnitOrderMode.Hold };
		var enemy = table.Add(2, new Vec2(8f, 0f), Red);
		AssertThat(table.Update(state, Start).Action).IsEqual(StanceAction.Idle);
		table.Set(enemy, new Vec2(4f, 0f), Red, true);
		AssertThat(table.Update(state, Start).Action).IsEqual(StanceAction.Attack);
		table.Set(enemy, new Vec2(8f, 0f), Red, true);
		AssertThat(table.Update(state, Start).Action).IsEqual(StanceAction.Idle);
		AssertThat(state.Stance).IsEqual(UnitStance.Aggressive);
	}

	// --- the driver against a world ---

	private sealed class Battle
	{
		public readonly SimulationWorld World;
		public readonly AreaTargetTable Targets = new();
		public readonly AttackMoveDriver Driver;
		public readonly EntityId Attacker;
		public readonly EntityId Enemy;
		public readonly List<ulong> Hashes = new();
		public bool EnemyAlive = true;
		public int Shots;
		public int EngagedTicks;
		public int RemainingHits;

		public Battle(int hitsToKill, CommandLog? log = null)
		{
			World = new SimulationWorld { Log = log };
			var ids = World.CreateUnits(new[] { Start, EnemyAt });
			Attacker = ids[0];
			Enemy = ids[1];
			World.SetTeam(Enemy, Red);
			RemainingHits = hitsToKill;
			var acquisition = new TargetAcquisition(World.SpatialIndex, Targets, TeamVisibility.All) { ScanIntervalTicks = 1 };
			Driver = new AttackMoveDriver(World, acquisition);
			Driver.Track(Attacker, Rifle, new UnitStanceState(Attacker) { AcquisitionRadius = 8f, Leash = 6f });
			World.SubmitCommands(new[] { SimCommand.AttackMove(new[] { Attacker }, Far) });
		}

		public void Tick()
		{
			World.Step();
			Hashes.Add(World.ComputeStateHash());
			Targets.Clear();
			foreach (var id in new[] { Attacker, Enemy })
			{
				World.TryGetPosition(id, out var at);
				World.TryGetTeam(id, out var team);
				Targets.Set(id, new TargetState(at, 0f, team, id != Enemy || EnemyAlive));
			}
			foreach (var d in Driver.Step())
			{
				if (d.Unit == Attacker && d.Decision.Action == StanceAction.Attack)
				{
					Shots++;
					if (--RemainingHits == 0)
					{
						EnemyAlive = false;
					}
				}
			}
			if (Driver.IsEngaged(Attacker))
			{
				EngagedTicks++;
			}
		}
	}

	[TestCase]
	public void TheDriverEngagesAnEnemyOnTheWayThenFinishesTheRoute()
	{
		var battle = new Battle(hitsToKill: 30);
		var closest = float.MaxValue;
		for (var i = 0; i < 1500; i++)
		{
			battle.Tick();
			if (battle.Driver.IsEngaged(battle.Attacker))
			{
				closest = System.Math.Min(closest, (Position(battle.World, battle.Attacker) - EnemyAt).Length);
			}
		}
		AssertThat(battle.Shots).IsEqual(30);
		AssertThat(battle.EnemyAlive).IsFalse();
		AssertThat(battle.EngagedTicks >= 30).IsTrue();
		// It stood within weapon range to fire (it did not walk into the enemy), then went on and arrived.
		AssertThat(closest <= Rifle.Range + 0.5f).IsTrue();
		AssertThat(battle.Driver.IsEngaged(battle.Attacker)).IsFalse();
		AssertThat((Position(battle.World, battle.Attacker) - Far).Length < 1f).IsTrue();
		AssertThat(Orders(battle.World, battle.Attacker).Count).IsEqual(0);
	}

	[TestCase]
	public void AHoldOrderTakesOverTheDriversUnit()
	{
		var battle = new Battle(hitsToKill: 1000);
		battle.World.SubmitCommands(new[] { SimCommand.Hold(new[] { battle.Attacker }) });
		for (var i = 0; i < 300; i++)
		{
			battle.Tick();
		}
		// It holds at the start, 20 away: no engagement, no chase, no shot; the enemy is out of range.
		AssertThat(battle.Driver.GetState(battle.Attacker)!.OrderMode).IsEqual(UnitOrderMode.Hold);
		AssertThat(battle.EngagedTicks).IsEqual(0);
		AssertThat(battle.Shots).IsEqual(0);
		AssertThat(Position(battle.World, battle.Attacker).Length < 1f).IsTrue();
	}

	[TestCase]
	public void AReplayOfTheLogRepeatsTheEngagementWithoutAcquisition()
	{
		var log = new CommandLog();
		var battle = new Battle(hitsToKill: 30, log);
		for (var i = 0; i < 900; i++)
		{
			battle.Tick();
		}
		AssertThat(battle.Shots).IsEqual(30);
		AssertThat(log.Batches.SelectMany(b => b.Commands).Count(c => c.Kind == SimCommandKind.Engage) >= 1).IsTrue();
		AssertThat(log.Batches.SelectMany(b => b.Commands).Count(c => c.Kind == SimCommandKind.Resume)).IsEqual(1);
		var replayed = SimulationReplay.Run(new SimulationConfig(), new[] { Start, EnemyAt }, CommandLog.Parse(log.Serialize()), 900, out var world);
		AssertThat(replayed).IsEqual(battle.Hashes.ToArray());
		AssertThat((world.GetSnapshot().Positions[0] - Far).Length < 1f).IsTrue();
	}
}
