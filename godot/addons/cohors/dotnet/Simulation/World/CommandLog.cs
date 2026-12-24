namespace Cohors.Simulation;

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using Cohors.Core;
using Cohors.Movement;

/// <summary>One submitted batch: the tick it was submitted at (applied by the next step) and its commands in order.</summary>
public sealed record CommandBatch(ulong Tick, SimCommand[] Commands);

/// <summary>
/// A serializable command log (M4-07): batches in submission order, each with its tick, so batch
/// boundaries survive a round trip. Text format, one line per header or command; floats are written as
/// their exact bit patterns in hex so a round trip is lossless.
/// <code>
/// cohors-command-log 2
/// batch &lt;tick&gt; &lt;count&gt;
/// &lt;kind&gt; &lt;idPacked,idPacked,...&gt; &lt;xBits&gt; &lt;yBits&gt; &lt;radiusBits&gt; &lt;policy&gt;
/// </code>
/// </summary>
public sealed class CommandLog
{
	private const string Header = "cohors-command-log 2";

	private readonly List<CommandBatch> _batches = new();

	public IReadOnlyList<CommandBatch> Batches => _batches;

	public void Record(ulong tick, ReadOnlySpan<SimCommand> commands)
	{
		if (_batches.Count > 0 && tick < _batches[^1].Tick)
		{
			throw new ArgumentException("batch ticks must not decrease", nameof(tick));
		}
		_batches.Add(new CommandBatch(tick, commands.ToArray()));
	}

	public string Serialize()
	{
		var sb = new StringBuilder();
		sb.Append(Header).Append('\n');
		foreach (var batch in _batches)
		{
			sb.Append("batch ").Append(batch.Tick.ToString(CultureInfo.InvariantCulture)).Append(' ')
				.Append(batch.Commands.Length.ToString(CultureInfo.InvariantCulture)).Append('\n');
			foreach (var c in batch.Commands)
			{
				sb.Append(((byte)c.Kind).ToString(CultureInfo.InvariantCulture)).Append(' ')
					.Append(string.Join(',', (c.Recipients ?? Array.Empty<EntityId>()).Select(r => r.Packed.ToString(CultureInfo.InvariantCulture)))).Append(' ')
					.Append(Bits(c.Target.X)).Append(' ').Append(Bits(c.Target.Y)).Append(' ').Append(Bits(c.Radius)).Append(' ')
					.Append(((byte)c.Policy).ToString(CultureInfo.InvariantCulture)).Append('\n');
			}
		}
		return sb.ToString();
	}

	/// <summary>Parses a serialized log; throws <see cref="FormatException"/> on malformed input.</summary>
	public static CommandLog Parse(string text)
	{
		var lines = text.Split('\n', StringSplitOptions.RemoveEmptyEntries);
		if (lines.Length == 0 || lines[0] != Header)
		{
			throw new FormatException("missing command log header");
		}
		var log = new CommandLog();
		var line = 1;
		while (line < lines.Length)
		{
			var head = lines[line++].Split(' ');
			if (head.Length != 3 || head[0] != "batch")
			{
				throw new FormatException($"bad batch header at line {line}");
			}
			var tick = ulong.Parse(head[1], CultureInfo.InvariantCulture);
			var count = int.Parse(head[2], CultureInfo.InvariantCulture);
			if (count < 0 || count > lines.Length - line)
			{
				throw new FormatException($"bad command count at line {line}");
			}
			var commands = new SimCommand[count];
			for (var i = 0; i < count; i++)
			{
				var f = lines[line++].Split(' ');
				if (f.Length != 6)
				{
					throw new FormatException($"bad command at line {line}");
				}
				var recipients = f[1].Length == 0 ? Array.Empty<EntityId>() : f[1].Split(',').Select(text =>
				{
					var packed = ulong.Parse(text, CultureInfo.InvariantCulture);
					return new EntityId((uint)(packed & 0xFFFFFFFF), (uint)(packed >> 32));
				}).ToArray();
				commands[i] = new SimCommand((SimCommandKind)byte.Parse(f[0], CultureInfo.InvariantCulture),
					recipients,
					new Vec2(FromBits(f[2]), FromBits(f[3])), FromBits(f[4]), (OrderPolicy)byte.Parse(f[5], CultureInfo.InvariantCulture));
			}
			if (log._batches.Count > 0 && tick < log._batches[^1].Tick)
			{
				throw new FormatException($"batch ticks decrease at line {line}");
			}
			log._batches.Add(new CommandBatch(tick, commands));
		}
		return log;
	}

	private static string Bits(float v) => BitConverter.SingleToUInt32Bits(v).ToString("x8", CultureInfo.InvariantCulture);

	private static float FromBits(string s) => BitConverter.UInt32BitsToSingle(uint.Parse(s, NumberStyles.HexNumber, CultureInfo.InvariantCulture));
}

/// <summary>Runs a world from a seed, initial units and a command log, collecting a state hash per tick.</summary>
public static class SimulationReplay
{
	/// <summary>
	/// Creates a fresh world with <paramref name="config"/>, creates the (ground) units, then for each tick submits the
	/// batches logged for that tick (as separate batches, in log order) and steps. Returns the hash after each step.
	/// </summary>
	public static ulong[] Run(SimulationConfig config, ReadOnlySpan<Vec2> units, CommandLog log, int ticks, out SimulationWorld world) =>
		Run(config, units, ReadOnlySpan<SimUnitProfile>.Empty, log, ticks, out world);

	/// <summary>As <see cref="Run(SimulationConfig, ReadOnlySpan{Vec2}, CommandLog, int, out SimulationWorld)"/>, with one height profile per unit (#350).</summary>
	public static ulong[] Run(SimulationConfig config, ReadOnlySpan<Vec2> units, ReadOnlySpan<SimUnitProfile> profiles, CommandLog log,
		int ticks, out SimulationWorld world)
	{
		world = new SimulationWorld(config);
		world.CreateUnits(units, profiles);
		var hashes = new ulong[ticks];
		var next = 0;
		var batches = log.Batches;
		for (var t = 0; t < ticks; t++)
		{
			while (next < batches.Count && batches[next].Tick == world.Tick)
			{
				world.SubmitCommands(batches[next++].Commands);
			}
			world.Step();
			hashes[t] = world.ComputeStateHash();
		}
		return hashes;
	}
}
