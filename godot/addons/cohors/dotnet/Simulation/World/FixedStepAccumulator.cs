namespace Cohors.Simulation;

using System;

/// <summary>
/// The fixed-tick accumulator (C-12, M4-01). It lives outside <see cref="SimulationWorld"/>: the
/// host (the Node driver) feeds it frame time and runs the world that many whole steps, so the world
/// only ever sees the fixed <see cref="StepSeconds"/>.
///
/// Spiral-of-death guard: when a frame is so late that more than <see cref="MaxCatchUpSteps"/> steps
/// are owed, only the cap is run and the rest of the owed time is dropped (never carried over), so a
/// slow step cannot make the next frame owe even more. The dropped steps are reported in
/// <see cref="LastDroppedSteps"/> and <see cref="TotalDroppedSteps"/>; the simulation falls behind
/// real time by that amount instead of freezing the host. Negative, NaN, and infinite frame times add nothing.
/// </summary>
public sealed class FixedStepAccumulator
{
	public const double DefaultTickRate = 30.0;
	public const int DefaultMaxCatchUpSteps = 5;

	private double _accumulated;

	public FixedStepAccumulator(double tickRate = DefaultTickRate, int maxCatchUpSteps = DefaultMaxCatchUpSteps)
	{
		if (!(tickRate > 0.0) || !double.IsFinite(tickRate))
		{
			throw new ArgumentOutOfRangeException(nameof(tickRate), "tick rate must be a positive finite number");
		}
		if (maxCatchUpSteps < 1)
		{
			throw new ArgumentOutOfRangeException(nameof(maxCatchUpSteps), "at least one catch-up step is required");
		}
		StepSeconds = 1.0 / tickRate;
		MaxCatchUpSteps = maxCatchUpSteps;
	}

	public double StepSeconds { get; }
	public int MaxCatchUpSteps { get; }

	/// <summary>Steps dropped by the cap in the last <see cref="Advance"/> call.</summary>
	public int LastDroppedSteps { get; private set; }

	/// <summary>Steps dropped by the cap since creation.</summary>
	public long TotalDroppedSteps { get; private set; }

	/// <summary>How far into the next step the accumulated time is, 0 to 1 (for presentation interpolation).</summary>
	public double Alpha => _accumulated / StepSeconds;

	/// <summary>Adds <paramref name="frameSeconds"/> and returns how many world steps to run now (at most the cap).</summary>
	public int Advance(double frameSeconds)
	{
		LastDroppedSteps = 0;
		if (double.IsFinite(frameSeconds) && frameSeconds > 0.0)
		{
			_accumulated += frameSeconds;
		}
		var owed = (long)Math.Floor(_accumulated / StepSeconds + 1e-9);
		if (owed <= 0)
		{
			return 0;
		}
		var run = (int)Math.Min(owed, MaxCatchUpSteps);
		_accumulated -= owed * StepSeconds;
		if (_accumulated < 0.0)
		{
			_accumulated = 0.0;
		}
		LastDroppedSteps = (int)(owed - run);
		TotalDroppedSteps += LastDroppedSteps;
		return run;
	}

	public void Reset()
	{
		_accumulated = 0.0;
		LastDroppedSteps = 0;
	}
}
