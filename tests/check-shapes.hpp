#pragma once

// Shapes for the shell, sweep and loft checks, and OCCT's own tools without any
// check. Shared by the test and the benchmark. Lengths are in millimetres.

#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepGProp.hxx>
#include <BRepLib.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepTools.hxx>
#include <GProp_GProps.hxx>
#include <Geom2d_Line.hxx>
#include <Geom_CylindricalSurface.hxx>
#include <NCollection_List.hxx>
#include <Standard_Handle.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Wire.hxx>
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <gp_Circ.hxx>
#include <gp_Dir.hxx>
#include <gp_Dir2d.hxx>
#include <gp_Pnt.hxx>
#include <gp_Pnt2d.hxx>

#include <cmath>
#include <initializer_list>
#include <stdexcept>
#include <vector>

namespace shapes {

constexpr double kPi = 3.14159265358979323846;

inline TopoDS_Edge line(const gp_Pnt& from, const gp_Pnt& to) { return BRepBuilderAPI_MakeEdge(from, to).Edge(); }

// Turns around the y axis, from a start on the -x side of the centre that heads
// for +z. The angle is in radians.
inline TopoDS_Edge arc(const gp_Pnt& centre, double radius, double angle) {
    const gp_Circ circle(gp_Ax2(centre, gp_Dir(0, 1, 0), gp_Dir(-1, 0, 0)), radius);
    return BRepBuilderAPI_MakeEdge(circle, 0.0, angle).Edge();
}

inline TopoDS_Wire chain(std::initializer_list<TopoDS_Edge> edges) {
    BRepBuilderAPI_MakeWire wire;
    for (const TopoDS_Edge& edge : edges) wire.Add(edge);
    return wire.Wire();
}

inline TopoDS_Wire polyline(const std::vector<gp_Pnt>& points) {
    BRepBuilderAPI_MakePolygon polygon;
    for (const gp_Pnt& point : points) polygon.Add(point);
    return polygon.Wire();
}

inline TopoDS_Wire circle(double radius, const gp_Pnt& centre, const gp_Dir& normal = gp_Dir(0, 0, 1)) {
    return chain({BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(centre, normal), radius)).Edge()});
}

// Centred on the z axis.
inline TopoDS_Wire rectangle(double width, double depth, double z) {
    const double x = width / 2, y = depth / 2;
    BRepBuilderAPI_MakePolygon polygon;
    for (const gp_Pnt& point : {gp_Pnt(-x, -y, z), gp_Pnt(x, -y, z), gp_Pnt(x, y, z), gp_Pnt(-x, y, z)}) polygon.Add(point);
    polygon.Close();
    return polygon.Wire();
}

inline TopoDS_Face face(const TopoDS_Wire& outline) { return BRepBuilderAPI_MakeFace(outline, true).Face(); }
inline TopoDS_Face disc(double radius) { return face(circle(radius, gp_Pnt(0, 0, 0))); }

inline TopoDS_Face highestFace(const TopoDS_Shape& solid) {
    TopoDS_Face highest;
    double height = -HUGE_VAL;
    for (TopExp_Explorer it(solid, TopAbs_FACE); it.More(); it.Next()) {
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(it.Current(), properties);
        if (properties.CentreOfMass().Z() > height) {
            height = properties.CentreOfMass().Z();
            highest = TopoDS::Face(it.Current());
        }
    }
    return highest;
}

inline TopoDS_Shape box() { return BRepPrimAPI_MakeBox(40.0, 30.0, 20.0).Shape(); }

// Two 40 mm legs joined by a 90 degree bend.
inline TopoDS_Wire bentPath(double bend) {
    return chain({line(gp_Pnt(0, 0, 0), gp_Pnt(0, 0, 40)), arc(gp_Pnt(bend, 0, 40), bend, kPi / 2),
                  line(gp_Pnt(bend, 0, 40 + bend), gp_Pnt(bend + 40, 0, 40 + bend))});
}

// A helix around the z axis that starts at (10, 0, 0), and the section of its wire.
constexpr double kSpringRadius = 10;
inline TopoDS_Wire springPath(double pitch, double turns) {
    const opencascade::handle<Geom_CylindricalSurface> cylinder =
        new Geom_CylindricalSurface(gp_Ax3(gp_Pnt(0, 0, 0), gp_Dir(0, 0, 1)), kSpringRadius);
    const opencascade::handle<Geom2d_Line> slope = new Geom2d_Line(gp_Pnt2d(0, 0), gp_Dir2d(2 * kPi, pitch));
    const TopoDS_Edge edge = BRepBuilderAPI_MakeEdge(slope, cylinder, 0.0, std::hypot(2 * kPi, pitch) * turns).Edge();
    BRepLib::BuildCurves3d(edge);
    return chain({edge});
}
inline TopoDS_Face springSection(double pitch, double wireRadius) {
    return face(circle(wireRadius, gp_Pnt(kSpringRadius, 0, 0), gp_Dir(0, 2 * kPi * kSpringRadius, pitch)));
}

// --- OCCT without checks. They throw only when OCCT itself says "not done". ---

inline TopoDS_Shape rawShell(const TopoDS_Shape& solid, const TopoDS_Face& opening, double thickness, bool full) {
    NCollection_List<TopoDS_Shape> openings;
    openings.Append(opening);
    BRepOffsetAPI_MakeThickSolid shell;
    shell.MakeThickSolidByJoin(solid, openings, -thickness, 1e-3, BRepOffset_Skin, full, false, GeomAbs_Arc);
    if (!shell.IsDone()) throw std::runtime_error("OCCT did not finish the shell");
    return shell.Shape();
}

inline TopoDS_Shape rawSweep(const TopoDS_Wire& path, const TopoDS_Face& profile, BRepBuilderAPI_TransitionMode corners) {
    BRepOffsetAPI_MakePipeShell sweep(path);
    sweep.SetMode(false);
    sweep.SetTransitionMode(corners);
    sweep.Add(BRepTools::OuterWire(profile), false, false);
    sweep.Build();
    if (!sweep.IsDone() || !sweep.MakeSolid()) throw std::runtime_error("OCCT did not finish the sweep");
    return sweep.Shape();
}

inline TopoDS_Shape rawLoft(const std::vector<TopoDS_Wire>& sections, bool ruled) {
    BRepOffsetAPI_ThruSections loft(true, ruled);
    for (const TopoDS_Wire& section : sections) loft.AddWire(section);
    loft.Build();
    if (!loft.IsDone()) throw std::runtime_error("OCCT did not finish the loft");
    return loft.Shape();
}

}  // namespace shapes
