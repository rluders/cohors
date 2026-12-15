#pragma once
// rts_core flow field (M2-10): a port of the C# FlowField. A reverse Dijkstra from the goal with the
// pathfinder's integer costs, neighbour order, and diagonal rules; ties keep the first neighbour.

#include <cstdint>
#include <limits>
#include <optional>
#include <vector>

#include "rts_core/grid.hpp"
#include "rts_core/pathfinding.hpp"

namespace rts_core {

inline constexpr int64_t kFlowUnreachable = std::numeric_limits<int64_t>::max();
/// Direction codes: 0..7 index the neighbour order (E, W, S, N, SE, SW, NE, NW).
inline constexpr int8_t kFlowAtGoal = 8;
inline constexpr int8_t kFlowNoDirection = -1;

struct FlowField {
    int32_t width = 0;
    int32_t height = 0;
    Cell goal;
    DiagonalPolicy diagonals = DiagonalPolicy::NoCornerCutting;
    std::vector<int64_t> cost;      // cost-to-goal per cell, kFlowUnreachable when none
    std::vector<int8_t> direction;  // per cell
    /// Row-major chunk indices (cy * chunks_x + cx) of every chunk the build read, ascending.
    std::vector<int32_t> dependencies;
    int32_t expanded = 0;

    /// The cell step towards the goal; (0, 0) at the goal, when unreachable, or outside the grid.
    Cell step_at(Cell c) const noexcept;
    /// Cost and direction per cell, plus dependencies.
    int64_t bytes() const noexcept;
};

/// The step for a direction code; (0, 0) for kFlowAtGoal, kFlowNoDirection, or anything else.
Cell flow_step(int8_t code) noexcept;

/// Builds the field; std::nullopt when the goal is outside the grid or blocked. chunk_size (>= 1)
/// only groups the dependency list.
std::optional<FlowField> build_flow_field(const GridMap &grid, Cell goal, DiagonalPolicy diagonals, int32_t chunk_size);

}  // namespace rts_core
