namespace Cohors.Gameplay;

using System;
using System.Collections.Generic;
using Cohors.Core;
using Cohors.Formation;

/// <summary>Where a squad delivers one member's share of an order (the command layer, C-06, or a test double).</summary>
public interface ISquadOrderSink
{
	/// <summary>Move <paramref name="member"/> to <paramref name="destination"/>. Returns false when the order was rejected.</summary>
	bool Move(EntityId member, PlanePoint destination);

	/// <summary>Make <paramref name="member"/> attack <paramref name="target"/>. Returns false when the order was rejected.</summary>
	bool Attack(EntityId member, EntityId target);
}

public enum SquadOrderRejection
{
	/// <summary>The member is not live; the sink was not asked.</summary>
	NotLive,
	/// <summary>The sink refused the member's order.</summary>
	Refused,
}

public readonly record struct SquadOrderMemberResult(EntityId Member, SquadOrderRejection Reason);

/// <summary>
/// The outcome of one squad order. Each live member got at most one order; a member that was not live or
/// whose order was refused is listed in <see cref="Rejected"/>, so a partial order is never reported as complete.
/// </summary>
public sealed class SquadOrderResult
{
	internal SquadOrderResult(SquadId squad, string kind, IReadOnlyList<EntityId> accepted, IReadOnlyList<SquadOrderMemberResult> rejected)
	{
		Squad = squad;
		Kind = kind;
		Accepted = accepted;
		Rejected = rejected;
	}

	public SquadId Squad { get; }
	public string Kind { get; }

	/// <summary>Members whose order was accepted, in squad order.</summary>
	public IReadOnlyList<EntityId> Accepted { get; }

	/// <summary>Members that got no order, in squad order, with the reason.</summary>
	public IReadOnlyList<SquadOrderMemberResult> Rejected { get; }

	public bool Complete => Rejected.Count == 0;
}

/// <summary>
/// Squad orders as batch intents (C-19, M9-01): a squad is expanded into per-member orders through an
/// <see cref="ISquadOrderSink"/> — the public command path — so each member keeps its own order, validation and
/// simulation. The core prescribes no member-level tactics: <see cref="Issue"/> lets a game supply the expansion,
/// and <see cref="Move"/> / <see cref="Attack"/> are the two built-in ones. Formation slots come from C-11.
/// </summary>
public static class SquadOrders
{
	/// <summary>
	/// Expands an order over the live members of <paramref name="squad"/>, in squad order, calling
	/// <paramref name="issue"/> once per live member. Members that are not live are rejected without a call.
	/// </summary>
	public static SquadOrderResult Issue(SquadSnapshot squad, Func<EntityId, bool> isLive, string kind, Func<EntityId, bool> issue)
	{
		var accepted = new List<EntityId>(squad.Count);
		var rejected = new List<SquadOrderMemberResult>();
		foreach (var member in squad.Members)
		{
			if (!isLive(member.Id))
			{
				rejected.Add(new SquadOrderMemberResult(member.Id, SquadOrderRejection.NotLive));
			}
			else if (issue(member.Id))
			{
				accepted.Add(member.Id);
			}
			else
			{
				rejected.Add(new SquadOrderMemberResult(member.Id, SquadOrderRejection.Refused));
			}
		}
		return new SquadOrderResult(squad.Id, kind, accepted, rejected);
	}

	/// <summary>Orders every live member to attack <paramref name="target"/>.</summary>
	public static SquadOrderResult Attack(SquadSnapshot squad, Func<EntityId, bool> isLive, ISquadOrderSink sink, EntityId target) =>
		Issue(squad, isLive, "attack", member => sink.Attack(member, target));

	/// <summary>
	/// Sends each live member to its formation slot; members without a slot go to <paramref name="anchor"/>.
	/// <paramref name="slots"/> are world slots, for example from <see cref="FormationAssignment.PlaceSlots"/>.
	/// </summary>
	public static SquadOrderResult Move(SquadSnapshot squad, Func<EntityId, bool> isLive, ISquadOrderSink sink, PlanePoint anchor,
		IReadOnlyList<PlanePoint> slots, Func<EntityId, PlanePoint> positionOf)
	{
		var ids = new List<long>(squad.Count);
		var positions = new List<PlanePoint>(squad.Count);
		foreach (var member in squad.Members)
		{
			if (isLive(member.Id))
			{
				ids.Add(member.Id.ToGodot());
				positions.Add(positionOf(member.Id));
			}
		}
		var destination = new Dictionary<long, PlanePoint>();
		foreach (var a in FormationAssignment.Assign(ids.ToArray(), positions.ToArray(), slots, FormationAssignment.DefaultFacing))
		{
			destination[a.EntityId] = a.Position;
		}
		return Issue(squad, isLive, "move", member =>
			sink.Move(member, destination.TryGetValue(member.ToGodot(), out var point) ? point : anchor));
	}
}
