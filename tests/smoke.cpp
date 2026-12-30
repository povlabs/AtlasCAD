// P1.1 link and load smoke test: one tiny trip through the modelling, meshing
// and STEP toolkits, entirely in memory. Geometry acceptance belongs to P1.2+.

#include <BRepAlgoAPI_Cut.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRep_Tool.hxx>
#include <Poly_Triangulation.hxx>
#include <STEPControl_Reader.hxx>
#include <STEPControl_Writer.hxx>
#include <Standard_Version.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Shape.hxx>
#include <gp_Ax2.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>

#include <cstdio>
#include <exception>
#include <sstream>

#if OCC_VERSION_HEX != 0x080002
#error "AtlasCAD pins OCCT 8.0.2; the headers on the include path are a different version."
#endif

namespace {

bool require(bool condition, const char* what) {
    if (!condition) {
        std::fprintf(stderr, "FAIL: %s\n", what);
    }
    return condition;
}

bool run() {
    const TopoDS_Shape box = BRepPrimAPI_MakeBox(40.0, 30.0, 20.0).Shape();
    const gp_Ax2 axis(gp_Pnt(20.0, 15.0, -1.0), gp_Dir(0.0, 0.0, 1.0));
    const TopoDS_Shape cylinder = BRepPrimAPI_MakeCylinder(axis, 5.0, 22.0).Shape();

    BRepAlgoAPI_Cut cut(box, cylinder);
    if (!require(cut.IsDone() && !cut.HasErrors(), "boolean cut")) {
        return false;
    }
    const TopoDS_Shape part = cut.Shape();
    if (!require(!part.IsNull() && BRepCheck_Analyzer(part).IsValid(), "cut validity")) {
        return false;
    }

    const BRepMesh_IncrementalMesh mesh(part, 0.05, false, 0.35, false);
    if (!require(mesh.IsDone(), "meshing")) {
        return false;
    }
    int faces = 0;
    for (TopExp_Explorer it(part, TopAbs_FACE); it.More(); it.Next(), ++faces) {
        TopLoc_Location location;
        if (!require(!BRep_Tool::Triangulation(TopoDS::Face(it.Current()), location).IsNull(),
                     "face triangulation")) {
            return false;
        }
    }
    if (!require(faces > 0, "faces present")) {
        return false;
    }

    std::stringstream step;
    STEPControl_Writer writer;
    if (!require(writer.Transfer(part, STEPControl_AsIs) == IFSelect_RetDone, "STEP transfer")
        || !require(writer.WriteStream(step) == IFSelect_RetDone, "STEP write")) {
        return false;
    }
    STEPControl_Reader reader;
    return require(reader.ReadStream("smoke.step", step) == IFSelect_RetDone, "STEP read")
        && require(reader.TransferRoots() > 0, "STEP root transfer")
        && require(!reader.OneShape().IsNull(), "STEP shape");
}

}  // namespace

int main() {
    try {
        if (!run()) {
            return 1;
        }
    } catch (const std::exception& error) {  // Standard_Failure derives from this.
        std::fprintf(stderr, "FAIL: exception: %s\n", error.what());
        return 1;
    } catch (...) {
        std::fputs("FAIL: unknown exception\n", stderr);
        return 1;
    }
    std::puts("OK: OCCT " OCC_VERSION_COMPLETE " modelling, meshing and STEP");
    return 0;
}
