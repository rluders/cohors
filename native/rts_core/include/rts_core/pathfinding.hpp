#pragma once
// rts_core A* and Dijkstra (M2-09): a port of the C# GridPathfinder. Same integer costs, same
// neighbour order, same tie keys (f, then h, then cell index), so both produce the same paths.

#include <cstdint>
#include <vector>

#include "rts_core/grid.hpp"

namespace rts_core {

enum class Algorithm : int32_t { AStar = 0, Dijkstra = 1 };
/// Values match NavigationProfile.DiagonalPolicy and the C# DiagonalPolicy.
enum class DiagonalPolicy : int32_t { Never = 0, NoCornerCutting = 1, Always = 2 };
/// Values match the C# GridPathStatus.
enum class PathStatus : int32_t { Found = 0, Unreachable = 1, BudgetExceeded = 2, InvalidEndpoint = 3 };

inline constexpr int64_t kCardinalStep = 1000;
inline constexpr int64_t kDiagonalStep = 1414;

struct PathResult {
    PathStatus status = PathStatus::InvalidEndpoint;
    std::vector<Cell> cells;  // start to goal, inclusive; empty unless found
    int64_t cost = 0;
    int32_t expanded = 0;
};

/// Octile (Manhattan with Never) distance in step units times scale; 0 when scale is 0.
int64_t heuristic(Cell from, Cell to, DiagonalPolicy diagonals, int64_t scale) noexcept;

/// Reuses its buffers between queries on grids of the same size. Not thread-safe.
class Pathfinder {
public:
    PathResult find(const GridMap &grid, Cell start, Cell goal, Algorithm algorithm, DiagonalPolicy diagonals,
            int32_t max_expansions);

    /// The lowest walkable cell cost (at least 1); A* scales its heuristic by it. Callers that change
    /// the grid call invalidate_costs().
    int64_t min_cost(const GridMap &grid);
    void invalidate_costs() noexcept { min_cost_valid_ = false; }

private:
    struct Entry {
        int64_t f;
        int64_t h;
        int32_t index;
    };

    void prepare(size_t cells);

    std::vector<int64_t> g_;
    std::vector<int32_t> parent_;
    std::vector<uint32_t> seen_;
    std::vector<uint32_t> closed_;
    std::vector<Entry> heap_;
    uint32_t stamp_ = 0;
    bool min_cost_valid_ = false;
    int64_t min_cost_ = 1;
    const GridMap *min_cost_grid_ = nullptr;
};

}  // namespace rts_core
