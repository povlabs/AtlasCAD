# Third-party source

## freecad

PlaneGCS, the 2D constraint solver of FreeCAD, copied unmodified from tag 26.3, commit `bdfd04f951df2520c80ef7229a83e37b1d89d4a2`:

- `src/Mod/Sketcher/SketcherGlobal.h`
- `src/Mod/Sketcher/App/planegcs/*.cpp` and `*.h`

License: LGPL-2.1-or-later, see [LICENSE](freecad/LICENSE) and the file headers. Do not edit these files. Update them as a set and rerun the sketch tests.

## freecad-shim

Written for AtlasCAD. Small headers that stand in for the parts of FreeCAD and Boost that PlaneGCS includes, so that neither is a dependency. `boost::connected_components` numbers components by their lowest vertex, as Boost does.

## Eigen 3.4.0

Not stored here. [cmake/solver.cmake](../cmake/solver.cmake) downloads the pinned archive once and checks its SHA-256. License: MPL-2.0. `EIGEN_MPL2_ONLY` excludes the few LGPL parts.
