namespace RTSFramework.Upgrades;

using System.Collections.Generic;
using RTSFramework.Unlocks;

/// <summary>
/// The future-production side of upgrades (M10-07): per-team policy entries a C-18 host reads when it enqueues
/// an item. Applying an upgrade only adds entries here; it never edits a queue. An item already queued or in
/// progress keeps the values it was enqueued with; only items enqueued after the commit see the new policy.
/// Revoking removes the entries, again without touching queued items.
/// </summary>
public sealed class ProductionUpgradePolicies
{
	private readonly struct Entry
	{
		public readonly TeamId Team;
		public readonly UpgradeId Upgrade;
		public readonly int Application;
		public readonly UpgradeProductionEffect Effect;

		public Entry(TeamId team, UpgradeId upgrade, int application, UpgradeProductionEffect effect)
		{
			Team = team;
			Upgrade = upgrade;
			Application = application;
			Effect = effect;
		}
	}

	private readonly List<Entry> _entries = new();

	public int Count => _entries.Count;

	/// <summary>
	/// Sum of the team's values for <paramref name="key"/> that apply to <paramref name="producerKind"/>: entries
	/// for every producer ("") and for that kind. 0 when nothing applies. Summed in commit order, so replays agree.
	/// </summary>
	public float Total(TeamId team, string key, string producerKind = "")
	{
		var total = 0f;
		foreach (var e in _entries)
		{
			if (e.Team == team && e.Effect.Key == key
				&& (e.Effect.ProducerKind.Length == 0 || e.Effect.ProducerKind == producerKind))
			{
				total += e.Effect.Value;
			}
		}
		return total;
	}

	/// <summary>True when the team has at least one entry for the key.</summary>
	public bool Has(TeamId team, string key)
	{
		foreach (var e in _entries)
		{
			if (e.Team == team && e.Effect.Key == key) { return true; }
		}
		return false;
	}

	internal void Add(TeamId team, UpgradeId upgrade, int application, IReadOnlyList<UpgradeProductionEffect> effects)
	{
		foreach (var effect in effects) { _entries.Add(new Entry(team, upgrade, application, effect)); }
	}

	internal void RemoveApplication(TeamId team, UpgradeId upgrade, int application) =>
		_entries.RemoveAll(e => e.Team == team && e.Upgrade == upgrade && e.Application == application);

	internal void RemoveUpgrade(TeamId team, UpgradeId upgrade) =>
		_entries.RemoveAll(e => e.Team == team && e.Upgrade == upgrade);
}
