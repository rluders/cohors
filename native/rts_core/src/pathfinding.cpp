#include "rts_core/pathfinding.hpp"

#include <algorithm>
#include <array>
#include <cstdlib>
#include <limits>

namespace rts_core {
namespace {

constexpr std::array<Cell, 8> kDirections{{
        {1, 0}, {-1, 0}, {0, 1}, {0, -1}, {1, 1}, {-1, 1}, {1, -1}, {-1, -1},
}};

}  // namespace

int64_t heuristic(Cell from, Cell to, DiagonalPolicy diagonals, int64_t scale) noexcept {
    if (scale == 0) {
        return 0;
    }
    const int64_t dx = std::abs(static_cast<int64_t>(from.x) - to.x);
    const int64_t dy = std::abs(static_cast<int64_t>(from.y) - to.y);
    if (diagonals == DiagonalPolicy::Never) {
        return (dx + dy) * kCardinalStep * scale;
    }
    const int64_t diagonal = std::min(dx, dy);
    const int64_t straight = std::max(dx, dy) - diagonal;
    return (diagonal * kDiagonalStep + straight * kCardinalStep) * scale;
}

void Pathfinder::prepare(size_t cells) {
    if (g_.size() != cells) {
        g_.assign(cells, 0);
        parent_.assign(cells, -1);
        seen_.assign(cells, 0);
        closed_.assign(cells, 0);
        stamp_ = 0;
    }
    if (++stamp_ == std::numeric_limits<uint32_t>::max()) {
        std::fill(seen_.begin(), seen_.end(), 0);
        std::fill(closed_.begin(), closed_.end(), 0);
        stamp_ = 1;
    }
    heap_.clear();
}

int64_t Pathfinder::min_cost(const GridMap &grid) {
    if (min_cost_valid_ && min_cost_grid_ == &grid) {
        return min_cost_;
    }
    int64_t lowest = UINT16_MAX;
    for (int32_t y = 0; y < grid.height(); ++y) {
        for (int32_t x = 0; x < grid.width(); ++x) {
            const Cell c{x, y};
            if (!grid.blocked(c)) {
                lowest = std::min<int64_t>(lowest, grid.cost(c));
            }
        }
    }
    min_cost_ = std::max<int64_t>(lowest, 1);
    min_cost_grid_ = &grid;
    min_cost_valid_ = true;
    return min_cost_;
}

PathResult Pathfinder::find(const GridMap &grid, Cell start, Cell goal, Algorithm algorithm, DiagonalPolicy diagonals,
        int32_t max_expansions) {
    PathResult result;
    if (!grid.in_bounds(start) || !grid.in_bounds(goal) || grid.blocked(goal)) {
        return result;
    }
    prepare(static_cast<size_t>(grid.width()) * static_cast<size_t>(grid.height()));
    const int32_t width = grid.width();
    const int64_t scale = algorithm == Algorithm::AStar ? min_cost(grid) : 0;
    const int32_t start_index = grid.index(start);
    const int32_t goal_index = grid.index(goal);
    const int directions = diagonals == DiagonalPolicy::Never ? 4 : 8;
    // Min-heap on (f, h, index): a total order, so the pop sequence is fully determined.
    const auto greater = [](const Entry &a, const Entry &b) {
        if (a.f != b.f) return a.f > b.f;
        if (a.h != b.h) return a.h > b.h;
        return a.index > b.index;
    };

    g_[start_index] = 0;
    parent_[start_index] = -1;
    seen_[start_index] = stamp_;
    const int64_t h0 = heuristic(start, goal, diagonals, scale);
    heap_.push_back({h0, h0, start_index});
    int32_t expanded = 0;
    while (!heap_.empty()) {
        std::pop_heap(heap_.begin(), heap_.end(), greater);
        const Entry top = heap_.back();
        heap_.pop_back();
        const int32_t index = top.index;
        if (closed_[index] == stamp_ || top.f - top.h != g_[index]) {
            continue;  // stale entry
        }
        if (index == goal_index) {
            for (int32_t i = goal_index; i != -1; i = parent_[i]) {
                result.cells.push_back({i % width, i / width});
            }
            std::reverse(result.cells.begin(), result.cells.end());
            result.status = PathStatus::Found;
            result.cost = g_[goal_index];
            result.expanded = expanded;
            return result;
        }
        if (expanded >= max_expansions) {
            result.status = PathStatus::BudgetExceeded;
            result.expanded = expanded;
            return result;
        }
        closed_[index] = stamp_;
        ++expanded;
        const int32_t x = index % width;
        const int32_t y = index / width;
        for (int d = 0; d < directions; ++d) {
            const Cell step = kDirections[static_cast<size_t>(d)];
            const Cell next{x + step.x, y + step.y};
            if (grid.blocked(next)) {
                continue;
            }
            const bool diagonal = step.x != 0 && step.y != 0;
            if (diagonal && diagonals == DiagonalPolicy::NoCornerCutting
                    && (grid.blocked({x + step.x, y}) || grid.blocked({x, y + step.y}))) {
                continue;
            }
            const int32_t next_index = grid.index(next);
            if (closed_[next_index] == stamp_) {
                continue;
            }
            const int64_t g = g_[index] + static_cast<int64_t>(grid.cost(next)) * (diagonal ? kDiagonalStep : kCardinalStep);
            if (seen_[next_index] == stamp_ && g >= g_[next_index]) {
                continue;
            }
            seen_[next_index] = stamp_;
            g_[next_index] = g;
            parent_[next_index] = index;
            const int64_t h = heuristic(next, goal, diagonals, scale);
            heap_.push_back({g + h, h, next_index});
            std::push_heap(heap_.begin(), heap_.end(), greater);
        }
    }
    result.status = PathStatus::Unreachable;
    result.expanded = expanded;
    return result;
}

}  // namespace rts_core
