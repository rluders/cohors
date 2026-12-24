namespace Cohors.Tests;

using System.Collections.Generic;
using System.Linq;
using GdUnit4;
using Cohors.Core;
using Cohors.Gameplay;
using Cohors.Unlocks;
using static GdUnit4.Assertions;

/// <summary>#345: match rules, defeat conditions, alliances and the match end.</summary>
[TestSuite]
public class MatchRulesTest
{
	private static readonly TeamId A = new(0);
	private static readonly TeamId B = new(1);
	private static readonly TeamId C = new(2);
	private static readonly TeamId D = new(3);

	private static EntityId E(uint index) => new(index, 1);

	private static int[] Values(IEnumerable<TeamId> teams) => teams.Select(t => t.Value).ToArray();

	private sealed class CountingCondition : IDefeatCondition
	{
		public int Calls;
		public bool IsDefeated(TeamId team, IMatchForces forces)
		{
			Calls++;
			return forces.Alive(team) == 0;
		}
	}

	/// <summary>Two teams, each with an HQ (tag hq) and two units: A owns 1..3, B owns 11..13.</summary>
	private static MatchRules HeadquartersMatch()
	{
		var rules = new MatchRules();
		rules.AddTeam(A, 0, new KeyEntitiesDestroyed("hq"));
		rules.AddTeam(B, 1, new KeyEntitiesDestroyed("hq"));
		rules.AddEntity(E(1), A, new[] { "hq", "building" });
		rules.AddEntity(E(2), A);
		rules.AddEntity(E(3), A);
		rules.AddEntity(E(11), B, new[] { "hq" });
		rules.AddEntity(E(12), B);
		rules.AddEntity(E(13), B);
		return rules;
	}

	[TestCase]
	public void DestroyingTheKeyEntityDefeatsTheTeamAndEndsTheMatch()
	{
		var rules = HeadquartersMatch();
		rules.ReportDestroyed(E(12));
		AssertThat(rules.Commit(1)).IsFalse();
		AssertThat(rules.IsDefeated(B)).IsFalse();
		AssertThat(rules.DefeatedEvents.Count).IsEqual(0);

		rules.ReportDestroyed(E(11));
		AssertThat(rules.Commit(2)).IsTrue();
		AssertThat(rules.IsDefeated(B)).IsTrue();
		AssertThat(rules.IsDefeated(A)).IsFalse();
		AssertThat(rules.DefeatedEvents.Single()).IsEqual(new TeamDefeated(B, 2));
		var ended = rules.EndedEvents.Single();
		AssertThat(Values(ended.Winners)).ContainsExactly(0);
		AssertThat(ended.Alliance).IsEqual(0);
		AssertThat(ended.Tick).IsEqual(2);
		AssertThat(ended.IsDraw).IsFalse();
		AssertThat(rules.Result).IsSame(ended);
		// B still has two live units: the headquarters alone decided it.
		AssertThat(rules.Alive(B)).IsEqual(1);
	}

	[TestCase]
	public void KeyEntityConditionNeedsEveryTaggedEntityGone()
	{
		var rules = new MatchRules();
		rules.AddTeam(A, 0, new KeyEntitiesDestroyed("hq"));
		rules.AddTeam(B, 1, new KeyEntitiesDestroyed("hq"));
		rules.AddEntity(E(1), A, new[] { "hq" });
		rules.AddEntity(E(2), A, new[] { "hq" });
		rules.AddEntity(E(11), B, new[] { "hq" });
		rules.ReportDestroyed(E(1));
		rules.Commit(1);
		AssertThat(rules.IsDefeated(A)).IsFalse();
		AssertThat(rules.Alive(A, "hq")).IsEqual(1);
		AssertThat(rules.Lost(A, "hq")).IsEqual(1);
		rules.ReportDestroyed(E(2));
		rules.Commit(2);
		AssertThat(rules.IsDefeated(A)).IsTrue();
		AssertThat(Values(rules.Result!.Winners)).ContainsExactly(1);
	}

	[TestCase]
	public void ATeamWithoutKeyEntitiesIsNotDefeatedByTheKeyCondition()
	{
		var rules = new MatchRules();
		rules.AddTeam(A, 0, new KeyEntitiesDestroyed("hq"));
		rules.AddTeam(B, 1, new KeyEntitiesDestroyed("hq"));
		rules.AddEntity(E(1), A);
		rules.AddEntity(E(11), B, new[] { "hq" });
		rules.ReportDestroyed(E(1));
		AssertThat(rules.Commit(1)).IsFalse();
		AssertThat(rules.IsDefeated(A)).IsFalse();
	}

	[TestCase]
	public void EliminationNeedsEveryEntityGone()
	{
		var rules = new MatchRules();
		rules.AddTeam(A, 0, AllEntitiesDestroyed.Instance);
		rules.AddTeam(B, 1, AllEntitiesDestroyed.Instance);
		rules.AddEntity(E(1), A);
		rules.AddEntity(E(11), B, new[] { "hq" });
		rules.AddEntity(E(12), B);
		rules.ReportDestroyed(E(11));
		AssertThat(rules.Commit(1)).IsFalse();
		AssertThat(rules.IsDefeated(B)).IsFalse();
		rules.ReportDestroyed(E(12));
		AssertThat(rules.Commit(2)).IsTrue();
		AssertThat(rules.DefeatedEvents.Single()).IsEqual(new TeamDefeated(B, 2));
		AssertThat(Values(rules.Result!.Winners)).ContainsExactly(0);
	}

	[TestCase]
	public void AlliesWinTogetherIncludingADefeatedAlly()
	{
		var rules = new MatchRules();
		rules.AddTeam(A, 7, AllEntitiesDestroyed.Instance);
		rules.AddTeam(B, 7, AllEntitiesDestroyed.Instance);
		rules.AddTeam(C, 9, AllEntitiesDestroyed.Instance);
		rules.AddTeam(D, 9, AllEntitiesDestroyed.Instance);
		rules.AddEntity(E(1), A);
		rules.AddEntity(E(2), B);
		rules.AddEntity(E(3), C);
		rules.AddEntity(E(4), D);

		rules.ReportDestroyed(E(1));
		rules.ReportDestroyed(E(3));
		AssertThat(rules.Commit(1)).IsFalse();
		AssertThat(rules.DefeatedEvents.Select(e => e.Team.Value).ToArray()).ContainsExactly(0, 2);
		AssertThat(rules.IsEnded).IsFalse();

		rules.ReportDestroyed(E(4));
		AssertThat(rules.Commit(2)).IsTrue();
		AssertThat(Values(rules.Result!.Winners)).ContainsExactly(0, 1);
		AssertThat(rules.Result!.Alliance).IsEqual(7);
	}

	[TestCase]
	public void TheLastTwoLosingOnTheSameTickIsADraw()
	{
		var rules = HeadquartersMatch();
		// Reported in either order inside the tick, the result is the same.
		rules.ReportDestroyed(E(11));
		rules.ReportDestroyed(E(1));
		AssertThat(rules.Commit(5)).IsTrue();
		AssertThat(rules.DefeatedEvents.ToArray()).ContainsExactly(new TeamDefeated(A, 5), new TeamDefeated(B, 5));
		var ended = rules.EndedEvents.Single();
		AssertThat(ended.IsDraw).IsTrue();
		AssertThat(ended.Winners.Count).IsEqual(0);
		AssertThat(ended.Alliance).IsEqual(MatchRules.NoAlliance);
	}

	[TestCase]
	public void TheMatchEndsOnceAndLaterDeathsChangeNothing()
	{
		var rules = HeadquartersMatch();
		rules.ReportDestroyed(E(11));
		rules.Commit(1);
		rules.ClearEvents();
		rules.ReportDestroyed(E(1));
		AssertThat(rules.Commit(2)).IsFalse();
		AssertThat(rules.IsDefeated(A)).IsFalse();
		AssertThat(rules.DefeatedEvents.Count).IsEqual(0);
		AssertThat(rules.EndedEvents.Count).IsEqual(0);
		AssertThat(Values(rules.Result!.Winners)).ContainsExactly(0);
		AssertThat(rules.AddTeam(C, 2, AllEntitiesDestroyed.Instance)).IsFalse();
	}

	[TestCase]
	public void ConditionsRunOnlyOnDeathsOfTheirTeam()
	{
		var rules = new MatchRules();
		var a = new CountingCondition();
		var b = new CountingCondition();
		rules.AddTeam(A, 0, a);
		rules.AddTeam(B, 1, b);
		rules.AddEntity(E(1), A);
		rules.AddEntity(E(2), A);
		rules.AddEntity(E(11), B);
		for (var tick = 1; tick <= 100; tick++)
		{
			rules.Commit(tick);
		}
		AssertThat(a.Calls).IsEqual(0);
		AssertThat(b.Calls).IsEqual(0);
		rules.ReportDestroyed(E(1));
		rules.ReportDestroyed(E(2));
		rules.Commit(101);
		// Two deaths of one team in one tick: one check for that team, none for the other.
		AssertThat(a.Calls).IsEqual(1);
		AssertThat(b.Calls).IsEqual(0);
		AssertThat(rules.IsEnded).IsTrue();
	}

	[TestCase]
	public void DeathsAreStagedUntilCommitAndCountOnce()
	{
		var rules = HeadquartersMatch();
		AssertThat(rules.ReportDestroyed(E(12))).IsTrue();
		AssertThat(rules.ReportDestroyed(E(12))).IsFalse();
		AssertThat(rules.Alive(B)).IsEqual(3);
		AssertThat(rules.PendingCount).IsEqual(1);
		rules.Commit(1);
		AssertThat(rules.Alive(B)).IsEqual(2);
		AssertThat(rules.Lost(B)).IsEqual(1);
		AssertThat(rules.ReportDestroyed(E(12))).IsFalse();
		AssertThat(rules.ReportDestroyed(E(99))).IsFalse();
		AssertThat(rules.PendingCount).IsEqual(0);
	}

	[TestCase]
	public void OneAllianceAloneNeverEnds()
	{
		var rules = new MatchRules();
		rules.AddTeam(A, 0, AllEntitiesDestroyed.Instance);
		rules.AddTeam(B, 0, AllEntitiesDestroyed.Instance);
		rules.AddEntity(E(1), A);
		rules.ReportDestroyed(E(1));
		AssertThat(rules.Commit(1)).IsFalse();
		AssertThat(rules.IsDefeated(A)).IsTrue();
		AssertThat(rules.IsEnded).IsFalse();
	}

	[TestCase]
	public void RegistrationRejectsInvalidInput()
	{
		var rules = new MatchRules();
		AssertThat(rules.AddTeam(new TeamId(-1), 0, AllEntitiesDestroyed.Instance)).IsFalse();
		AssertThat(rules.AddTeam(A, -1, AllEntitiesDestroyed.Instance)).IsFalse();
		AssertThat(rules.AddTeam(A, 0, null!)).IsFalse();
		AssertThat(rules.AddTeam(A, 0, AllEntitiesDestroyed.Instance)).IsTrue();
		AssertThat(rules.AddTeam(A, 1, AllEntitiesDestroyed.Instance)).IsFalse();
		AssertThat(rules.AddEntity(E(1), B)).IsFalse();
		AssertThat(rules.AddEntity(EntityId.Invalid, A)).IsFalse();
		AssertThat(rules.AddEntity(E(1), A, new[] { "hq", "hq", "" })).IsTrue();
		AssertThat(rules.AddEntity(E(1), A)).IsFalse();
		AssertThat(rules.Alive(A, "hq")).IsEqual(1);
		AssertThat(rules.Alive(A)).IsEqual(1);
	}

	[TestCase]
	public void TheSameCallsRepeatTheSameEvents()
	{
		static string Run(bool reversed)
		{
			var rules = new MatchRules();
			for (var t = 0; t < 4; t++)
			{
				rules.AddTeam(new TeamId(t), t % 2, new KeyEntitiesDestroyed("hq"));
				rules.AddEntity(E((uint)(t + 1)), new TeamId(t), new[] { "hq" });
			}
			var deaths = new uint[] { 1, 2, 4 };
			var log = new List<string>();
			foreach (var tick in new long[] { 1, 2 })
			{
				var batch = tick == 1 ? deaths.Take(2) : deaths.Skip(2);
				foreach (var id in reversed ? batch.Reverse() : batch)
				{
					rules.ReportDestroyed(E(id));
				}
				rules.Commit(tick);
				log.AddRange(rules.DefeatedEvents.Select(e => $"defeated {e.Team.Value}@{e.Tick}"));
				log.AddRange(rules.EndedEvents.Select(e => $"ended {string.Join(",", Values(e.Winners))}@{e.Tick}"));
				rules.ClearEvents();
			}
			return string.Join(";", log);
		}

		const string expected = "defeated 0@1;defeated 1@1;defeated 3@2;ended 0,2@2";
		AssertThat(Run(false)).IsEqual(expected);
		AssertThat(Run(true)).IsEqual(expected);
	}
}
