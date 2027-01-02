#pragma once

#include <cstdint>
#include <span>
#include <vector>

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

#include "rts_core/spatial_hash.hpp"
#include "rts_core/steering.hpp"

namespace cohors {

/// The native steering kernels (C-09, M3-05): one call computes the desired velocities of a whole
/// batch with rts_core::compute_desired_velocities. The packed layout and the empty-on-error rule are
/// those of the C# MovementBackend; 3D uses (x, z) and returns y = 0. The input vectors are copied
/// into scratch buffers that are reused between calls, so a batch allocates nothing per agent; the
/// integer and float arrays are read in place.
class CohorsSteering : public godot::RefCounted {
    GDCLASS(CohorsSteering, godot::RefCounted)

public:
    /// The steering values of a MovementProfile. False, and unconfigured, when they are impossible
    /// (non-finite, max_speed <= 0, a negative value, arrival_radius below arrival_tolerance).
    bool configure(float max_speed, float arrival_radius, float arrival_tolerance, float agent_radius,
            float separation_radius, float separation_weight, float avoidance_lookahead, float avoidance_weight);
    bool is_configured() const { return configured_; }

    godot::PackedVector2Array compute_desired_velocities_2d(const godot::PackedVector2Array &positions,
            const godot::PackedVector2Array &velocities, const godot::PackedVector2Array &targets,
            const godot::PackedByteArray &modes, const godot::PackedInt32Array &neighbor_offsets,
            const godot::PackedInt32Array &neighbor_indices, const godot::PackedFloat32Array &obstacles);
    godot::PackedVector3Array compute_desired_velocities_3d(const godot::PackedVector3Array &positions,
            const godot::PackedVector3Array &velocities, const godot::PackedVector3Array &targets,
            const godot::PackedByteArray &modes, const godot::PackedInt32Array &neighbor_offsets,
            const godot::PackedInt32Array &neighbor_indices, const godot::PackedFloat32Array &obstacles);

    /// compute_desired_velocities_2d over the batch's own neighbours (#568): every other agent within
    /// the configured separation radius, by distance then index, exactly the rows CohorsSpatialHash
    /// gives. The rows stay here: for a large crowd they are far bigger than the rest of the batch.
    godot::PackedVector2Array compute_crowd_velocities_2d(const godot::PackedVector2Array &positions,
            const godot::PackedVector2Array &velocities, const godot::PackedVector2Array &targets,
            const godot::PackedByteArray &modes, const godot::PackedFloat32Array &obstacles);
    /// The neighbours agent `index` had in the last compute_crowd_velocities_2d call; 0 outside it.
    int32_t get_crowd_neighbor_count(int32_t index) const;

protected:
    static void _bind_methods();

private:
    /// Validates and computes into out_; false (after push_error when malformed) on no result.
    bool run(const godot::PackedByteArray &modes, std::span<const int32_t> neighbor_offsets,
            std::span<const int32_t> neighbor_indices, const godot::PackedFloat32Array &obstacles);
    /// Fills crowd_offsets_ and crowd_indices_ for positions_; both empty without separation.
    bool find_crowd_neighbors();

    rts_core::SteeringConfig config_;
    bool configured_ = false;
    std::vector<rts_core::Vec2> positions_;
    std::vector<rts_core::Vec2> velocities_;
    std::vector<rts_core::Vec2> targets_;
    std::vector<rts_core::Vec2> out_;
    rts_core::SpatialHash crowd_hash_;
    rts_core::SpatialBatch crowd_rows_;
    std::vector<int64_t> crowd_ids_;
    std::vector<int32_t> crowd_offsets_;
    std::vector<int32_t> crowd_indices_;
};

}  // namespace cohors
