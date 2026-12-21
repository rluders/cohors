#include "rts_core/spatial_hash.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>

namespace rts_core {

namespace {

constexpr double kIntMin = static_cast<double>(std::numeric_limits<int32_t>::min());
constexpr double kIntMax = static_cast<double>(std::numeric_limits<int32_t>::max());
constexpr double kInfinity = std::numeric_limits<double>::infinity();
constexpr size_t kMinMapCapacity = 16;

/// splitmix64 finaliser: cell keys and IDs are structured (high and low halves), so they are mixed
/// before masking.
uint64_t mix(uint64_t v) noexcept {
    v ^= v >> 30;
    v *= 0xbf58476d1ce4e5b9ULL;
    v ^= v >> 27;
    v *= 0x94d049bb133111ebULL;
    v ^= v >> 31;
    return v;
}

}  // namespace

// ---- FlatIndexMap -------------------------------------------------------------------------------

size_t FlatIndexMap::slot_of(int64_t key) const noexcept {
    return static_cast<size_t>(mix(static_cast<uint64_t>(key))) & (entries_.size() - 1);
}

int32_t FlatIndexMap::find(int64_t key) const noexcept {
    if (size_ == 0) {
        return -1;
    }
    const size_t mask = entries_.size() - 1;
    for (size_t i = slot_of(key);; i = (i + 1) & mask) {
        const Entry &e = entries_[i];
        if (e.value < 0) {
            return -1;
        }
        if (e.key == key) {
            return e.value;
        }
    }
}

void FlatIndexMap::put(int64_t key, int32_t value) {
    // Load factor at most 1/2.
    if ((size_ + 1) * 2 > entries_.size()) {
        grow();
    }
    const size_t mask = entries_.size() - 1;
    for (size_t i = slot_of(key);; i = (i + 1) & mask) {
        Entry &e = entries_[i];
        if (e.value < 0) {
            e = {key, value};
            ++size_;
            return;
        }
        if (e.key == key) {
            e.value = value;
            return;
        }
    }
}

int32_t FlatIndexMap::erase(int64_t key) noexcept {
    if (size_ == 0) {
        return -1;
    }
    const size_t mask = entries_.size() - 1;
    size_t i = slot_of(key);
    while (true) {
        if (entries_[i].value < 0) {
            return -1;
        }
        if (entries_[i].key == key) {
            break;
        }
        i = (i + 1) & mask;
    }
    const int32_t removed = entries_[i].value;
    // Backward-shift deletion: move later entries of the probe run into the hole when their home slot
    // does not lie (cyclically) between the hole and their position.
    size_t hole = i;
    for (size_t j = (i + 1) & mask; entries_[j].value >= 0; j = (j + 1) & mask) {
        const size_t home = slot_of(entries_[j].key);
        const bool stays = hole <= j ? (hole < home && home <= j) : (hole < home || home <= j);
        if (!stays) {
            entries_[hole] = entries_[j];
            hole = j;
        }
    }
    entries_[hole].value = -1;
    --size_;
    return removed;
}

void FlatIndexMap::clear() noexcept {
    for (auto &e : entries_) {
        e.value = -1;
    }
    size_ = 0;
}

void FlatIndexMap::grow() {
    std::vector<Entry> old;
    old.swap(entries_);
    entries_.assign(std::max(kMinMapCapacity, old.size() * 2), Entry{0, -1});
    size_ = 0;
    for (const auto &e : old) {
        if (e.value >= 0) {
            put(e.key, e.value);
        }
    }
}

// ---- SpatialHash --------------------------------------------------------------------------------

bool SpatialHash::valid_id(int64_t id) noexcept {
    const auto packed = static_cast<uint64_t>(id);
    return (packed & 0xFFFFFFFFu) != 0xFFFFFFFFu && (packed >> 32) != 0;
}

bool SpatialHash::set_cell_size(float cell_size) {
    if (!std::isfinite(cell_size) || !(cell_size > 0.0f)) {
        return false;
    }
    if (cell_size == cell_size_) {
        return true;
    }
    cell_size_ = cell_size;
    for (const auto &e : cell_by_key_.entries()) {
        if (e.value >= 0) {
            cells_[static_cast<size_t>(e.value)].points.clear();
            free_cells_.push_back(e.value);
        }
    }
    cell_by_key_.clear();
    for (const auto &e : slot_by_id_.entries()) {
        if (e.value >= 0) {
            const auto s = static_cast<size_t>(e.value);
            add_to_cell(e.value, cell_key(xs_[s], ys_[s]));
        }
    }
    return true;
}

bool SpatialHash::set_max_results(int32_t max_results) {
    if (max_results < 1) {
        return false;
    }
    max_results_ = max_results;
    return true;
}

bool SpatialHash::insert(int64_t id, float x, float y) {
    if (!valid_id(id) || !std::isfinite(x) || !std::isfinite(y) || slot_by_id_.contains(id)) {
        return false;
    }
    int32_t slot;
    if (!free_slots_.empty()) {
        slot = free_slots_.back();
        free_slots_.pop_back();
    } else {
        slot = new_slot();
    }
    const auto s = static_cast<size_t>(slot);
    ids_[s] = id;
    xs_[s] = x;
    ys_[s] = y;
    slot_by_id_.put(id, slot);
    add_to_cell(slot, cell_key(x, y));
    return true;
}

bool SpatialHash::update(int64_t id, float x, float y) {
    if (!std::isfinite(x) || !std::isfinite(y)) {
        return false;
    }
    const int32_t slot = slot_by_id_.find(id);
    if (slot < 0) {
        return false;
    }
    const auto s = static_cast<size_t>(slot);
    xs_[s] = x;
    ys_[s] = y;
    const int64_t k = cell_key(x, y);
    auto &cell = cells_[static_cast<size_t>(cell_of_[s])];
    if (k == cell.key) {
        auto &point = cell.points[static_cast<size_t>(index_in_cell_[s])];
        point.x = x;
        point.y = y;
    } else {
        remove_from_cell(slot);
        add_to_cell(slot, k);
    }
    return true;
}

bool SpatialHash::set(int64_t id, float x, float y) {
    return slot_by_id_.contains(id) ? update(id, x, y) : insert(id, x, y);
}

bool SpatialHash::remove(int64_t id) {
    const int32_t slot = slot_by_id_.erase(id);
    if (slot < 0) {
        return false;
    }
    remove_from_cell(slot);
    ids_[static_cast<size_t>(slot)] = 0;
    free_slots_.push_back(slot);
    return true;
}

bool SpatialHash::position(int64_t id, float &x, float &y) const {
    const int32_t slot = slot_by_id_.find(id);
    if (slot < 0) {
        x = y = 0.0f;
        return false;
    }
    x = xs_[static_cast<size_t>(slot)];
    y = ys_[static_cast<size_t>(slot)];
    return true;
}

void SpatialHash::clear() {
    for (const auto &e : cell_by_key_.entries()) {
        if (e.value >= 0) {
            cells_[static_cast<size_t>(e.value)].points.clear();
            free_cells_.push_back(e.value);
        }
    }
    cell_by_key_.clear();
    slot_by_id_.clear();
    free_slots_.clear();
    ids_.clear();
    xs_.clear();
    ys_.clear();
    cell_of_.clear();
    index_in_cell_.clear();
}

int32_t SpatialHash::set_positions(std::span<const int64_t> ids, std::span<const float> xs, std::span<const float> ys) {
    if (xs.size() != ids.size() || ys.size() != ids.size()) {
        return -1;
    }
    int32_t accepted = 0;
    for (size_t i = 0; i < ids.size(); ++i) {
        accepted += set(ids[i], xs[i], ys[i]) ? 1 : 0;
    }
    return accepted;
}

int32_t SpatialHash::remove_many(std::span<const int64_t> ids) {
    int32_t removed = 0;
    for (const int64_t id : ids) {
        removed += remove(id) ? 1 : 0;
    }
    return removed;
}

int32_t SpatialHash::query_radius(float x, float y, float radius, int64_t exclude_id, std::vector<int64_t> &out) {
    const int32_t total = collect(x, y, radius, exclude_id);
    const auto kept = static_cast<size_t>(std::min(total, max_results_));
    out.resize(kept);
    for (size_t i = 0; i < kept; ++i) {
        out[i] = static_cast<int64_t>(scratch_[i].id);
    }
    return total;
}

bool SpatialHash::query_batch(std::span<const float> xs, std::span<const float> ys, std::span<const float> radii,
        std::span<const int64_t> exclude_ids, SpatialBatch &out) {
    const size_t count = xs.size();
    if (ys.size() != count || (radii.size() != 1 && radii.size() != count) ||
            (!exclude_ids.empty() && exclude_ids.size() != count)) {
        return false;
    }
    exclude_ids = unaliased(exclude_ids, out);
    begin_batch(count, out);
    for (size_t q = 0; q < count; ++q) {
        const float radius = radii.size() == 1 ? radii[0] : radii[q];
        const int64_t exclude = exclude_ids.empty() ? 0 : exclude_ids[q];
        if (!append_row(collect(xs[q], ys[q], radius, exclude), out)) {
            return false;
        }
    }
    return true;
}

bool SpatialHash::query_neighbors(std::span<const int64_t> ids, float radius, SpatialBatch &out) {
    ids = unaliased(ids, out);
    begin_batch(ids.size(), out);
    for (const int64_t id : ids) {
        const int32_t slot = slot_by_id_.find(id);
        int32_t total = 0;
        if (slot >= 0) {
            const auto s = static_cast<size_t>(slot);
            total = collect(xs_[s], ys_[s], radius, id);
        }
        if (!append_row(total, out)) {
            return false;
        }
    }
    return true;
}

int64_t SpatialHash::estimated_bytes() const {
    auto bytes = static_cast<int64_t>(ids_.capacity() * sizeof(int64_t) + xs_.capacity() * sizeof(float) +
            ys_.capacity() * sizeof(float) + cell_of_.capacity() * sizeof(int32_t) +
            index_in_cell_.capacity() * sizeof(int32_t) + free_slots_.capacity() * sizeof(int32_t) +
            free_cells_.capacity() * sizeof(int32_t) + scratch_.capacity() * sizeof(Match) +
            input_copy_.capacity() * sizeof(int64_t) +
            cells_.capacity() * sizeof(CellList) +
            (slot_by_id_.capacity() + cell_by_key_.capacity()) * sizeof(FlatIndexMap::Entry));
    for (const auto &cell : cells_) {
        bytes += static_cast<int64_t>(cell.points.capacity() * sizeof(CellPoint));
    }
    return bytes;
}

int32_t SpatialHash::collect(float x, float y, float radius, int64_t exclude_id) {
    scratch_.clear();
    if (!std::isfinite(x) || !std::isfinite(y) || !(radius >= 0.0f) || slot_by_id_.empty()) {
        return 0;
    }
    const double px = x;
    const double py = y;
    const double r = radius;
    const double r2 = r * r;
    // Rule 2 of docs/spatial-index.md: the visited range is widened by one ULP on the reach and on
    // each bound, so every point that passes the rounded distance test lies in a visited cell.
    const double reach = std::nextafter(r, kInfinity);
    const int64_t cx0 = cell_index(std::nextafter(px - reach, -kInfinity));
    const int64_t cx1 = cell_index(std::nextafter(px + reach, kInfinity));
    const int64_t cy0 = cell_index(std::nextafter(py - reach, -kInfinity));
    const int64_t cy1 = cell_index(std::nextafter(py + reach, kInfinity));
    if (static_cast<double>(cx1 - cx0 + 1) * static_cast<double>(cy1 - cy0 + 1) > static_cast<double>(cell_by_key_.size())) {
        // More cells in range than occupied: scan the occupied ones (order does not matter, the
        // matches are sorted).
        for (const auto &e : cell_by_key_.entries()) {
            if (e.value < 0) {
                continue;
            }
            const int64_t cx = e.key >> 32;
            const auto cy = static_cast<int64_t>(static_cast<int32_t>(static_cast<uint32_t>(e.key)));
            if (cx >= cx0 && cx <= cx1 && cy >= cy0 && cy <= cy1) {
                scan(cells_[static_cast<size_t>(e.value)].points, px, py, r, r2, exclude_id);
            }
        }
    } else {
        for (int64_t cy = cy0; cy <= cy1; ++cy) {
            for (int64_t cx = cx0; cx <= cx1; ++cx) {
                const int32_t cell = cell_by_key_.find(key(cx, cy));
                if (cell >= 0) {
                    scan(cells_[static_cast<size_t>(cell)].points, px, py, r, r2, exclude_id);
                }
            }
        }
    }
    sort_matches();
    return static_cast<int32_t>(scratch_.size());
}

void SpatialHash::scan(const std::vector<CellPoint> &points, double x, double y, double r, double r2, int64_t exclude_id) {
    // Every point is written to the end of the scratch buffer and kept only when it passes (rules 1
    // and 4, plus the exclude), so the loop has no data-dependent branch.
    size_t found = scratch_.size();
    scratch_.resize(found + points.size());
    Match *out = scratch_.data();
    for (const CellPoint &p : points) {
        const double dx = static_cast<double>(p.x) - x;
        const double dy = static_cast<double>(p.y) - y;
        const double d2 = dx * dx + dy * dy;
        const int64_t id = ids_[static_cast<size_t>(p.slot)];
        // Integer operands: Clang rejects a bitwise and of booleans, and a logical one may branch.
        const int keep = static_cast<int>(std::abs(dx) <= r) & static_cast<int>(std::abs(dy) <= r) &
                static_cast<int>(d2 <= r2) & static_cast<int>(id != exclude_id);
        out[found] = {d2, static_cast<uint64_t>(id)};
        found += static_cast<size_t>(keep);
    }
    scratch_.resize(found);
}

void SpatialHash::sort_matches() {
    // IDs are unique, so the order is total and a partial sort keeps exactly the same leading rows as
    // a full sort.
    const auto by_key = [](const Match &a, const Match &b) { return a.d2 < b.d2 || (a.d2 == b.d2 && a.id < b.id); };
    const auto kept = static_cast<size_t>(max_results_);
    if (scratch_.size() <= 32 && scratch_.size() <= kept) {
        // The common case (a handful of neighbours): insertion sort beats std::sort's setup.
        for (size_t i = 1; i < scratch_.size(); ++i) {
            const Match m = scratch_[i];
            size_t j = i;
            for (; j > 0 && by_key(m, scratch_[j - 1]); --j) {
                scratch_[j] = scratch_[j - 1];
            }
            scratch_[j] = m;
        }
    } else if (scratch_.size() > kept) {
        std::partial_sort(scratch_.begin(), scratch_.begin() + static_cast<std::ptrdiff_t>(kept), scratch_.end(), by_key);
    } else {
        std::sort(scratch_.begin(), scratch_.end(), by_key);
    }
}

void SpatialHash::begin_batch(size_t count, SpatialBatch &out) {
    out.ids.clear();
    out.offsets.assign(1, 0);
    out.totals.clear();
    out.offsets.reserve(count + 1);
    out.totals.reserve(count);
}

bool SpatialHash::append_row(int32_t total, SpatialBatch &out) const {
    const auto kept = static_cast<size_t>(std::min(total, max_results_));
    // Offsets are int32 (the Godot packed form): refuse a batch whose end offset would not fit,
    // rather than publish a negative one. Only IDs actually kept count, not the configured cap.
    if (kept > static_cast<size_t>(std::numeric_limits<int32_t>::max()) - out.ids.size()) {
        out.ids.clear();
        out.offsets.clear();
        out.totals.clear();
        return false;
    }
    for (size_t i = 0; i < kept; ++i) {
        out.ids.push_back(static_cast<int64_t>(scratch_[i].id));
    }
    out.totals.push_back(total);
    out.offsets.push_back(static_cast<int32_t>(out.ids.size()));
    return true;
}

std::span<const int64_t> SpatialHash::unaliased(std::span<const int64_t> input, const SpatialBatch &out) {
    // Clearing or growing out.ids would invalidate an input that views it, so such an input is copied
    // first; separate buffers are used in place.
    const auto in_begin = reinterpret_cast<std::uintptr_t>(input.data());
    const auto in_end = in_begin + input.size_bytes();
    const auto out_begin = reinterpret_cast<std::uintptr_t>(out.ids.data());
    const auto out_end = out_begin + out.ids.capacity() * sizeof(int64_t);
    if (input.empty() || out.ids.capacity() == 0 || in_end <= out_begin || out_end <= in_begin) {
        return input;
    }
    input_copy_.assign(input.begin(), input.end());
    return input_copy_;
}

int32_t SpatialHash::new_slot() {
    const auto slot = static_cast<int32_t>(ids_.size());
    ids_.push_back(0);
    xs_.push_back(0.0f);
    ys_.push_back(0.0f);
    cell_of_.push_back(-1);
    index_in_cell_.push_back(-1);
    return slot;
}

void SpatialHash::add_to_cell(int32_t slot, int64_t k) {
    int32_t cell = cell_by_key_.find(k);
    if (cell < 0) {
        if (!free_cells_.empty()) {
            cell = free_cells_.back();
            free_cells_.pop_back();
        } else {
            cell = static_cast<int32_t>(cells_.size());
            cells_.emplace_back();
        }
        cells_[static_cast<size_t>(cell)].key = k;
        cell_by_key_.put(k, cell);
    }
    const auto s = static_cast<size_t>(slot);
    auto &points = cells_[static_cast<size_t>(cell)].points;
    cell_of_[s] = cell;
    index_in_cell_[s] = static_cast<int32_t>(points.size());
    points.push_back({xs_[s], ys_[s], slot});
}

void SpatialHash::remove_from_cell(int32_t slot) {
    const auto s = static_cast<size_t>(slot);
    const int32_t cell = cell_of_[s];
    auto &list = cells_[static_cast<size_t>(cell)];
    const auto index = static_cast<size_t>(index_in_cell_[s]);
    const size_t last = list.points.size() - 1;
    if (index != last) {
        list.points[index] = list.points[last];
        index_in_cell_[static_cast<size_t>(list.points[index].slot)] = static_cast<int32_t>(index);
    }
    list.points.pop_back();
    if (list.points.empty()) {
        cell_by_key_.erase(list.key);
        free_cells_.push_back(cell);
    }
}

int64_t SpatialHash::cell_index(double v) const noexcept {
    // Rule 3: floor(v / cell size) in double, clamped to the int32 range.
    return static_cast<int64_t>(std::clamp(std::floor(v / static_cast<double>(cell_size_)), kIntMin, kIntMax));
}

int64_t SpatialHash::cell_key(float x, float y) const noexcept {
    return key(cell_index(x), cell_index(y));
}

int64_t SpatialHash::key(int64_t cx, int64_t cy) noexcept {
    return static_cast<int64_t>((static_cast<uint64_t>(cx) << 32) | static_cast<uint32_t>(static_cast<int32_t>(cy)));
}

}  // namespace rts_core
