namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Cohors.Combat;
using Cohors.Core;
using Cohors.Environment;
using Cohors.Movement;
using Cohors.Navigation.Grid;
using static GdUnit4.Assertions;

/// <summary>
/// #346: the simulation attack path (<see cref="AttackSystem"/> with direct fire, M8-08) against air and
/// ground targets on the map of <c>demo/domains/</c>: a ridge (cells x 9..10, y 0..19, top 3 m) and a
/// structure (cells x 31..32, y 11..14, top 4 m) on a 40 × 30 grid of 1 m cells; the aircraft flies at 8 m.
/// Heights are the entities' own; the line of fire is tested at those heights.
/// </summary>
[TestSuite]
[RequireGodotRuntime]
public class DomainCombatTest
{
	private const float AirHeight = 8f;
	private const float Aim = 0.5f;

	private static readonly EntityId Tank = new(1, 1);
	private static readonly EntityId Boat = new(2, 1);
	private static readonly EntityId Aircraft = new(3, 1);
	private static readonly EntityId Bomber = new(4, 1);

	private sealed class Targets : ITargetSource
	{
		public readonly Dictionary<EntityId, TargetState> States = new();
		public bool TryGetTarget(EntityId id, out TargetState state) => States.TryGetValue(id, out state);
	}

	private readonly Targets _targets = new();
	private readonly DamageSystem _damage = new();
	private AttackSystem _attacks = null!;

	private void Arrange()
	{
		var publisher = new EnvironmentGeometryPublisher(new NavigationWorld(40, 30, 1f, 8));
		for (var y = 0; y < 20; y++)
		{
			publisher.StageOcclusion(new CellCoord(9, y), OcclusionState.Occluder, 3f);
			publisher.StageOcclusion(new CellCoord(10, y), OcclusionState.Occluder, 3f);
		}
		for (var y = 11; y < 15; y++)
		{
			publisher.StageOcclusion(new CellCoord(31, y), OcclusionState.Occluder, 4f);
			publisher.StageOcclusion(new CellCoord(32, y), OcclusionState.Occluder, 4f);
		}
		_targets.States.Clear();
		// The tank west of the ridge, the boat on the lake east of it, an aircraft over the ridge's east side
		// and a second aircraft past the structure.
		_targets.States[Tank] = new TargetState(new Vec2(4.5f, 12.5f), Aim, 0, true);
		_targets.States[Boat] = new TargetState(new Vec2(20.5f, 12.5f), Aim, 0, true);
		_targets.States[Aircraft] = new TargetState(new Vec2(13.5f, 12.5f), AirHeight + Aim, 1, true);
		_targets.States[Bomber] = new TargetState(new Vec2(36.5f, 12.5f), AirHeight + Aim, 1, true);
		foreach (var id in new[] { Tank, Boat, Aircraft, Bomber })
		{
			_damage.Register(id, 100);
		}
		_attacks = new AttackSystem(_damage, _targets) { Geometry = publisher.Commit() };
	}

	private AttackerState As(EntityId id)
	{
		var state = _targets.States[id];
		return new AttackerState(state.Ground, state.Height, state.Team);
	}

	private static AttackModel Weapon(float maxHeightDifference = float.PositiveInfinity) =>
		new(new AttackProfile(40f, 10, 1f, maxHeightDifference, RequiresLineOfFire: true));

	private int Health(EntityId id)
	{
		_damage.TryGetModel(id, out var model);
		return model.CurrentHealth;
	}

	[TestCase]
	public void GroundWeaponHitsTheAircraftOverTheRidgeOnce()
	{
		Arrange();
		var failure = _attacks.TryAttack(Tank, As(Tank), Weapon(), AttackTarget.ForEntity(Aircraft));
		AssertThat(failure).IsEqual(AttackFailure.None);
		AssertThat(_attacks.LastLineOfFire!.Value.Outcome).IsEqual(LineOfFireOutcome.Clear);
		AssertThat(Health(Aircraft)).IsEqual(90);
		AssertThat(_attacks.CompletedEvents.Count).IsEqual(1);
	}

	[TestCase]
	public void TheRidgeBlocksDirectFireBetweenGroundAndWater()
	{
		Arrange();
		_targets.States[Boat] = _targets.States[Boat] with { Team = 1 };
		var failure = _attacks.TryAttack(Tank, As(Tank), Weapon(), AttackTarget.ForEntity(Boat));
		AssertThat(failure).IsEqual(AttackFailure.LineOfFireBlocked);
		AssertThat(_attacks.LastLineOfFire!.Value.BlockedCellX).IsEqual(9);
		AssertThat(Health(Boat)).IsEqual(100);
	}

	[TestCase]
	public void AircraftShootsDownAtGroundAndWaterOverTheRidge()
	{
		Arrange();
		var bomber = Weapon();
		AssertThat(_attacks.TryAttack(Aircraft, As(Aircraft), bomber, AttackTarget.ForEntity(Tank))).IsEqual(AttackFailure.None);
		AssertThat(Health(Tank)).IsEqual(90);
		bomber = Weapon();
		AssertThat(_attacks.TryAttack(Aircraft, As(Aircraft), bomber, AttackTarget.ForEntity(Boat))).IsEqual(AttackFailure.None);
		AssertThat(Health(Boat)).IsEqual(90);
	}

	[TestCase]
	public void TheStructureBlocksTheBoatButNotTheAircraftBehindIt()
	{
		Arrange();
		var boat = _targets.States[Boat] with { Ground = new Vec2(26.5f, 12.5f), Team = 0 };
		_targets.States[Boat] = boat;
		_targets.States[Tank] = _targets.States[Tank] with { Ground = new Vec2(36.5f, 12.5f), Team = 1 };
		AssertThat(_attacks.TryAttack(Boat, As(Boat), Weapon(), AttackTarget.ForEntity(Tank))).IsEqual(AttackFailure.LineOfFireBlocked);
		AssertThat(_attacks.LastLineOfFire!.Value.BlockedCellX).IsEqual(31);
		AssertThat(_attacks.TryAttack(Boat, As(Boat), Weapon(), AttackTarget.ForEntity(Bomber))).IsEqual(AttackFailure.None);
		AssertThat(Health(Bomber)).IsEqual(90);
	}

	[TestCase]
	public void AirToAirOverTheLakeAndStructureIsClear()
	{
		Arrange();
		_targets.States[Bomber] = _targets.States[Bomber] with { Team = 0 };
		AssertThat(_attacks.TryAttack(Aircraft, As(Aircraft), Weapon(), AttackTarget.ForEntity(Bomber))).IsEqual(AttackFailure.None);
		AssertThat(Health(Bomber)).IsEqual(90);
	}

	[TestCase]
	public void HeightLimitedGroundWeaponCannotReachTheAircraft()
	{
		Arrange();
		// The only way today to keep a ground weapon off aircraft: a target-layer mask does not exist (see
		// docs/navigation.md, "Movement domains: game test matrix").
		var failure = _attacks.TryAttack(Tank, As(Tank), Weapon(maxHeightDifference: 2f), AttackTarget.ForEntity(Aircraft));
		AssertThat(failure).IsEqual(AttackFailure.HeightOutOfRange);
		AssertThat(_attacks.LastLineOfFire.HasValue).IsFalse();
		AssertThat(Health(Aircraft)).IsEqual(100);
	}
}
