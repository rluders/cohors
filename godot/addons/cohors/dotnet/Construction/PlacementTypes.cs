namespace RTSFramework.Construction;

using System;
using System.Collections.Generic;
using RTSFramework.Core;

/// <summary>
/// A point on the ground plane, in world units. 2D hosts map their XY to (X, Y); 3D hosts map their XZ
/// to (X, Y) with <see cref="FromXZ"/>. Height is not part of the contract (first slice: ground-plane
/// footprints only).
/// </summary>
public readonly record struct PlacementPoint(double X, double Y)
{
	public static PlacementPoint FromXZ(double x, double z) => new(x, z);

	public bool IsFinite => double.IsFinite(X) && double.IsFinite(Y);
}

/// <summary>
/// A building footprint: a simple polygon in local units around the pivot (0, 0). The framework does
/// not rasterise it: the host's <see cref="IPlacementWorld"/> decides what the polygon covers, so any
/// grid, hex layout or continuous world works.
/// </summary>
public sealed class Footprint
{
	private readonly PlacementPoint[] _outline;

	public Footprint(IReadOnlyList<PlacementPoint> outline)
	{
		ArgumentNullException.ThrowIfNull(outline);
		_outline = new PlacementPoint[outline.Count];
		for (var i = 0; i < _outline.Length; i++)
		{
			_outline[i] = outline[i];
		}
	}

	public IReadOnlyList<PlacementPoint> Outline => _outline;

	/// <summary>An axis-aligned rectangle centred on the pivot.</summary>
	public static Footprint Rectangle(double width, double depth)
	{
		var hx = width / 2;
		var hy = depth / 2;
		return new Footprint(new[]
		{
			new PlacementPoint(-hx, -hy), new PlacementPoint(hx, -hy),
			new PlacementPoint(hx, hy), new PlacementPoint(-hx, hy),
		});
	}

	/// <summary>"" when usable, else the reason: at least 3 finite points and a non-zero area.</summary>
	public string Validate()
	{
		if (_outline.Length < 3)
		{
			return "footprint needs at least 3 points";
		}
		double twiceArea = 0;
		for (var i = 0; i < _outline.Length; i++)
		{
			var a = _outline[i];
			var b = _outline[(i + 1) % _outline.Length];
			if (!a.IsFinite)
			{
				return "footprint has a non-finite point";
			}
			twiceArea += a.X * b.Y - b.X * a.Y;
		}
		return twiceArea == 0 ? "footprint has no area" : "";
	}

	/// <summary>
	/// The outline in world space: rotated about the pivot, then moved to <paramref name="position"/>.
	/// Quarter turns use exact sine and cosine so axis-aligned footprints stay bit-exact on every platform.
	/// </summary>
	public PlacementShape ToWorld(PlacementPoint position, double rotationRadians)
	{
		var (sin, cos) = SinCos(rotationRadians);
		var world = new PlacementPoint[_outline.Length];
		double minX = double.PositiveInfinity, minY = double.PositiveInfinity;
		double maxX = double.NegativeInfinity, maxY = double.NegativeInfinity;
		for (var i = 0; i < world.Length; i++)
		{
			var p = _outline[i];
			var x = p.X * cos - p.Y * sin + position.X;
			var y = p.X * sin + p.Y * cos + position.Y;
			world[i] = new PlacementPoint(x, y);
			minX = Math.Min(minX, x);
			minY = Math.Min(minY, y);
			maxX = Math.Max(maxX, x);
			maxY = Math.Max(maxY, y);
		}
		return new PlacementShape(position, rotationRadians, world, new PlacementPoint(minX, minY), new PlacementPoint(maxX, maxY));
	}

	private static (double Sin, double Cos) SinCos(double radians)
	{
		var quarters = radians / (Math.PI / 2);
		var rounded = Math.Round(quarters);
		if (Math.Abs(quarters - rounded) < 1e-12)
		{
			return (((long)rounded & 3L) switch { 1 => 1.0, 3 => -1.0, _ => 0.0 },
				((long)rounded & 3L) switch { 0 => 1.0, 2 => -1.0, _ => 0.0 });
		}
		return (Math.Sin(radians), Math.Cos(radians));
	}
}

/// <summary>A footprint placed in the world: what an adapter and a constraint look at.</summary>
public sealed record PlacementShape(
	PlacementPoint Position, double RotationRadians, IReadOnlyList<PlacementPoint> Outline,
	PlacementPoint BoundsMin, PlacementPoint BoundsMax);

/// <summary>Opaque handle to occupancy an <see cref="IPlacementWorld"/> reserved.</summary>
public readonly record struct ReservationToken(long Value)
{
	public static readonly ReservationToken None = new(0);

	public bool IsValid => Value != 0;
}

/// <summary>Identity of a construction site; sequential from 1 in commit order, so a replay repeats it.</summary>
public readonly record struct ConstructionSiteId(long Value)
{
	public static readonly ConstructionSiteId None = new(0);

	public bool IsValid => Value > 0;
}

/// <summary>What the world says about a footprint, ignoring game rules.</summary>
public enum FootprintStatus
{
	Free,
	OutOfBounds,
	Blocked,
}

/// <summary>
/// The host's spatial representation (the placement adapter). The framework assumes no grid: the host
/// maps footprints onto whatever it has (a navigation grid, hex cells, a continuous index). Contract:
/// <list type="bullet">
/// <item><see cref="Query"/> never changes state.</item>
/// <item><see cref="TryReserve"/> is atomic: it either reserves the whole footprint or nothing, and two
/// overlapping reservations can never both succeed. A host that cannot guarantee this must not
/// implement the interface; the commit then fails rather than placing best-effort.</item>
/// <item><see cref="Release"/> returns true only for the call that actually released a live token.</item>
/// <item><see cref="Revision"/> changes whenever occupancy or terrain changes.</item>
/// </list>
/// </summary>
public interface IPlacementWorld
{
	long Revision { get; }

	FootprintStatus Query(PlacementShape shape);

	bool TryReserve(PlacementShape shape, out ReservationToken token);

	bool Release(ReservationToken token);

	bool IsReserved(ReservationToken token);
}

/// <summary>
/// A game rule on top of occupancy: terrain, slope, proximity, territory, allowed regions. Pure: it must
/// not change state, because it runs for previews too.
/// </summary>
public interface IPlacementConstraint
{
	string Name { get; }

	/// <summary>Null when the placement is allowed, else why not.</summary>
	string? Check(PlacementRequest request, PlacementShape shape);
}

/// <summary>Adapts a delegate to <see cref="IPlacementConstraint"/>.</summary>
public sealed class DelegatePlacementConstraint : IPlacementConstraint
{
	private readonly Func<PlacementRequest, PlacementShape, string?> _check;

	public DelegatePlacementConstraint(string name, Func<PlacementRequest, PlacementShape, string?> check)
	{
		Name = name;
		_check = check ?? throw new ArgumentNullException(nameof(check));
	}

	public string Name { get; }

	public string? Check(PlacementRequest request, PlacementShape shape) => _check(request, shape);
}

/// <summary>
/// One placement, in world units. <see cref="DefinitionKey"/> and <see cref="Payload"/> are opaque to the
/// framework (the game keeps what they mean). <see cref="ExpectedRevision"/> pins a commit to the
/// revision a preview saw: when set and the world has moved on, the commit is rejected as stale.
/// </summary>
public sealed record PlacementRequest
{
	public long RequestId { get; init; }
	public EntityId Owner { get; init; } = EntityId.Invalid;
	public string DefinitionKey { get; init; } = "";
	public Footprint? Footprint { get; init; }
	public PlacementPoint Position { get; init; }
	public double RotationRadians { get; init; }
	/// <summary>Integer work units the site needs before it completes; must be positive.</summary>
	public long RequiredWork { get; init; }
	/// <summary>Work added per simulation <see cref="ConstructionSystem.Step"/>, for self-building sites. 0 = builders only.</summary>
	public long PassiveWorkPerTick { get; init; }
	public long? ExpectedRevision { get; init; }
	public object? Payload { get; init; }

	/// <summary>"" when well-formed, else the reason.</summary>
	public string Validate()
	{
		if (DefinitionKey.Length == 0)
		{
			return "definition key is empty";
		}
		if (Footprint is null)
		{
			return "footprint is missing";
		}
		var problem = Footprint.Validate();
		if (problem.Length > 0)
		{
			return problem;
		}
		if (!Position.IsFinite || !double.IsFinite(RotationRadians))
		{
			return "position or rotation is not finite";
		}
		if (RequiredWork <= 0)
		{
			return "required work must be positive";
		}
		return PassiveWorkPerTick < 0 ? "passive work must not be negative" : "";
	}
}

public enum PlacementStatus
{
	Accepted,
	Rejected,
}

public enum PlacementReason
{
	None,
	InvalidRequest,
	NoWorld,
	StaleOwner,
	OutOfBounds,
	Occupied,
	Constraint,
	StaleRevision,
	DuplicateRequest,
	ReservationFailed,
}

/// <summary>One reason a placement is not allowed. <see cref="Source"/> names the constraint, if any.</summary>
public readonly record struct PlacementViolation(PlacementReason Reason, string Source, string Detail);

/// <summary>
/// Answer to a preview or a commit. <see cref="Reason"/> is the first violation; <see cref="Violations"/>
/// lists all of them, so a UI can explain everything at once. <see cref="WorldRevision"/> is the revision
/// the answer was computed at. <see cref="Site"/> is set on an accepted commit only.
/// </summary>
public sealed record PlacementResult(
	PlacementStatus Status, PlacementReason Reason, IReadOnlyList<PlacementViolation> Violations,
	long WorldRevision, ConstructionSiteId Site)
{
	public bool Accepted => Status == PlacementStatus.Accepted;

	internal static PlacementResult Ok(long revision, ConstructionSiteId site = default) =>
		new(PlacementStatus.Accepted, PlacementReason.None, Array.Empty<PlacementViolation>(), revision, site);

	internal static PlacementResult Reject(long revision, params PlacementViolation[] violations) =>
		new(PlacementStatus.Rejected, violations[0].Reason, violations, revision, ConstructionSiteId.None);
}
