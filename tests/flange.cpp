// The bearing flange keeps its exact volume after each of its four steps.

#include "flange-part.hpp"

#include "fixture.hpp"

#include <cmath>
#include <cstdio>
#include <exception>

int main() {
    constexpr double kPi = 3.14159265358979323846;
    // Plate 80 x 50 x 12. Boss 18^2 x 18. Bore 10^2 x 30. Two holes 4^2 x 12.
    const double expected[] = {48000.0, 48000.0 + 5832.0 * kPi, 48000.0 + 2832.0 * kPi, 48000.0 + 2448.0 * kPi};
    int failures = 0;
    try {
        const std::vector<atlas::Feature> all = flangeFeatures();
        for (std::size_t steps = 1; steps <= all.size(); ++steps) {
            const auto end = all.begin() + static_cast<std::ptrdiff_t>(steps);
            const double volume = atlas::solidVolume(atlas::buildPart({all.begin(), end}).shape);
            if (!(std::fabs(volume - expected[steps - 1]) <= 1e-6 * expected[steps - 1])) {
                std::fprintf(stderr, "FAIL step %zu: volume %.9g instead of %.9g\n", steps, volume, expected[steps - 1]);
                ++failures;
            }
        }
    } catch (const std::exception& error) {
        std::fprintf(stderr, "FAIL: %s\n", error.what());
        ++failures;
    }
    std::puts(failures == 0 ? "flange: all checks passed" : "flange: FAILED");
    return failures == 0 ? 0 : 1;
}
