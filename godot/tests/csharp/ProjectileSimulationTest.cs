namespace Cohors.Tests;

using System.Collections.Generic;
using System.Numerics;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using static GdUnit4.Assertions;

/// <summary>
/// M6-03: projectile simulation (C-16): hit, miss, target death, timeout, shared targets, 2D/3D parity. #353: hits in
/// 3D against the target's height (aircraft at altitude, a shot under it, an arcing shell at impact), target layers
/// and determinism.
/// </summary>
[TestSuite]
public class ProjectileSimulationTest
{
	private sealed class Targets : IProjectileTargetView
	{
		public readonly Dictionary<EntityId, Vector3> Live = new();
		public readonly Dictionary<EntityId, TargetLayer> Layers = new();

		public bool TryGetTarget(EntityId target, out Vector3 position, out TargetLayer layer)
		{
			layer = Layers.TryGetValue(target, out var l) ? l : TargetLayer.Ground;
			return Live.TryGetValue(target, out position);
		}
	}

	private sealed class Sink : IProjectileDamageSink
	{
		public readonly List<(EntityId Target, int Amount, EntityId Source)> Calls = new();
		public readonly Dictionary<EntityId, int> Health = new();

		public int Apply(in DamageRequest request)
		{
			var (target, amount, source) = (request.Target, request.Amount, request.Attacker);
			AssertThat(request.Source).IsEqual(DamageSourceKind.Projectile);
			Calls.Add((target, amount, source));
			if (!Health.TryGetValue(target, out int hp)) return 0;
			int applied = System.Math.Min(hp, amount);
			Health[target] = hp - applied;
			return applied;
		}
	}

	private static readonly EntityId Attacker = new(1, 1);
	private static readonly EntityId Victim = new(2, 1);
	private static readonly ProjectileSpec Bolt = new(ProjectileMotion.Travelling, Speed: 10f, HitRadius: 0.5f, Lifetime: 5f, Damage: 7);

	private static (ProjectileSimulation Sim, Targets Targets, Sink Sink) Make(Vector3 targetAt)
	{
		var targets = new Targets();
		targets.Live[Victim] = targetAt;
		var sink = new Sink();
		sink.Health[Victim] = 100;
		return (new ProjectileSimulation(targets, sink), targets, sink);
	}

	[TestCase]
	public void TravellingProjectileDamagesOnlyOnHit()
	{
		var (sim, _, sink) = Make(new Vector3(10, 0, 0));
		sim.Spawn(Bolt, Vector3.Zero, Victim, Attacker);
		for (int i = 0; i < 9; i++) sim.Step(0.1f); // 9 units travelled, 1 left: inside the hit radius only next step
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.Count).IsEqual(1);
		sim.Step(0.1f);
		AssertThat(sim.Count).IsEqual(0);
		AssertThat(sink.Calls.Count).IsEqual(1);
		AssertThat(sink.Calls[0]).IsEqual((Victim, 7, Attacker));
		AssertThat(sim.Events.Count).IsEqual(1);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.Hit);
		AssertThat(sim.Events[0].Applied).IsEqual(7);
	}

	[TestCase]
	public void TargetDyingInFlightCleansUpWithoutDamage()
	{
		var (sim, targets, sink) = Make(new Vector3(10, 0, 0));
		sim.Spawn(Bolt, Vector3.Zero, Victim, Attacker);
		sim.Step(0.1f);
		targets.Live.Remove(Victim);
		sim.Step(0.1f);
		AssertThat(sim.Count).IsEqual(0);
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.TargetLost);
		AssertThat(sim.Events[0].Applied).IsEqual(0);
	}

	[TestCase]
	public void TimeoutCleansUpAndReportsWithoutDamage()
	{
		var (sim, _, sink) = Make(new Vector3(1000, 0, 0));
		sim.Spawn(Bolt with { Lifetime = 0.5f }, Vector3.Zero, Victim, Attacker);
		for (int i = 0; i < 4; i++) sim.Step(0.1f);
		AssertThat(sim.Count).IsEqual(1);
		sim.Step(0.1f);
		AssertThat(sim.Count).IsEqual(0);
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.Events.Count).IsEqual(1);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.Timeout);
	}

	[TestCase]
	public void MissWhenTargetMovesAwayFasterThanTheProjectile()
	{
		var (sim, targets, sink) = Make(new Vector3(5, 0, 0));
		sim.Spawn(Bolt with { Lifetime = 1f }, Vector3.Zero, Victim, Attacker);
		for (int i = 0; i < 10; i++)
		{
			targets.Live[Victim] += new Vector3(2f, 0, 0); // 20 u/s versus 10 u/s
			sim.Step(0.1f);
		}
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.Timeout);
	}

	[TestCase]
	public void FastProjectileDoesNotTunnelThroughTheTarget()
	{
		var (sim, _, sink) = Make(new Vector3(10, 0, 0));
		sim.Spawn(Bolt with { Speed = 1000f }, Vector3.Zero, Victim, Attacker);
		sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(1);
	}

	[TestCase]
	public void InstantProjectileResolvesOnItsFirstStep()
	{
		var (sim, _, sink) = Make(new Vector3(500, 0, 500));
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Instant, 0f, 0f, 0f, 9), Vector3.Zero, Victim, Attacker);
		AssertThat(sink.Calls.Count).IsEqual(0); // spawning never applies damage
		sim.Step(0.033f);
		AssertThat(sink.Calls.Count).IsEqual(1);
		AssertThat(sink.Health[Victim]).IsEqual(91);
	}

	[TestCase]
	public void ArcingProjectilePeaksMidFlightAndLandsOnTheTarget()
	{
		var (sim, _, sink) = Make(new Vector3(10, 0, 0));
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Arcing, 10f, 0.5f, 5f, 7, ArcHeight: 4f), Vector3.Zero, Victim, Attacker);
		for (int i = 0; i < 5; i++) sim.Step(0.1f); // 5 units: halfway
		AssertThat(sim.States[0].Position.Y).IsEqualApprox(4f, 0.05f);
		for (int i = 0; i < 4; i++) sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(0);
		sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(1);
		AssertThat(sim.Events[0].Position.Y).IsEqual(0f); // lands on the target
	}

	[TestCase]
	public void ManyProjectilesShareOneTargetReference()
	{
		var (sim, targets, sink) = Make(new Vector3(5, 0, 0));
		for (int i = 0; i < 3; i++) sim.Spawn(Bolt, Vector3.Zero, Victim, Attacker);
		sim.Step(0.1f);
		targets.Live[Victim] = new Vector3(5, 0, 3); // one move is seen by every projectile
		AssertThat(sim.States.Count).IsEqual(3);
		for (int i = 0; i < 10; i++) sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(3);
		AssertThat(sink.Health[Victim]).IsEqual(100 - 21);
		AssertThat(sim.Count).IsEqual(0);
	}

	private sealed class CancellingSink : IProjectileDamageSink
	{
		public ProjectileSimulation? Sim;
		public EntityId Cancel;
		public EntityId? Also;

		public int Apply(in DamageRequest request)
		{
			Sim!.Cancel(Cancel);
			if (Also is { } also) Sim.Cancel(also);
			return request.Amount;
		}
	}

	[TestCase]
	public void SinkCancellingDuringAHitDoesNotCorruptTheStep()
	{
		var targets = new Targets();
		targets.Live[Victim] = new Vector3(1, 0, 0);
		var sink = new CancellingSink();
		var sim = new ProjectileSimulation(targets, sink);
		sink.Sim = sim;
		var first = sim.Spawn(Bolt, Vector3.Zero, Victim, Attacker);
		var second = sim.Spawn(Bolt, new Vector3(0, 0, 50), Victim, Attacker);
		sink.Cancel = first;
		sim.Step(0.1f);
		AssertThat(sim.Events.Count).IsEqual(1);
		AssertThat(sim.Count).IsEqual(1);
		AssertThat(sim.States[0].Id == second).IsTrue();
	}

	[TestCase]
	public void SinkCancellingEarlierAndCurrentProjectilesStillAdvancesTheRest()
	{
		var targets = new Targets();
		targets.Live[Victim] = new Vector3(1, 0, 0);
		var sink = new CancellingSink();
		var sim = new ProjectileSimulation(targets, sink);
		sink.Sim = sim;
		var far = new Vector3(0, 0, 50);
		var a = sim.Spawn(Bolt, far, Victim, Attacker);
		var b = sim.Spawn(Bolt, Vector3.Zero, Victim, Attacker);
		var c = sim.Spawn(Bolt, far, Victim, Attacker);
		sink.Cancel = a;
		sink.Also = b;
		sim.Step(0.1f);
		AssertThat(sim.Count).IsEqual(1);
		AssertThat(sim.States[0].Id == c).IsTrue();
		AssertThat(sim.States[0].Position != sim.States[0].PreviousPosition).IsTrue();
	}

	// #467: a suppression handler (a threshold signal) that steps the simulation again, once.
	private sealed class SteppingSuppression : ISuppressionSink
	{
		public ProjectileSimulation? Sim;
		public bool Stepped;
		public readonly List<FireReport> Reports = new();

		public void Report(in FireReport report)
		{
			Reports.Add(report);
			if (!Stepped)
			{
				Stepped = true;
				Sim!.Step(0.1f);
			}
		}
	}

	[TestCase]
	public void ASuppressionHandlerThatStepsAgainDoesNotBreakTheStep()
	{
		var (sim, targets, sink) = Make(new Vector3(1, 0, 0));
		var suppression = new SteppingSuppression { Sim = sim };
		sim.Suppression = suppression;
		var other = new EntityId(3, 1);
		targets.Live[other] = new Vector3(0, 0, 1);
		var suppressing = Bolt with { Suppression = 0.3f };
		sim.Spawn(suppressing, new Vector3(0.9f, 0, 0), Victim, Attacker);  // hits this step
		sim.Spawn(suppressing, new Vector3(0, 0, 0.9f), other, Attacker);  // hits this step
		var late = sim.Spawn(suppressing, new Vector3(0, 0, 20), Victim, Attacker);  // still flying
		sim.Step(0.1f);
		// Both hits once each, in order; the nested step moved the late one, which is still live.
		AssertThat(sink.Calls.Count).IsEqual(2);
		AssertThat(suppression.Reports.Count).IsEqual(2);
		AssertThat(suppression.Reports[0].Target == Victim).IsTrue();
		AssertThat(suppression.Reports[1].Target == other).IsTrue();
		AssertThat(sim.Events.Count).IsEqual(2);
		AssertThat(sim.Count).IsEqual(1);
		AssertThat(sim.States.Count).IsEqual(1);
		AssertThat(sim.States[0].Id == late).IsTrue();
		AssertThat(sim.States[0].Position.Z).IsEqualApprox(20f - 2f, 0.01f);  // moved by both steps
	}

	// #467: a damage sink that steps the simulation again from inside a hit.
	private sealed class SteppingSink : IProjectileDamageSink
	{
		public ProjectileSimulation? Sim;
		public int Calls;

		public int Apply(in DamageRequest request)
		{
			if (++Calls == 1)
			{
				Sim!.Step(0.1f);
			}
			return request.Amount;
		}
	}

	[TestCase]
	public void ADamageSinkThatStepsAgainHitsOnceAndAdvancesTheRest()
	{
		var targets = new Targets();
		targets.Live[Victim] = new Vector3(1, 0, 0);
		var sink = new SteppingSink();
		var sim = new ProjectileSimulation(targets, sink);
		sink.Sim = sim;
		var reports = new SteppingSuppression { Stepped = true };
		sim.Suppression = reports;
		sim.Spawn(Bolt with { Suppression = 0.2f }, new Vector3(0.9f, 0, 0), Victim, Attacker);  // hits; its sink steps
		var late = sim.Spawn(Bolt with { Suppression = 0.2f }, new Vector3(0, 0, 20), Victim, Attacker);
		sim.Step(0.1f);
		AssertThat(sink.Calls).IsEqual(1);  // the nested step does not hit again with the projectile being resolved
		AssertThat(sim.Events.Count).IsEqual(1);
		AssertThat(reports.Reports.Count).IsEqual(1);
		AssertThat(sim.Count).IsEqual(1);
		AssertThat(sim.States[0].Id == late).IsTrue();
		// Advanced by both steps, once each.
		AssertThat(sim.States[0].Position.Z).IsEqualApprox(20f - 2f, 0.01f);
	}

	// Throws on its first report only.
	private sealed class ThrowingSuppression : ISuppressionSink
	{
		public int Reports;

		public void Report(in FireReport report)
		{
			if (++Reports == 1)
			{
				throw new System.InvalidOperationException("handler failed");
			}
		}
	}

	// Throws on its first hit only.
	private sealed class ThrowingSink : IProjectileDamageSink
	{
		public int Calls;

		public int Apply(in DamageRequest request) =>
			++Calls == 1 ? throw new System.InvalidOperationException("sink failed") : request.Amount;
	}

	[TestCase]
	public void AThrowingSuppressionSinkStillRebuildsTheStatesAndTheOtherReportsGoOut()
	{
		var (sim, _, sink) = Make(new Vector3(1, 0, 0));
		var suppression = new ThrowingSuppression();
		sim.Suppression = suppression;
		sim.Spawn(Bolt with { Suppression = 0.3f }, new Vector3(0.9f, 0, 0), Victim, Attacker);
		sim.Spawn(Bolt with { Suppression = 0.3f }, new Vector3(0.8f, 0, 0), Victim, Attacker);
		var late = sim.Spawn(Bolt, new Vector3(0, 0, 20), Victim, Attacker);
		bool threw = false;
		try
		{
			sim.Step(0.1f);
		}
		catch (System.InvalidOperationException)
		{
			threw = true;
		}
		AssertThat(threw).IsTrue();
		AssertThat(sink.Calls.Count).IsEqual(2);  // every projectile advanced before the reports went out
		AssertThat(suppression.Reports).IsEqual(2);  // the first report threw; the second still went out
		AssertThat(sim.Count).IsEqual(1);
		AssertThat(sim.States.Count).IsEqual(1);
		AssertThat(sim.States[0].Id == late).IsTrue();
		// Nothing is sent twice: the next step sends no report, to the old sink or the new one.
		var next = new SteppingSuppression { Stepped = true };
		sim.Suppression = next;
		sim.Step(0.1f);
		AssertThat(suppression.Reports).IsEqual(2);
		AssertThat(next.Reports.Count).IsEqual(0);
		AssertThat(sim.States[0].Position.Z).IsEqualApprox(20f - 2f, 0.01f);
	}

	[TestCase]
	public void AThrowingDamageSinkStillRebuildsTheStatesAndKeepsTheReports()
	{
		var targets = new Targets();
		targets.Live[Victim] = new Vector3(1, 0, 0);
		var damage = new ThrowingSink();
		var sim = new ProjectileSimulation(targets, damage);
		var reports = new SteppingSuppression { Stepped = true };
		sim.Suppression = reports;
		sim.Spawn(Bolt with { Suppression = 0.3f }, Vector3.Zero, new EntityId(3, 1), Attacker);  // its target is gone: retired first
		var hit = sim.Spawn(Bolt with { Suppression = 0.3f }, new Vector3(0.9f, 0, 0), Victim, Attacker);  // its hit throws
		bool threw = false;
		try
		{
			sim.Step(0.1f);
		}
		catch (System.InvalidOperationException)
		{
			threw = true;
		}
		AssertThat(threw).IsTrue();
		// The lost one is gone from the states too; the failed hit stays live, to resolve again.
		AssertThat(sim.Count).IsEqual(1);
		AssertThat(sim.States.Count).IsEqual(1);
		AssertThat(sim.States[0].Id == hit).IsTrue();
		AssertThat(reports.Reports.Count).IsEqual(0);
		// The lost one's report waits for the next send: it goes out first, then the hit's.
		sim.Step(0.1f);
		AssertThat(damage.Calls).IsEqual(2);
		AssertThat(sim.Count).IsEqual(0);
		AssertThat(reports.Reports.Count).IsEqual(2);
		AssertThat(reports.Reports[0].Target == EntityId.Invalid).IsTrue();
		AssertThat(reports.Reports[1].Target == Victim).IsTrue();
	}

	// #467 review: switches the suppression sink when it resolves a hit.
	private sealed class SwitchingSink : IProjectileDamageSink
	{
		public ProjectileSimulation? Sim;
		public ISuppressionSink? Next;

		public int Apply(in DamageRequest request)
		{
			Sim!.Suppression = Next;
			return request.Amount;
		}
	}

	[TestCase]
	public void AReportGoesToTheSinkSetWhenItsProjectileEnded()
	{
		var targets = new Targets();
		targets.Live[Victim] = new Vector3(1, 0, 0);
		var sink = new SwitchingSink();
		var sim = new ProjectileSimulation(targets, sink);
		var first = new SteppingSuppression { Stepped = true };
		var second = new SteppingSuppression { Stepped = true };
		sink.Sim = sim;
		sink.Next = second;
		sim.Suppression = first;
		sim.Spawn(Bolt with { Suppression = 0.3f }, Vector3.Zero, new EntityId(3, 1), Attacker);  // lost: ends first
		sim.Spawn(Bolt with { Suppression = 0.3f }, new Vector3(0.9f, 0, 0), Victim, Attacker);  // its hit switches the sink
		sim.Step(0.1f);
		AssertThat(first.Reports.Count).IsEqual(1);
		AssertThat(first.Reports[0].Target == EntityId.Invalid).IsTrue();
		AssertThat(second.Reports.Count).IsEqual(1);
		AssertThat(second.Reports[0].Target == Victim).IsTrue();
	}

	// #467 review: steps again on the first hit and catches what that step throws; the second hit (inside it) throws once.
	private sealed class CatchingSink : IProjectileDamageSink
	{
		public ProjectileSimulation? Sim;
		public int Calls;

		public int Apply(in DamageRequest request)
		{
			Calls++;
			if (Calls == 1)
			{
				try
				{
					Sim!.Step(0.1f);
				}
				catch (System.InvalidOperationException)
				{
				}
			}
			else if (Calls == 2)
			{
				throw new System.InvalidOperationException("sink failed once");
			}
			return request.Amount;
		}
	}

	[TestCase]
	public void ACaughtNestedStepFailureKeepsEveryReport()
	{
		var targets = new Targets();
		targets.Live[Victim] = new Vector3(1, 0, 0);
		var sink = new CatchingSink();
		var sim = new ProjectileSimulation(targets, sink);
		sink.Sim = sim;
		var reports = new SteppingSuppression { Stepped = true };
		sim.Suppression = reports;
		var gone = new EntityId(3, 1);
		var outerLost = new Vector3(0, 0, 5);
		var nestedLost = new Vector3(0, 0, 7);
		sim.Spawn(Bolt with { Suppression = 0.3f }, outerLost, gone, Attacker);  // lost in the outer step: queued first
		sim.Spawn(Bolt with { Suppression = 0.3f }, new Vector3(0.9f, 0, 0), Victim, Attacker);  // hits; its sink steps
		sim.Spawn(Bolt with { Suppression = 0.3f }, nestedLost, gone, Attacker);  // lost in the nested step
		sim.Spawn(Bolt, new Vector3(0.8f, 0, 0), Victim, Attacker);  // throws in the nested step, hits in the outer one
		sim.Step(0.1f);
		AssertThat(sink.Calls).IsEqual(3);
		AssertThat(sim.Count).IsEqual(0);
		// Every ended projectile reports once, in the order they ended: the outer step's report queued before the
		// nested failure, the nested step's, then the outer hit's.
		AssertThat(reports.Reports.Count).IsEqual(3);
		AssertThat(reports.Reports[0].Impact).IsEqual(outerLost);
		AssertThat(reports.Reports[1].Impact).IsEqual(nestedLost);
		AssertThat(reports.Reports[2].Target == Victim).IsTrue();
	}

	[TestCase]
	public void CancelRemovesAProjectileSilently()
	{
		var (sim, _, sink) = Make(new Vector3(10, 0, 0));
		var id = sim.Spawn(Bolt, Vector3.Zero, Victim, Attacker);
		AssertThat(sim.Cancel(id)).IsTrue();
		AssertThat(sim.Cancel(id)).IsFalse();
		sim.Step(1f);
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.Events.Count).IsEqual(0);
	}

	[TestCase]
	public void TwoDAndThreeDWorldsResolveIdentically()
	{
		// 2D: everything at height 0. 3D: the same scenario raised by one height, so only Y differs.
		var log2 = Run(heightOffset: 0f);
		var log3 = Run(heightOffset: 3.5f);
		AssertThat(log3.Count).IsEqual(log2.Count);
		for (int i = 0; i < log2.Count; i++)
		{
			AssertThat(log3[i].Outcome).IsEqual(log2[i].Outcome);
			AssertThat(log3[i].Applied).IsEqual(log2[i].Applied);
			AssertThat(log3[i].Position.X).IsEqual(log2[i].Position.X);
			AssertThat(log3[i].Position.Z).IsEqual(log2[i].Position.Z);
		}
		AssertThat(log2.Count).IsEqual(3);
	}

	[TestCase]
	public void TravellingProjectileClimbsToHitAnAircraftAtAltitude()
	{
		var (sim, _, sink) = Make(new Vector3(10, 8, 0)); // 12.8 units away in 3D, 10 on the ground
		sim.Spawn(Bolt, Vector3.Zero, Victim, Attacker);
		for (int i = 0; i < 5; i++) sim.Step(0.1f);
		AssertThat(sim.States[0].Position.Y).IsEqualApprox(5f * 8f / 12.806f, 0.01f); // moves along the 3D line
		for (int i = 0; i < 7; i++) sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(0); // on the ground plane it would have hit at step 10
		sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(1);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.Hit);
		AssertThat(sim.Events[0].Position).IsEqual(new Vector3(10, 8, 0));
	}

	[TestCase]
	public void ShotUnderAnAircraftDoesNotHitIt()
	{
		// The aircraft is 8 units up, within the hit radius on the ground plane: the shot is under it, not on it.
		var (sim, _, sink) = Make(new Vector3(0.3f, 8, 0));
		sim.Spawn(Bolt with { Lifetime = 0.5f }, Vector3.Zero, Victim, Attacker);
		sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.Count).IsEqual(1);
		for (int i = 0; i < 4; i++) sim.Step(0.1f); // climbs 5 of the 8 units before its lifetime runs out
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.Events.Count).IsEqual(1);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.Timeout);
		AssertThat(sim.Events[0].Position.Y).IsEqualApprox(5f, 0.01f);

		// The same shot at a ground target on that spot hits at once.
		var (ground, _, groundSink) = Make(new Vector3(0.3f, 0, 0));
		ground.Spawn(Bolt with { Lifetime = 0.5f }, Vector3.Zero, Victim, Attacker);
		ground.Step(0.1f);
		AssertThat(groundSink.Calls.Count).IsEqual(1);
	}

	[TestCase]
	public void ArcingShellHitsOnlyAtImpact()
	{
		// A wide hit radius: on the ground plane the shell would hit on step 9, while it is still high on its arc.
		var (sim, _, sink) = Make(new Vector3(10, 0, 0));
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Arcing, 10f, 1.5f, 5f, 7, ArcHeight: 5f), Vector3.Zero, Victim, Attacker);
		for (int i = 0; i < 9; i++) sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.States[0].Position.X).IsEqualApprox(9f, 0.001f); // 1 unit out on the ground ...
		AssertThat(sim.States[0].Position.Y).IsEqualApprox(1.8f, 0.01f); // ... but 2.06 away in 3D, outside the radius
		sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(1);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.Hit);
		AssertThat(sim.Events[0].Position).IsEqual(new Vector3(10, 0, 0));
	}

	[TestCase]
	public void ArcingShellComesDownOnATargetAtItsHeight()
	{
		// Launched from a 6-unit cliff at a target 2 units up: the arc ends at the target's height.
		var (sim, _, sink) = Make(new Vector3(10, 2, 0));
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Arcing, 10f, 0.5f, 5f, 7, ArcHeight: 4f), new Vector3(0, 6, 0), Victim, Attacker);
		for (int i = 0; i < 5; i++) sim.Step(0.1f);
		AssertThat(sim.States[0].Position.Y).IsEqualApprox(4f + 4f, 0.05f); // halfway down the line, plus the peak
		for (int i = 0; i < 5; i++) sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(1);
		AssertThat(sim.Events[0].Position.Y).IsEqual(2f);
	}

	[TestCase]
	public void TargetOutsideTheProjectileLayersIsNotDamaged()
	{
		var (sim, targets, sink) = Make(new Vector3(5, 8, 0));
		targets.Layers[Victim] = TargetLayer.Air;
		var groundOnly = Bolt with { TargetLayers = TargetLayerMask.Ground | TargetLayerMask.Water };
		sim.Spawn(groundOnly, Vector3.Zero, Victim, Attacker);
		sim.Spawn(groundOnly with { Motion = ProjectileMotion.Instant }, Vector3.Zero, Victim, Attacker);
		sim.Spawn(Bolt with { TargetLayers = TargetLayerMask.Air }, Vector3.Zero, Victim, Attacker);
		sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.Events.Count).IsEqual(2);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.TargetLayer);
		AssertThat(sim.Events[1].Outcome).IsEqual(ProjectileOutcome.TargetLayer);
		AssertThat(sim.Count).IsEqual(1); // the anti-air one flies on
		for (int i = 0; i < 10; i++) sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(1);
	}

	[TestCase]
	public void TargetChangingLayerInFlightEndsTheProjectile()
	{
		var (sim, targets, sink) = Make(new Vector3(10, 0, 0));
		sim.Spawn(Bolt with { TargetLayers = TargetLayerMask.Ground }, Vector3.Zero, Victim, Attacker);
		sim.Step(0.1f);
		targets.Layers[Victim] = TargetLayer.Air; // took off
		targets.Live[Victim] = new Vector3(10, 4, 0);
		sim.Step(0.1f);
		AssertThat(sink.Calls.Count).IsEqual(0);
		AssertThat(sim.Count).IsEqual(0);
		AssertThat(sim.Events[0].Outcome).IsEqual(ProjectileOutcome.TargetLayer);
		AssertThat(sim.Events[0].Applied).IsEqual(0);
	}

	[TestCase]
	public void ThreeDResolutionIsDeterministic()
	{
		var first = RunInThreeD();
		var second = RunInThreeD();
		AssertThat(first.Count).IsGreater(0);
		AssertThat(second.Count).IsEqual(first.Count);
		for (int i = 0; i < first.Count; i++)
		{
			AssertThat(second[i].Equals(first[i])).IsTrue();
		}
	}

	// A climbing aircraft, a ground unit, an arcing shell from a cliff and a refused layer; returns every state and event.
	private static List<object> RunInThreeD()
	{
		var (sim, targets, _) = Make(new Vector3(12, 6, 3));
		targets.Layers[Victim] = TargetLayer.Air;
		var tank = new EntityId(3, 1);
		targets.Live[tank] = new Vector3(-9, 0, 4);
		sim.Spawn(Bolt with { TargetLayers = TargetLayerMask.Air }, Vector3.Zero, Victim, Attacker);
		sim.Spawn(Bolt with { TargetLayers = TargetLayerMask.Ground }, Vector3.Zero, Victim, Attacker);
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Arcing, 7f, 0.4f, 4f, 3, ArcHeight: 3f), new Vector3(0, 5, 0), tank, Attacker);
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Arcing, 9f, 0.4f, 4f, 3, ArcHeight: 1f), new Vector3(0, 1, 0), Victim, Attacker);
		var log = new List<object>();
		for (int i = 0; i < 120 && sim.Count > 0; i++)
		{
			targets.Live[Victim] += new Vector3(0.11f, 0.07f, -0.03f);
			targets.Live[tank] += new Vector3(0.05f, 0f, 0.02f);
			sim.Step(1f / 30f);
			foreach (var state in sim.States) log.Add(state);
			foreach (var e in sim.Events) log.Add(e);
			sim.ClearEvents();
		}
		return log;
	}

	private static List<ProjectileEvent> Run(float heightOffset)
	{
		var (sim, targets, _) = Make(new Vector3(8, heightOffset, 2));
		var other = new EntityId(3, 1);
		targets.Live[other] = new Vector3(-30, heightOffset, 0);
		sim.Spawn(Bolt, new Vector3(0, heightOffset, 0), Victim, Attacker);
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Arcing, 6f, 0.5f, 1f, 3, ArcHeight: 2f), new Vector3(0, heightOffset, 0), other, Attacker);
		sim.Spawn(new ProjectileSpec(ProjectileMotion.Instant, 0, 0, 0, 1), new Vector3(0, heightOffset, 0), Victim, Attacker);
		var log = new List<ProjectileEvent>();
		for (int i = 0; i < 100 && sim.Count > 0; i++)
		{
			targets.Live[Victim] += new Vector3(0.02f, 0, 0);
			sim.Step(0.05f);
			log.AddRange(sim.Events);
			sim.ClearEvents();
		}
		return log;
	}
}
