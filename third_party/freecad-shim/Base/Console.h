#pragma once

namespace Base {

// Discards the solver's optional log output.
struct ConsoleSink {
    template <class... Args>
    void log(const Args&...) const noexcept {}
};

inline ConsoleSink Console() noexcept { return {}; }

}  // namespace Base
