#pragma once

#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include "cohors_flow_field.hpp"

#include "rts_core/grid.hpp"
#include "rts_core/pathfinding.hpp"

namespace cohors {

/// The native grid pathfinder (M2-09): holds an rts_core::GridMap and answers batches of A* or
/// Dijkstra queries. Grid and queries cross the boundary as packed arrays, once per call; no
/// per-cell call crosses it.
class CohorsGridPathfinder : public godot::RefCounted {
    GDCLASS(CohorsGridPathfinder, godot::RefCounted)

public:
    /// Replaces the grid from row-major arrays (index = y * width + x): costs as 1/100 multipliers
    /// (clamped to 1..65535), blocked as 0/1. False, and no change, on a size mismatch.
    bool set_grid(int32_t width, int32_t height, const godot::PackedInt32Array &cost, const godot::PackedByteArray &blocked);

    int32_t get_width() const { return grid_.width(); }
    int32_t get_height() const { return grid_.height(); }

    /// Queries are [start_x, start_y, goal_x, goal_y] per query. Returns {
    ///   "status": PackedInt32Array (GridPathStatus per query),
    ///   "cost": PackedInt64Array, "expanded": PackedInt32Array,
    ///   "offsets": PackedInt32Array (query count + 1; query i owns cells offsets[i]..offsets[i+1]),
    ///   "cells": PackedInt32Array (x, y pairs, start to goal) }.
    godot::Dictionary find_paths(const godot::PackedInt32Array &queries, int32_t algorithm, int32_t diagonal_policy,
            int32_t max_expansions);

    /// The world layout (M2-10): cell size, origin, and chunk size, used by flow fields.
    void set_layout(float cell_size, const godot::Vector2 &origin, int32_t chunk_size);

    /// A flow field towards the goal cell, or null when the goal is outside the grid or blocked.
    godot::Ref<CohorsFlowField> build_flow_field(int32_t goal_x, int32_t goal_y, int32_t diagonal_policy) const;

protected:
    static void _bind_methods();

private:
    float cell_size_ = 1.0f;
    godot::Vector2 origin_;
    int32_t chunk_size_ = 32;
    rts_core::GridMap grid_;
    rts_core::Pathfinder pathfinder_;
};

}  // namespace cohors
