#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

#include "rts_core/flow_field.hpp"

namespace cohors {

/// A native flow field (M2-10), built by CohorsGridPathfinder.build_flow_field. Sampling is batched:
/// one packed array of positions in, one packed array of directions out, in order.
class CohorsFlowField : public godot::RefCounted {
    GDCLASS(CohorsFlowField, godot::RefCounted)

public:
    void init(rts_core::FlowField field, float cell_size, float origin_x, float origin_y);

    /// Unit directions on the grid plane; zero in the goal cell, unreachable cells, or outside.
    godot::PackedVector2Array sample_2d(const godot::PackedVector2Array &positions) const;
    /// As sample_2d on the (x, z) plane; y is 0.
    godot::PackedVector3Array sample_3d(const godot::PackedVector3Array &positions) const;

    /// Row-major chunk indices the build read, ascending.
    godot::PackedInt32Array get_dependencies() const;
    int32_t get_expanded() const { return field_.expanded; }
    int64_t get_bytes() const { return field_.bytes(); }
    /// Per cell: 0..7 neighbour index, 8 at the goal, 255 (-1) with no direction.
    godot::PackedByteArray get_direction_codes() const;
    godot::PackedInt64Array get_costs() const;

protected:
    static void _bind_methods();

private:
    rts_core::Cell cell_of(float x, float y) const;

    rts_core::FlowField field_;
    float cell_size_ = 1.0f;
    float origin_x_ = 0.0f;
    float origin_y_ = 0.0f;
};

}  // namespace cohors
