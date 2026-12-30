#pragma once

// The part of the Boost Graph interface that PlaneGCS uses.

#include <cstddef>
#include <vector>

namespace boost {

struct vecS {};
struct undirectedS {};

template <class, class, class>
struct adjacency_list {
    std::vector<std::vector<std::size_t>> neighbours;
};

template <class A, class B, class C>
std::size_t add_vertex(adjacency_list<A, B, C>& graph) {
    graph.neighbours.emplace_back();
    return graph.neighbours.size() - 1;
}

template <class A, class B, class C>
void add_edge(std::size_t a, std::size_t b, adjacency_list<A, B, C>& graph) {
    graph.neighbours.at(a).push_back(b);
    graph.neighbours.at(b).push_back(a);
}

template <class A, class B, class C>
std::size_t num_vertices(const adjacency_list<A, B, C>& graph) {
    return graph.neighbours.size();
}

// Components are numbered in the order of their lowest vertex.
template <class A, class B, class C>
int connected_components(const adjacency_list<A, B, C>& graph, int* component) {
    const std::size_t count = graph.neighbours.size();
    for (std::size_t i = 0; i < count; ++i) {
        component[i] = -1;
    }
    int found = 0;
    std::vector<std::size_t> pending;
    for (std::size_t start = 0; start < count; ++start) {
        if (component[start] >= 0) {
            continue;
        }
        component[start] = found;
        pending.push_back(start);
        while (!pending.empty()) {
            const std::size_t vertex = pending.back();
            pending.pop_back();
            for (const std::size_t next : graph.neighbours[vertex]) {
                if (component[next] < 0) {
                    component[next] = found;
                    pending.push_back(next);
                }
            }
        }
        ++found;
    }
    return found;
}

}  // namespace boost
