namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using Godot;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Gameplay;
using Cohors.Movement;
using Cohors.Navigation.Grid;
using Cohors.Vision;
using static GdUnit4.Assertions;

/// <summary>M9-02 follow-up (#268): targeting, vision, transport and garrison adapters over <see cref="ContainmentRegistry"/>.</summary>
[TestSuite]
[RequireGodotRuntime]
public class ContainmentAdaptersTest
{
	private static readonly EntityId Bunker = new(100, 1);
	private static readonly EntityId Truck = new(101, 1);
	private static readonly EntityId Attacker = new(1, 1);
	private static readonly EntityId Victim = new(2, 1);
	private static readonly EntityId Scout = new(3, 1);

	private sealed class Targets : ITargetSource
	{
		public readonly Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	private static ContainmentRegistry Registry()
	{
		var registry = new ContainmentRegistry();
		registry.RegisterContainer(Bunker, new ContainmentRules { Capacity = 4 });
		return registry;
	}

	[TestCase]
	public void ContainedTargetCannotBeAttackedUntilItExits()
	{
		var registry = Registry();
		var targets = new Targets();
		targets.States[Victim] = new TargetState(new Vec2(3f, 4f), 0f, 1, true);
		var damage = new DamageSystem();
		damage.Register(Victim, 10);
		var attacks = new AttackSystem(damage, new ContainmentTargetSource(targets, registry));
		var model = new AttackModel(new AttackProfile(10f, 4, 0f));
		var attacker = new AttackerState(new Vec2(0f, 0f), 0f, 0);

		registry.Enter(Bunker, Victim);
		AssertThat(attacks.TryAttack(Attacker, attacker, model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.TargetMissing);
		damage.TryGetModel(Victim, out var health);
		AssertThat(health.CurrentHealth).IsEqual(10);

		registry.Exit(Victim, new Vector3(3f, 4f, 0f));
		AssertThat(attacks.TryAttack(Attacker, attacker, model, AttackTarget.ForEntity(Victim))).IsEqual(AttackFailure.None);
		damage.TryGetModel(Victim, out health);
		AssertThat(health.CurrentHealth).IsEqual(6);
	}

	[TestCase]
	public void TargetSourcePassesSpatialEntitiesThrough()
	{
		var targets = new Targets();
		targets.States[Victim] = new TargetState(new Vec2(1f, 2f), 0f, 1, true);
		var source = new ContainmentTargetSource(targets, Registry());
		AssertThat(source.TryGetTarget(Victim, out var state)).IsTrue();
		AssertThat(state.Ground).IsEqual(new Vec2(1f, 2f));
		AssertThat(source.TryGetTarget(Scout, out _)).IsFalse();
	}

	private static (ContainmentRegistry Registry, ContainmentVisionBackend Vision) Vision()
	{
		var registry = Registry();
		var vision = new ContainmentVisionBackend(new GridVisionBackend(), registry);
		vision.Configure(new NavigationWorld(24, 24, 1f, 8), 2);
		return (registry, vision);
	}

	private static void Push(ContainmentVisionBackend vision)
	{
		vision.UpdateViewers(new[] { new VisionViewer(Scout, 0, 2.5f, 2.5f, 4f), new VisionViewer(Victim, 1, 12.5f, 12.5f, 3f) });
		vision.UpdateTargets(new[] { new VisionTarget(Victim, 12.5f, 12.5f), new VisionTarget(Attacker, 4.5f, 2.5f) });
	}

	[TestCase]
	public void ContainedTargetIsHiddenAndRevealedAgainAfterExit()
	{
		var (registry, vision) = Vision();
		// Team 0 sees the victim at (12, 12) through a second viewer next to it.
		vision.UpdateViewers(new[] { new VisionViewer(Scout, 0, 11.5f, 12.5f, 4f) });
		vision.UpdateTargets(new[] { new VisionTarget(Victim, 12.5f, 12.5f) });
		AssertThat(vision.Compute(1).EntityRevealed.Single().Entities).IsEqual(new[] { Victim });

		registry.Enter(Bunker, Victim);
		AssertThat(vision.IsEntityVisible(0, Victim)).IsFalse();
		// The host keeps pushing the occupant; the adapter drops it and the backend hides it.
		AssertThat(vision.UpdateTargets(new[] { new VisionTarget(Victim, 12.5f, 12.5f) })).IsEqual(0);
		AssertThat(vision.Compute(2).EntityHidden.Single().Entities).IsEqual(new[] { Victim });

		registry.Exit(Victim, new Vector3(12.5f, 12.5f, 0f));
		AssertThat(vision.UpdateTargets(new[] { new VisionTarget(Victim, 12.5f, 12.5f) })).IsEqual(1);
		AssertThat(vision.Compute(3).EntityRevealed.Single().Entities).IsEqual(new[] { Victim });
		AssertThat(vision.IsEntityVisible(0, Victim)).IsTrue();
	}

	[TestCase]
	public void TargetThatEntersWithoutAnotherPushIsRemovedOnCompute()
	{
		var (registry, vision) = Vision();
		vision.UpdateViewers(new[] { new VisionViewer(Scout, 0, 11.5f, 12.5f, 4f) });
		vision.UpdateTargets(new[] { new VisionTarget(Victim, 12.5f, 12.5f) });
		vision.Compute(1);
		registry.Enter(Bunker, Victim);
		AssertThat(vision.Compute(2).EntityHidden.Single().Entities).IsEqual(new[] { Victim });
	}

	[TestCase]
	public void ContainedViewerRevealsNothing()
	{
		var (registry, vision) = Vision();
		Push(vision);
		vision.Compute(1);
		AssertThat(vision.IsVisible(0, new CellCoord(2, 2))).IsTrue();

		registry.Enter(Bunker, Scout);
		vision.Compute(2);
		AssertThat(vision.IsVisible(0, new CellCoord(2, 2))).IsFalse();
		AssertThat(vision.IsExplored(0, new CellCoord(2, 2))).IsTrue();
		// A viewer pushed while contained is not accepted.
		AssertThat(vision.UpdateViewers(new[] { new VisionViewer(Scout, 0, 2.5f, 2.5f, 4f) })).IsEqual(0);
		vision.Compute(3);
		AssertThat(vision.IsVisible(0, new CellCoord(2, 2))).IsFalse();

		registry.Exit(Scout, new Vector3(2.5f, 2.5f, 0f));
		AssertThat(vision.UpdateViewers(new[] { new VisionViewer(Scout, 0, 2.5f, 2.5f, 4f) })).IsEqual(1);
		vision.Compute(4);
		AssertThat(vision.IsVisible(0, new CellCoord(2, 2))).IsTrue();
	}

	[TestCase]
	public void TransportUnloadsOnlyAroundItsCurrentPosition()
	{
		var position = new Vector3(10f, 0f, 10f);
		var registry = new ContainmentRegistry();
		var rules = new TransportRules
		{
			Capacity = 2,
			ExitRadius = 3f,
			Position = _ => position,
			IsPassable = p => p.X >= 0f,
		};
		AssertThat(rules.OccupantMode).IsEqual(OccupantMode.Suspended);
		registry.RegisterContainer(Truck, rules);
		AssertThat(registry.Enter(Truck, Victim)).IsEqual(ContainmentResult.Ok);
		AssertThat(registry.Enter(Truck, Scout)).IsEqual(ContainmentResult.Ok);
		AssertThat(registry.IsSuspended(Victim)).IsTrue();
		AssertThat(registry.IsSpatial(Victim)).IsFalse();

		// The transport moved: the old spot is now out of range, the new one is not.
		AssertThat(registry.Exit(Victim, new Vector3(12f, 0f, 10f))).IsEqual(ContainmentResult.Ok);
		position = new Vector3(-1f, 0f, 50f);
		AssertThat(registry.Exit(Scout, new Vector3(12f, 0f, 10f))).IsEqual(ContainmentResult.ExitBlocked);
		// In range but impassable for the host.
		AssertThat(registry.Exit(Scout, new Vector3(-2f, 0f, 50f))).IsEqual(ContainmentResult.ExitBlocked);
		AssertThat(registry.Exit(Scout, new Vector3(1f, 0f, 50f))).IsEqual(ContainmentResult.Ok);
		AssertThat(registry.IsSpatial(Scout)).IsTrue();
	}

	[TestCase]
	public void TransportWithoutPositionCannotUnloadAndEjectsWithoutPlacement()
	{
		var registry = new ContainmentRegistry();
		registry.RegisterContainer(Truck, new TransportRules { Capacity = 1, ExitRadius = 5f, Position = _ => null });
		registry.Enter(Truck, Victim);
		AssertThat(registry.Exit(Victim, Vector3.Zero)).IsEqual(ContainmentResult.ExitBlocked);
		registry.ClearEvents();
		AssertThat(registry.Eject(Victim)).IsEqual(ContainmentResult.Ok);
		AssertThat(registry.Events.Single()).IsEqual(new ContainmentEvent(ContainmentEventKind.Ejected, Truck, Victim, EntityId.Invalid, null));
	}

	[TestCase]
	public void GarrisonKeepsOccupantsActiveAndLeavesThroughItsExitPoint()
	{
		var door = new Vector3(5f, 0f, 0f);
		var registry = new ContainmentRegistry();
		var rules = new GarrisonRules
		{
			Capacity = 1,
			ExitRadius = 1f,
			ExitPoint = _ => door,
			Acceptance = (_, occupant) => occupant != Attacker,
		};
		registry.RegisterContainer(Bunker, rules);
		AssertThat(registry.Enter(Bunker, Attacker)).IsEqual(ContainmentResult.Rejected);
		AssertThat(registry.Enter(Bunker, Victim)).IsEqual(ContainmentResult.Ok);
		AssertThat(registry.IsSuspended(Victim)).IsFalse();
		AssertThat(registry.IsSpatial(Victim)).IsFalse();
		AssertThat(registry.Exit(Victim, new Vector3(0f, 0f, 0f))).IsEqual(ContainmentResult.ExitBlocked);

		// Destroying the building ejects the occupant on the exit point.
		registry.ClearEvents();
		registry.NotifyDestroyed(Bunker);
		AssertThat(registry.Events.Last()).IsEqual(new ContainmentEvent(ContainmentEventKind.Ejected, Bunker, Victim, EntityId.Invalid, door));
		AssertThat(registry.IsSpatial(Victim)).IsTrue();
	}

	[TestCase]
	public void GarrisonSlotsAndNegativeRadius()
	{
		var registry = new ContainmentRegistry();
		registry.RegisterContainer(Bunker, new GarrisonRules
		{
			Capacity = 3,
			ExitRadius = -1f,
			ExitPoint = _ => Vector3.Zero,
			Slots = (_, occupant) => occupant == Victim ? 2 : 1,
		});
		AssertThat(registry.Enter(Bunker, Victim)).IsEqual(ContainmentResult.Ok);
		AssertThat(registry.FreeSlots(Bunker)).IsEqual(1);
		AssertThat(registry.Exit(Victim, Vector3.Zero)).IsEqual(ContainmentResult.ExitBlocked);
	}
}
