#include "rts_core/flow_field.hpp"

#include <algorithm>
#include <array>
#include <queue>

namespace rts_core {
namespace {

constexpr std::array<Cell, 8> kDirections{{
        {1, 0}, {-1, 0}, {0, 1}, {0, -1}, {1, 1}, {-1, 1}, {1, -1}, {-1, -1},
}};
constexpr std::array<int8_t, 8> kOpposite{1, 0, 3, 2, 7, 6, 5, 4};

struct Entry {
    int64_t cost;
    int32_t index;
    bool operator>(const Entry &other) const noexcept {
        return cost != other.cost ? cost > other.cost : index > other.index;
    }
};

}  // namespace

Cell flow_step(int8_t code) noexcept {
    return code >= 0 && code < kFlowAtGoal ? kDirections[static_cast<size_t>(code)] : Cell{0, 0};
}

Cell FlowField::step_at(Cell c) const noexcept {
    if (c.x < 0 || c.y < 0 || c.x >= width || c.y >= height) {
        return {0, 0};
    }
    return flow_step(direction[static_cast<size_t>(c.y) * static_cast<size_t>(width) + static_cast<size_t>(c.x)]);
}

int64_t FlowField::bytes() const noexcept {
    return static_cast<int64_t>(cost.size()) * static_cast<int64_t>(sizeof(int64_t) + sizeof(int8_t))
            + static_cast<int64_t>(dependencies.size()) * 12;
}

std::optional<FlowField> build_flow_field(const GridMap &grid, Cell goal, DiagonalPolicy diagonals, int32_t chunk_size) {
    if (!grid.in_bounds(goal) || grid.blocked(goal) || chunk_size < 1) {
        return std::nullopt;
    }
    const int32_t width = grid.width();
    const int32_t height = grid.height();
    const auto cells = static_cast<size_t>(width) * static_cast<size_t>(height);
    const int32_t chunks_x = (width + chunk_size - 1) / chunk_size;
    const int32_t chunks_y = (height + chunk_size - 1) / chunk_size;
    std::vector<uint8_t> read(static_cast<size_t>(chunks_x) * static_cast<size_t>(chunks_y), 0);
    const auto mark = [&](Cell c) {
        if (grid.in_bounds(c)) {
            read[static_cast<size_t>((c.y / chunk_size) * chunks_x + c.x / chunk_size)] = 1;
        }
    };

    FlowField field;
    field.width = width;
    field.height = height;
    field.goal = goal;
    field.diagonals = diagonals;
    field.cost.assign(cells, kFlowUnreachable);
    field.direction.assign(cells, kFlowNoDirection);
    std::vector<uint8_t> settled(cells, 0);
    std::priority_queue<Entry, std::vector<Entry>, std::greater<>> open;
    const int directions = diagonals == DiagonalPolicy::Never ? 4 : 8;

    const int32_t goal_index = grid.index(goal);
    field.cost[static_cast<size_t>(goal_index)] = 0;
    field.direction[static_cast<size_t>(goal_index)] = kFlowAtGoal;
    mark(goal);
    open.push({0, goal_index});
    while (!open.empty()) {
        const Entry top = open.top();
        open.pop();
        const auto index = static_cast<size_t>(top.index);
        if (settled[index] != 0 || top.cost != field.cost[index]) {
            continue;
        }
        settled[index] = 1;
        ++field.expanded;
        const int32_t x = top.index % width;
        const int32_t y = top.index / width;
        const int64_t enter = grid.cost({x, y});
        for (int d = 0; d < directions; ++d) {
            const Cell step = kDirections[static_cast<size_t>(d)];
            const Cell neighbour{x + step.x, y + step.y};
            if (!grid.in_bounds(neighbour)) {
                continue;
            }
            mark(neighbour);
            if (grid.blocked(neighbour)) {
                continue;
            }
            const bool diagonal = step.x != 0 && step.y != 0;
            if (diagonal && diagonals == DiagonalPolicy::NoCornerCutting) {
                const Cell side_a{x + step.x, y};
                const Cell side_b{x, y + step.y};
                mark(side_a);
                mark(side_b);
                if (grid.blocked(side_a) || grid.blocked(side_b)) {
                    continue;
                }
            }
            const auto neighbour_index = static_cast<size_t>(grid.index(neighbour));
            if (settled[neighbour_index] != 0) {
                continue;
            }
            const int64_t candidate = top.cost + enter * (diagonal ? kDiagonalStep : kCardinalStep);
            if (candidate < field.cost[neighbour_index]) {
                field.cost[neighbour_index] = candidate;
                field.direction[neighbour_index] = kOpposite[static_cast<size_t>(d)];
                open.push({candidate, static_cast<int32_t>(neighbour_index)});
            }
        }
    }
    for (size_t i = 0; i < read.size(); ++i) {
        if (read[i] != 0) {
            field.dependencies.push_back(static_cast<int32_t>(i));
        }
    }
    return field;
}

}  // namespace rts_core
