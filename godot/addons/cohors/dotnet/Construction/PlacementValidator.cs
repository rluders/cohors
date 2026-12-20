namespace RTSFramework.Construction;

using System;
using System.Collections.Generic;
using RTSFramework.Core;

/// <summary>
/// Read-only placement validation. Checks the request, the owner, the footprint against the world
/// adapter, then every constraint in registration order, and reports all violations. Never changes the
/// world: a preview and the validation inside a commit run this same code.
/// </summary>
public sealed class PlacementValidator
{
	private readonly IPlacementWorld? _world;
	private readonly List<IPlacementConstraint> _constraints = new();
	private readonly Func<EntityId, bool>? _ownerIsLive;

	/// <param name="world">The host adapter. Null is allowed: every validation then rejects as <see cref="PlacementReason.NoWorld"/>.</param>
	/// <param name="ownerIsLive">Optional: false for an owner that no longer exists (stale <see cref="EntityId"/>).</param>
	public PlacementValidator(IPlacementWorld? world, Func<EntityId, bool>? ownerIsLive = null)
	{
		_world = world;
		_ownerIsLive = ownerIsLive;
	}

	public IPlacementWorld? World => _world;

	public int ConstraintCount => _constraints.Count;

	/// <summary>Adds a game rule. Constraints run in the order added, so results are deterministic.</summary>
	public void AddConstraint(IPlacementConstraint constraint)
	{
		ArgumentNullException.ThrowIfNull(constraint);
		_constraints.Add(constraint);
	}

	public bool RemoveConstraint(IPlacementConstraint constraint) => _constraints.Remove(constraint);

	/// <summary>Validates without mutating anything. <see cref="PlacementRequest.ExpectedRevision"/> is ignored here; see <see cref="ValidateForCommit"/>.</summary>
	public PlacementResult Preview(PlacementRequest request) => Validate(request, checkRevision: false, out _);

	internal PlacementResult ValidateForCommit(PlacementRequest request, out PlacementShape? shape) =>
		Validate(request, checkRevision: true, out shape);

	private PlacementResult Validate(PlacementRequest request, bool checkRevision, out PlacementShape? shape)
	{
		ArgumentNullException.ThrowIfNull(request);
		shape = null;
		if (_world is null)
		{
			return PlacementResult.Reject(0, new PlacementViolation(PlacementReason.NoWorld, "", "no placement world is configured"));
		}
		var revision = _world.Revision;
		var problem = request.Validate();
		if (problem.Length > 0)
		{
			return PlacementResult.Reject(revision, new PlacementViolation(PlacementReason.InvalidRequest, "", problem));
		}
		var violations = new List<PlacementViolation>();
		if (request.Owner.IsValid && _ownerIsLive is not null && !_ownerIsLive(request.Owner))
		{
			violations.Add(new PlacementViolation(PlacementReason.StaleOwner, "", "owner is no longer live"));
		}
		if (checkRevision && request.ExpectedRevision is { } expected && expected != revision)
		{
			violations.Add(new PlacementViolation(PlacementReason.StaleRevision, "", $"preview saw revision {expected}, world is at {revision}"));
		}
		var placed = request.Footprint!.ToWorld(request.Position, request.RotationRadians);
		switch (_world.Query(placed))
		{
			case FootprintStatus.OutOfBounds:
				violations.Add(new PlacementViolation(PlacementReason.OutOfBounds, "", "footprint leaves the world"));
				break;
			case FootprintStatus.Blocked:
				violations.Add(new PlacementViolation(PlacementReason.Occupied, "", "footprint overlaps occupied space"));
				break;
		}
		foreach (var constraint in _constraints)
		{
			var why = constraint.Check(request, placed);
			if (why is not null)
			{
				violations.Add(new PlacementViolation(PlacementReason.Constraint, constraint.Name, why));
			}
		}
		if (violations.Count > 0)
		{
			return PlacementResult.Reject(revision, violations.ToArray());
		}
		shape = placed;
		return PlacementResult.Ok(revision);
	}
}
