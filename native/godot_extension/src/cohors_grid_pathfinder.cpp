#include "cohors_grid_pathfinder.hpp"

#include <algorithm>
#include <vector>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>

namespace cohors {

bool CohorsGridPathfinder::set_grid(int32_t width, int32_t height, const godot::PackedInt32Array &cost,
        const godot::PackedByteArray &blocked) {
    std::vector<uint16_t> costs(static_cast<size_t>(cost.size()));
    const int32_t *source = cost.ptr();
    for (size_t i = 0; i < costs.size(); ++i) {
        costs[i] = static_cast<uint16_t>(std::clamp<int32_t>(source[i], 1, 65535));
    }
    const bool ok = grid_.assign(width, height, costs,
            std::span<const uint8_t>(blocked.ptr(), static_cast<size_t>(blocked.size())));
    pathfinder_.invalidate_costs();
    return ok;
}

godot::Dictionary CohorsGridPathfinder::find_paths(const godot::PackedInt32Array &queries, int32_t algorithm,
        int32_t diagonal_policy, int32_t max_expansions) {
    const int64_t count = queries.size() / 4;
    godot::PackedInt32Array status;
    godot::PackedInt64Array cost;
    godot::PackedInt32Array expanded;
    godot::PackedInt32Array offsets;
    godot::PackedInt32Array cells;
    status.resize(count);
    cost.resize(count);
    expanded.resize(count);
    offsets.resize(count + 1);
    const int32_t *q = queries.ptr();
    std::vector<int32_t> flat;
    offsets.set(0, 0);
    for (int64_t i = 0; i < count; ++i) {
        const auto result = pathfinder_.find(grid_, {q[i * 4], q[i * 4 + 1]}, {q[i * 4 + 2], q[i * 4 + 3]},
                static_cast<rts_core::Algorithm>(algorithm), static_cast<rts_core::DiagonalPolicy>(diagonal_policy),
                max_expansions);
        status.set(i, static_cast<int32_t>(result.status));
        cost.set(i, result.cost);
        expanded.set(i, result.expanded);
        for (const auto &c : result.cells) {
            flat.push_back(c.x);
            flat.push_back(c.y);
        }
        offsets.set(i + 1, static_cast<int32_t>(flat.size() / 2));
    }
    cells.resize(static_cast<int64_t>(flat.size()));
    std::copy(flat.begin(), flat.end(), cells.ptrw());
    godot::Dictionary out;
    out["status"] = status;
    out["cost"] = cost;
    out["expanded"] = expanded;
    out["offsets"] = offsets;
    out["cells"] = cells;
    return out;
}

void CohorsGridPathfinder::_bind_methods() {
    godot::ClassDB::bind_method(godot::D_METHOD("set_grid", "width", "height", "cost", "blocked"), &CohorsGridPathfinder::set_grid);
    godot::ClassDB::bind_method(godot::D_METHOD("get_width"), &CohorsGridPathfinder::get_width);
    godot::ClassDB::bind_method(godot::D_METHOD("get_height"), &CohorsGridPathfinder::get_height);
    godot::ClassDB::bind_method(godot::D_METHOD("find_paths", "queries", "algorithm", "diagonal_policy", "max_expansions"),
            &CohorsGridPathfinder::find_paths);
}

}  // namespace cohors
