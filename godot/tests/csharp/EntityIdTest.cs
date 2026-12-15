namespace RTSFramework.Tests;

using System.Collections.Generic;
using System.Globalization;
using System.Text.Json;
using GdUnit4;
using Godot;
using RTSFramework.Core;
using static GdUnit4.Assertions;

/// <summary>
/// M1-01: EntityId (C-01) against the shared vectors in tests/data/entity_id_vectors.json, which the
/// GDScript suite (tests/gdscript/test_entity_id.gd) also runs.
/// </summary>
[TestSuite]
[RequireGodotRuntime]
public class EntityIdTest
{
	private static JsonElement Vectors() =>
		JsonDocument.Parse(Godot.FileAccess.GetFileAsString("res://tests/data/entity_id_vectors.json")).RootElement;

	private static uint U32(JsonElement element, string name) =>
		uint.Parse(element.GetProperty(name).GetString()!, CultureInfo.InvariantCulture);

	[TestCase]
	public void SharedVectors()
	{
		foreach (var vector in Vectors().GetProperty("vectors").EnumerateArray())
		{
			var note = vector.GetProperty("note").GetString();
			var id = new EntityId(U32(vector, "index"), U32(vector, "generation"));
			AssertThat(id.ToHex()).OverrideFailureMessage($"hex: {note}").IsEqual(vector.GetProperty("packed_hex").GetString());
			var signedValue = long.Parse(vector.GetProperty("packed_signed").GetString()!, CultureInfo.InvariantCulture);
			AssertThat(id.ToGodot()).OverrideFailureMessage($"godot: {note}").IsEqual(signedValue);
			AssertThat(EntityId.FromGodot(signedValue) == id).OverrideFailureMessage($"round trip: {note}").IsTrue();
			var packed = ulong.Parse(vector.GetProperty("packed_hex").GetString()!, NumberStyles.HexNumber, CultureInfo.InvariantCulture);
			AssertThat(EntityId.FromPacked(packed).Index).IsEqual(id.Index);
			AssertThat(EntityId.FromPacked(packed).Generation).IsEqual(id.Generation);
			AssertThat(id.IsValid).OverrideFailureMessage($"valid: {note}").IsEqual(vector.GetProperty("valid").GetBoolean());
			AssertThat(id.ToString()).OverrideFailureMessage($"format: {note}").IsEqual(vector.GetProperty("format").GetString());
		}
	}

	[TestCase]
	public void InvalidSentinelAndGenerationZero()
	{
		AssertThat(EntityId.Invalid.ToHex()).IsEqual(Vectors().GetProperty("invalid_packed_hex").GetString());
		AssertThat(EntityId.Invalid.IsValid).IsFalse();
		AssertThat(new EntityId(0, 0).IsValid).IsFalse();
		AssertThat(new EntityId(0, EntityId.FirstGeneration).IsValid).IsTrue();
		AssertThat(default(EntityId).IsValid).IsFalse();
	}

	[TestCase]
	public void NextGenerationSkipsZero()
	{
		foreach (var step in Vectors().GetProperty("next_generation").EnumerateArray())
		{
			AssertThat(EntityId.NextGeneration(U32(step, "from"))).IsEqual(U32(step, "to"));
		}
	}

	[TestCase]
	public void EqualityAndHashingAreStableForKeys()
	{
		var a = new EntityId(5, EntityId.MaxGeneration);
		var b = new EntityId(5, 1);
		var table = new Dictionary<EntityId, string> { [a] = "a", [b] = "b" };
		AssertThat(table[new EntityId(5, EntityId.MaxGeneration)]).IsEqual("a");
		AssertThat(table.ContainsKey(new EntityId(5, 2))).IsFalse();
		AssertThat(new HashSet<EntityId> { a, new EntityId(5, EntityId.MaxGeneration) }.Count).IsEqual(1);
		AssertThat(a.GetHashCode()).IsEqual(new EntityId(5, EntityId.MaxGeneration).GetHashCode());
		AssertThat(a != b).IsTrue();
	}
}
