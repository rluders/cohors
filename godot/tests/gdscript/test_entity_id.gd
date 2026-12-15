extends GdUnitTestSuite
## M1-01: EntityId (C-01) against the shared vectors in tests/data/entity_id_vectors.json, which the C#
## suite (tests/csharp/EntityIdTest.cs) also runs.

const VECTORS := "res://tests/data/entity_id_vectors.json"


func _vectors() -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(VECTORS))


func test_shared_vectors() -> void:
	var data := _vectors()
	assert_array(data["vectors"]).is_not_empty()
	for vector: Dictionary in data["vectors"]:
		var index := String(vector["index"]).to_int()
		var generation := String(vector["generation"]).to_int()
		var id := EntityId.pack(index, generation)
		var note := String(vector["note"])
		assert_int(id).override_failure_message("pack: %s" % note).is_equal(String(vector["packed_signed"]).to_int())
		assert_str(EntityId.to_hex(id)).override_failure_message("hex: %s" % note).is_equal(vector["packed_hex"])
		assert_int(EntityId.index_of(id)).override_failure_message("index: %s" % note).is_equal(index)
		assert_int(EntityId.generation_of(id)).override_failure_message("generation: %s" % note).is_equal(generation)
		assert_bool(EntityId.is_valid(id)).override_failure_message("valid: %s" % note).is_equal(vector["valid"])
		assert_str(EntityId.format(id)).override_failure_message("format: %s" % note).is_equal(vector["format"])


func test_invalid_sentinel() -> void:
	assert_str(EntityId.to_hex(EntityId.INVALID)).is_equal(_vectors()["invalid_packed_hex"])
	assert_bool(EntityId.is_valid(EntityId.INVALID)).is_false()
	assert_int(EntityId.index_of(EntityId.INVALID)).is_equal(EntityId.INVALID_INDEX)
	assert_int(EntityId.generation_of(EntityId.INVALID)).is_equal(0)


func test_generation_zero_is_invalid_and_wrap_skips_it() -> void:
	assert_bool(EntityId.is_valid(EntityId.pack(0, 0))).is_false()
	assert_bool(EntityId.is_valid(EntityId.pack(0, EntityId.FIRST_GENERATION))).is_true()
	for step: Dictionary in _vectors()["next_generation"]:
		assert_int(EntityId.next_generation(String(step["from"]).to_int())).is_equal(String(step["to"]).to_int())


func test_round_trips_at_the_edges() -> void:
	for index: int in [0, 1, EntityId.MAX_INDEX]:
		for generation: int in [1, 2, 0x7FFFFFFF, 0x80000000, EntityId.MAX_GENERATION]:
			var id := EntityId.pack(index, generation)
			assert_int(EntityId.index_of(id)).is_equal(index)
			assert_int(EntityId.generation_of(id)).is_equal(generation)
			assert_bool(EntityId.is_valid(id)).is_true()


func test_ids_are_stable_dictionary_keys() -> void:
	var a := EntityId.pack(5, EntityId.MAX_GENERATION)
	var b := EntityId.pack(5, 1)
	var table := {a: "a", b: "b"}
	assert_str(table[EntityId.pack(5, EntityId.MAX_GENERATION)]).is_equal("a")
	assert_str(table[EntityId.pack(5, 1)]).is_equal("b")
	assert_int(table.size()).is_equal(2)
	# Same index, other generation: a different key (a stale ID never finds the new occupant).
	assert_bool(table.has(EntityId.pack(5, 2))).is_false()
	assert_int(hash(a)).is_equal(hash(EntityId.pack(5, EntityId.MAX_GENERATION)))
