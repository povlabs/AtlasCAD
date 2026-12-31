# Setup decisions

Choices the Product Owner already approved in the [decision log](../../docs/DECISIONS.md), which stays authoritative.

## Upstream OCCT behind a guarded C interface

The geometry kernel is unpatched upstream OCCT, and apps reach it only through the C interface in [AtlasCAD.h](../../bridge/include/AtlasCAD.h). OCCTSwift was deferred because its patched binary could differ from the Windows kernel, and direct Swift access because the app would have to manage C++ lifetimes, exceptions and API changes. Approved in [D1](../../docs/DECISIONS.md#d1--portable-proof-and-apple-direction--approved).

## Native MetalKit viewport

The app draws the model with its own MetalKit viewport to control touch latency, GPU memory and mapping picks back to the model. This leaves selection, shading and precision to the app. Approved in [D1](../../docs/DECISIONS.md#d1--portable-proof-and-apple-direction--approved).

## Document in Swift, geometry rebuilt in C++

The [Swift document](../../apple/AtlasCAD/Document/PartDocument.swift) holds features, sketches and dimensions as a value, so undo can keep earlier copies and saving can encode one. The [C++ core](../../src/part.hpp) rebuilds the part through the C interface and can be tested on Windows, while document tests need an Apple system. Approved in [D7](../../docs/DECISIONS.md#d7--usable-releases-starting-with-01--approved).

## PlaneGCS as the sketch solver, without the rest of FreeCAD

AtlasCAD uses the unmodified PlaneGCS solver from FreeCAD 26.3 behind [small compatibility headers](../../third_party/README.md). Maintaining those headers lets the app solve sketches locally without bringing in the FreeCAD application, Qt or Python. Approved in [D7](../../docs/DECISIONS.md#d7--usable-releases-starting-with-01--approved), which resolves the comparison in [D2](../../docs/DECISIONS.md#d2--sketch-solver--deferred-to-phase-3).

## Faces referenced by origin, never by number

To keep a sketch on the intended face after edits, [face names](../../src/part.hpp) record the generating feature, the face role and, for side faces, the sketch edge. If the face is gone, the feature fails visibly. Approved in [D7](../../docs/DECISIONS.md#d7--usable-releases-starting-with-01--approved).
