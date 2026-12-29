namespace Cohors.Tests;

using System.Collections.Generic;
using GdUnit4;
using Cohors.Core;
using Cohors.Economy;
using static GdUnit4.Assertions;

/// <summary>M6-04: ResourceEconomy and ResourceStock (C-17) and the E-05 events.</summary>
[TestSuite]
public class ResourceEconomyTest
{
	private static readonly EntityId Node = new(1, 1);
	private static readonly EntityId Other = new(2, 1);
	private static readonly EntityId WorkerA = new(10, 1);
	private static readonly EntityId WorkerB = new(11, 1);

	private static ResourceEconomy Make(int amount = 100, string type = "gold")
	{
		var economy = new ResourceEconomy();
		economy.AddNode(Node, type, amount);
		return economy;
	}

	[TestCase]
	public void PartialCollectionReturnsTheRequestedAmount()
	{
		var economy = Make();
		AssertThat(economy.Extract(Node, "gold", 30)).IsEqual(30);
		AssertThat(economy.Remaining(Node)).IsEqual(70);
		AssertThat(economy.IsDepleted(Node)).IsFalse();
	}

	[TestCase]
	public void ExactDepletionEmptiesTheNode()
	{
		var economy = Make();
		AssertThat(economy.Extract(Node, "gold", 100)).IsEqual(100);
		AssertThat(economy.Remaining(Node)).IsEqual(0);
		AssertThat(economy.IsDepleted(Node)).IsTrue();
	}

	[TestCase]
	public void OverCollectionReturnsOnlyWhatRemains()
	{
		var economy = Make(40);
		AssertThat(economy.Extract(Node, "gold", 1000)).IsEqual(40);
		AssertThat(economy.Extract(Node, "gold", 1)).IsEqual(0);
	}

	[TestCase]
	public void ZeroNegativeAndUnknownRequestsGiveNothing()
	{
		var economy = Make();
		AssertThat(economy.Extract(Node, "gold", 0)).IsEqual(0);
		AssertThat(economy.Extract(Node, "gold", -5)).IsEqual(0);
		AssertThat(economy.Extract(Other, "gold", 5)).IsEqual(0);
		AssertThat(economy.Remaining(Node)).IsEqual(100);
	}

	[TestCase]
	public void InvalidNodesAreRejected()
	{
		var economy = new ResourceEconomy();
		AssertThat(economy.AddNode(EntityId.Invalid, "gold", 5)).IsFalse();
		AssertThat(economy.AddNode(Node, "", 5)).IsFalse();
		AssertThat(economy.AddNode(Node, "gold", -1)).IsFalse();
		AssertThat(economy.AddNode(Node, "gold", 5)).IsTrue();
		AssertThat(economy.AddNode(Node, "wood", 9)).IsFalse();
		AssertThat(economy.TypesOf(Node)[0]).IsEqual("gold");
	}

	[TestCase]
	public void TwoCollectorsNeverGetTheSameUnit()
	{
		var economy = Make(100);
		var a = economy.Extract(Node, "gold", 70, WorkerA);
		var b = economy.Extract(Node, "gold", 70, WorkerB);
		AssertThat(a).IsEqual(70);
		AssertThat(b).IsEqual(30);
		AssertThat(a + b).IsEqual(100);
		AssertThat(economy.Extract(Node, "gold", 1, WorkerA)).IsEqual(0);
	}

	[TestCase]
	public void CollectedEventCarriesIdTypeAmountAndCollector()
	{
		var economy = Make(100, "wood");
		var events = new List<ResourceCollected>();
		economy.Collected += events.Add;
		economy.Extract(Node, "wood", 30, WorkerA);
		AssertThat(events.Count).IsEqual(1);
		AssertThat(events[0]).IsEqual(new ResourceCollected(Node, "wood", 30, 70, WorkerA));
		economy.Extract(Node, "wood", 0);
		AssertThat(events.Count).IsEqual(1);
	}

	[TestCase]
	public void DepletedEmitsOnceAfterTheLastCollection()
	{
		var economy = Make(50);
		var order = new List<string>();
		economy.Collected += e => order.Add($"collected:{e.Amount}");
		economy.Depleted += e => order.Add($"depleted:{e.Node}");
		economy.Extract(Node, "gold", 20);
		economy.Extract(Node, "gold", 30);
		economy.Extract(Node, "gold", 10);
		economy.Deplete(Node);
		AssertThat(string.Join(",", order)).IsEqual("collected:20,collected:30,depleted:1:1");
	}

	[TestCase]
	public void NodeRegisteredAtZeroNeverEmitsDepleted()
	{
		var economy = Make(0);
		var depleted = 0;
		economy.Depleted += _ => depleted++;
		economy.Extract(Node, "gold", 5);
		AssertThat(depleted).IsEqual(0);
		AssertThat(economy.IsDepleted(Node)).IsTrue();
	}

	[TestCase]
	public void DepleteReturnsTheRemainder()
	{
		var economy = Make(25);
		AssertThat(economy.Deplete(Node)).IsEqual(25);
		AssertThat(economy.Deplete(Node)).IsEqual(0);
	}

	[TestCase]
	public void StockDepositIsLimitedByCapacity()
	{
		var stock = new ResourceStock(50);
		AssertThat(stock.Deposit("gold", 30)).IsEqual(30);
		AssertThat(stock.Deposit("gold", 30)).IsEqual(20);
		AssertThat(stock.Deposit("gold", 1)).IsEqual(0);
		AssertThat(stock.Deposit("wood", 10)).IsEqual(10);
		AssertThat(stock.Deposit("wood", -3)).IsEqual(0);
		AssertThat(stock.Amount("gold")).IsEqual(50);
	}

	[TestCase]
	public void StockWithdrawIsLimitedByHoldings()
	{
		var stock = new ResourceStock();
		stock.Deposit("gold", 10);
		AssertThat(stock.Withdraw("gold", 4)).IsEqual(4);
		AssertThat(stock.Withdraw("gold", 100)).IsEqual(6);
		AssertThat(stock.Withdraw("gold", 1)).IsEqual(0);
		AssertThat(stock.Withdraw("gold", -1)).IsEqual(0);
	}

	[TestCase]
	public void GrowingAStockLetsMoreIn()
	{
		var stock = new ResourceStock(50);
		stock.Deposit("gold", 50);
		AssertThat(stock.Deposit("gold", 10)).IsEqual(0);
		stock.SetCapacity(80);
		AssertThat(stock.Capacity).IsEqual(80);
		AssertThat(stock.Room("gold")).IsEqual(30);
		AssertThat(stock.Deposit("gold", 40)).IsEqual(30);
		AssertThat(stock.Amount("gold")).IsEqual(80);
	}

	[TestCase]
	public void ShrinkingAboveTheContentKeepsItAndLimitsDeposits()
	{
		var stock = new ResourceStock(100);
		stock.Deposit("gold", 30);
		stock.SetCapacity(40);
		AssertThat(stock.Amount("gold")).IsEqual(30);
		AssertThat(stock.Room("gold")).IsEqual(10);
		AssertThat(stock.Deposit("gold", 25)).IsEqual(10);
		AssertThat(stock.Withdraw("gold", 5)).IsEqual(5);
		AssertThat(stock.Amount("gold")).IsEqual(35);
	}

	[TestCase]
	public void ShrinkingBelowTheContentKeepsItAndRefusesDepositsUntilThereIsRoom()
	{
		var stock = new ResourceStock(100);
		stock.Deposit("gold", 80);
		stock.SetCapacity(50);
		AssertThat(stock.Amount("gold")).IsEqual(80);
		AssertThat(stock.Room("gold")).IsEqual(0);
		AssertThat(stock.Deposit("gold", 10)).IsEqual(0);
		AssertThat(stock.Amount("gold")).IsEqual(80);
		AssertThat(stock.Withdraw("gold", 25)).IsEqual(25);
		AssertThat(stock.Room("gold")).IsEqual(0);
		AssertThat(stock.Deposit("gold", 1)).IsEqual(0);
		AssertThat(stock.Withdraw("gold", 15)).IsEqual(15);
		AssertThat(stock.Room("gold")).IsEqual(10);
		AssertThat(stock.Deposit("gold", 20)).IsEqual(10);
		AssertThat(stock.Amount("gold")).IsEqual(50);
		AssertThat(stock.Deposit("wood", 70)).IsEqual(50);
	}

	[TestCase]
	public void UnlimitedStockCanBeLimitedAndMadeUnlimitedAgain()
	{
		var stock = new ResourceStock();
		stock.Deposit("gold", 1000);
		stock.SetCapacity(200);
		AssertThat(stock.Amount("gold")).IsEqual(1000);
		AssertThat(stock.Deposit("gold", 1)).IsEqual(0);
		stock.SetCapacity(ResourceStock.Unlimited);
		AssertThat(stock.Capacity).IsEqual(ResourceStock.Unlimited);
		AssertThat(stock.Deposit("gold", 500)).IsEqual(500);
		AssertThat(stock.Amount("gold")).IsEqual(1500);
	}

	[TestCase]
	public void NegativeCapacityIsRefusedAndLeavesTheStockAsItWas()
	{
		var stock = new ResourceStock(40);
		stock.Deposit("gold", 10);
		var refused = false;
		try
		{
			stock.SetCapacity(-1);
		}
		catch (System.ArgumentOutOfRangeException)
		{
			refused = true;
		}
		AssertThat(refused).IsTrue();
		AssertThat(stock.Capacity).IsEqual(40);
		AssertThat(stock.Amount("gold")).IsEqual(10);
	}

	[TestCase]
	public void StockRaisesChangedOnceForEachChangeWithTheNewAmountAndSignedDelta()
	{
		var stock = new ResourceStock(50);
		var changes = new List<(string, int, int)>();
		stock.Changed += (type, amount, delta) => changes.Add((type, amount, delta));
		stock.Deposit("gold", 40);
		stock.Deposit("gold", 25);
		stock.Withdraw("gold", 15);
		stock.Withdraw("gold", 100);
		AssertThat(changes.Count).IsEqual(4);
		AssertThat(changes[0]).IsEqual(("gold", 40, 40));
		AssertThat(changes[1]).IsEqual(("gold", 50, 10));
		AssertThat(changes[2]).IsEqual(("gold", 35, -15));
		AssertThat(changes[3]).IsEqual(("gold", 0, -35));
	}

	[TestCase]
	public void StockRaisesNothingWhenNothingChanges()
	{
		var stock = new ResourceStock(10);
		stock.Deposit("gold", 10);
		var raised = 0;
		stock.Changed += (_, _, _) => raised++;
		stock.Deposit("gold", 5);
		stock.Deposit("gold", 0);
		stock.Deposit("", 5);
		stock.Withdraw("wood", 5);
		stock.Withdraw("gold", -1);
		stock.SetCapacity(20);
		AssertThat(raised).IsEqual(0);
	}

	[TestCase]
	public void StockRaisesCapacityChangedOnlyWhenTheCapacityChanges()
	{
		var stock = new ResourceStock(50);
		var raised = new List<int>();
		stock.CapacityChanged += raised.Add;
		stock.SetCapacity(50);
		AssertThat(raised.Count).IsEqual(0);
		stock.SetCapacity(80);
		stock.SetCapacity(80);
		stock.SetCapacity(ResourceStock.Unlimited);
		try
		{
			stock.SetCapacity(-1);
		}
		catch (System.ArgumentOutOfRangeException)
		{
			// Refused, and raises nothing.
		}
		AssertThat(raised.Count).IsEqual(2);
		AssertThat(raised[0]).IsEqual(80);
		AssertThat(raised[1]).IsEqual(ResourceStock.Unlimited);
	}

	[TestCase]
	public void CollectIntoOnlyRemovesWhatTheStockAccepts()
	{
		var economy = Make(100);
		var stock = new ResourceStock(30);
		stock.Deposit("gold", 10);
		AssertThat(economy.ExtractInto(Node, "gold", stock, 50)).IsEqual(20);
		AssertThat(economy.Remaining(Node)).IsEqual(80);
		AssertThat(stock.Amount("gold")).IsEqual(30);
		AssertThat(economy.ExtractInto(Node, "gold", stock, 50)).IsEqual(0);
		AssertThat(economy.Remaining(Node)).IsEqual(80);
	}

	private static readonly ResourceQuantity[] Wreck = { new("metal", 30), new("fuel", 10) };

	[TestCase]
	public void SalvageUsesTheSameAccountingPathAsANaturalNode()
	{
		var economy = new ResourceEconomy();
		economy.AddNode(Node, "metal", 30);
		economy.AddSalvage(Other, Wreck);
		var stock = new ResourceStock(20);
		AssertThat(economy.ExtractInto(Node, "metal", stock, 50)).IsEqual(20);
		AssertThat(economy.ExtractInto(Other, "metal", stock, 50)).IsEqual(0);
		AssertThat(economy.ExtractInto(Other, "fuel", stock, 50)).IsEqual(10);
		AssertThat(stock.Amount("metal")).IsEqual(20);
		AssertThat(economy.Remaining(Node)).IsEqual(10);
		AssertThat(economy.Remaining(Other, "metal")).IsEqual(30);
		AssertThat(economy.Remaining(Other)).IsEqual(30);
	}

	[TestCase]
	public void FullStockLeavesTheSourceUntouchedAndNothingIsLost()
	{
		var economy = new ResourceEconomy();
		economy.AddSalvage(Node, Wreck);
		var stock = new ResourceStock(5);
		var revision = economy.Revision(Node);
		var a = economy.ExtractInto(Node, "metal", stock, 100);
		var b = economy.ExtractInto(Node, "metal", stock, 100);
		AssertThat(a).IsEqual(5);
		AssertThat(b).IsEqual(0);
		AssertThat(economy.Revision(Node)).IsEqual(revision + 1);
		AssertThat(economy.Remaining(Node, "metal") + stock.Amount("metal")).IsEqual(30);
	}

	[TestCase]
	public void DepletionIsPerResourceEntryAndEmitsOncePerTransition()
	{
		var economy = new ResourceEconomy();
		var events = new List<string>();
		economy.Depleted += e => events.Add(e.Type);
		economy.AddSource(Node, new ResourceQuantity[] { new("metal", 5), new("crystal", 3) });
		var stock = new ResourceStock();
		economy.ExtractInto(Node, "metal", stock, 5);
		AssertThat(events.Count).IsEqual(1);
		AssertThat(events[0]).IsEqual("metal");
		AssertThat(economy.IsDepleted(Node, "metal")).IsTrue();
		AssertThat(economy.IsDepleted(Node, "crystal")).IsFalse();
		AssertThat(economy.IsDepleted(Node)).IsFalse();
		economy.ExtractInto(Node, "metal", stock, 5);
		AssertThat(events.Count).IsEqual(1);
		economy.ExtractInto(Node, "crystal", stock, 3);
		AssertThat(events.Count).IsEqual(2);
		AssertThat(events[1]).IsEqual("crystal");
		AssertThat(economy.IsDepleted(Node)).IsTrue();
	}

	[TestCase]
	public void NullYieldsAreRejected()
	{
		var economy = new ResourceEconomy();
		AssertThat(economy.AddSource(Node, null)).IsFalse();
		AssertThat(economy.AddSalvage(Node, null)).IsFalse();
		AssertThat(economy.HasNode(Node)).IsFalse();
	}

	[TestCase]
	public void ZeroEntryOfAMultiTypeSourceDoesNotBlockTheOthers()
	{
		var economy = new ResourceEconomy();
		var depleted = 0;
		economy.Depleted += _ => depleted++;
		economy.AddSource(Node, new ResourceQuantity[] { new("gold", 0), new("wood", 10) });
		AssertThat(economy.IsDepleted(Node)).IsFalse();
		AssertThat(economy.Extract(Node, "wood", 4)).IsEqual(4);
		AssertThat(economy.Extract(Node, "gold", 4)).IsEqual(0);
		AssertThat(depleted).IsEqual(0);
	}

	[TestCase]
	public void ConcurrentCollectorsSplitASourceWithoutMintingOrLosing()
	{
		var economy = new ResourceEconomy();
		economy.AddSalvage(Node, Wreck);
		var a = new ResourceStock(25);
		var b = new ResourceStock(25);
		var first = economy.ExtractInto(Node, "metal", a, 20, WorkerA);
		var second = economy.ExtractInto(Node, "metal", b, 20, WorkerB);
		AssertThat(first).IsEqual(20);
		AssertThat(second).IsEqual(10);
		AssertThat(a.Amount("metal") + b.Amount("metal") + economy.Remaining(Node, "metal")).IsEqual(30);
	}

	[TestCase]
	public void StaleRevisionExtractsNothing()
	{
		var economy = new ResourceEconomy();
		economy.AddSalvage(Node, Wreck);
		var stock = new ResourceStock();
		var seen = economy.Revision(Node);
		economy.ExtractInto(Node, "metal", stock, 1, WorkerA);
		AssertThat(economy.ExtractInto(Node, "metal", stock, 5, WorkerB, seen)).IsEqual(0);
		AssertThat(economy.ExtractInto(Node, "metal", stock, 5, WorkerB, economy.Revision(Node))).IsEqual(5);
		AssertThat(stock.Amount("metal")).IsEqual(6);
	}

	[TestCase]
	public void SalvageNeedsAnExplicitHostCallAndAPositiveYield()
	{
		var economy = new ResourceEconomy();
		AssertThat(economy.HasNode(Node)).IsFalse();
		AssertThat(economy.AddSalvage(Node, new ResourceQuantity[] { new("metal", 0) })).IsFalse();
		AssertThat(economy.AddSalvage(Node, new ResourceQuantity[] { new("metal", -1) })).IsFalse();
		AssertThat(economy.AddSalvage(Node, new ResourceQuantity[] { new("metal", 0), new("fuel", 4) })).IsTrue();
		AssertThat(economy.TypesOf(Node).Count).IsEqual(1);
	}

	[TestCase]
	public void RemovedSourceGivesNothingAndEmitsNothing()
	{
		var economy = new ResourceEconomy();
		var events = 0;
		economy.Collected += _ => events++;
		economy.Depleted += _ => events++;
		economy.AddSalvage(Node, Wreck);
		economy.RemoveNode(Node);
		AssertThat(economy.ExtractInto(Node, "metal", new ResourceStock(), 5)).IsEqual(0);
		AssertThat(events).IsEqual(0);
	}
}
