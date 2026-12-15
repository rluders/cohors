#pragma once
// rts_core: engine-independent C++20 core (M2-08). No Godot headers here, ever.

#include <cstdint>
#include <span>
#include <string_view>

namespace rts_core {

/// The core library version, e.g. "0.1.0".
std::string_view version() noexcept;

/// A deterministic checksum of a batch of values: the wrapping sum of (value * 31 + 7) over the
/// batch, in 64-bit arithmetic. It proves batch marshalling across the extension boundary; it
/// matches the C# FrameworkInteropProbe formula per element.
std::int64_t checksum(std::span<const std::int32_t> values) noexcept;

}  // namespace rts_core
