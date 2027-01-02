#include "step.hpp"

#include <Adaptor3d_CurveOnSurface.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepLib_ValidateEdge.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <DESTEP_Parameters.hxx>
#include <Geom2dAdaptor_Curve.hxx>
#include <Interface_Check.hxx>
#include <Interface_CheckIterator.hxx>
#include <NCollection_Sequence.hxx>
#include <STEPControl_Reader.hxx>
#include <STEPControl_Writer.hxx>
#include <StepData_StepModel.hxx>
#include <TCollection_AsciiString.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <XSControl_TransferReader.hxx>
#include <XSControl_WorkSession.hxx>

#include <fstream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <system_error>

namespace atlas {
namespace {

// Exactly one solid and no lower-level topology outside it.
bool isSingleSolid(const TopoDS_Shape& shape) {
    if (shape.IsNull()) {
        return false;
    }
    TopExp_Explorer solids(shape, TopAbs_SOLID);
    if (!solids.More()) {
        return false;
    }
    solids.Next();
    return !solids.More()
        && !TopExp_Explorer(shape, TopAbs_SHELL, TopAbs_SOLID).More()
        && !TopExp_Explorer(shape, TopAbs_FACE, TopAbs_SOLID).More()
        && !TopExp_Explorer(shape, TopAbs_WIRE, TopAbs_SOLID).More()
        && !TopExp_Explorer(shape, TopAbs_EDGE, TopAbs_SOLID).More()
        && !TopExp_Explorer(shape, TopAbs_VERTEX, TopAbs_SOLID).More();
}

// OCCT's reader estimates the tolerance of an edge from sampled points, which can
// miss the largest distance between the edge and its faces. The exact check of a
// solid then refuses a correct file, as with two crossing round holes. So measure
// that distance as the check does. Only tolerances change, never the geometry, and
// an edge that is further off than the limit stays for the check to refuse.
void measureEdgeTolerances(const TopoDS_Shape& shape) {
    constexpr double mostMissed = 1e-3;  // millimetres; see docs/KNOWN_ISSUES.md
    BRep_Builder builder;
    for (TopExp_Explorer faces(shape, TopAbs_FACE); faces.More(); faces.Next()) {
        const TopoDS_Face& face = TopoDS::Face(faces.Current());
        for (TopExp_Explorer edges(face, TopAbs_EDGE); edges.More(); edges.Next()) {
            const TopoDS_Edge& edge = TopoDS::Edge(edges.Current());
            if (BRep_Tool::Degenerated(edge) || !BRep_Tool::SameParameter(edge)) continue;
            double first = 0.0, last = 0.0;
            const auto onFace = BRep_Tool::CurveOnSurface(edge, face, first, last);
            if (onFace.IsNull()) continue;
            BRepLib_ValidateEdge distance(
                new BRepAdaptor_Curve(edge),
                new Adaptor3d_CurveOnSurface(new Geom2dAdaptor_Curve(onFace, first, last),
                                             new BRepAdaptor_Surface(face, false)),
                true);
            distance.SetExactMethod(true);
            distance.Process();
            if (!distance.IsDone() || distance.CheckTolerance(BRep_Tool::Tolerance(edge))) continue;
            const double measured = distance.GetMaxDistance();
            if (measured > mostMissed) continue;
            builder.UpdateEdge(edge, measured);
            // A vertex is never more precise than its edges.
            TopoDS_Vertex ends[2];
            TopExp::Vertices(edge, ends[0], ends[1]);
            for (const TopoDS_Vertex& end : ends) {
                if (!end.IsNull()) builder.UpdateVertex(end, measured);
            }
        }
    }
}

}  // namespace

// OCCT's parser recovers from errors and can accept a cut-off file, so the
// exchange structure's opening and closing keywords are checked separately.
bool hasStepEnvelope(const std::string& text) {
    const std::string open = "ISO-10303-21;";
    const std::string close = "END-ISO-10303-21;";
    const char* const space = " \t\r\n\f\v";

    std::size_t first = text.compare(0, 3, "\xEF\xBB\xBF") == 0 ? 3 : 0;
    first = text.find_first_not_of(space, first);
    const std::size_t last = text.find_last_not_of(space);
    if (first == std::string::npos || last + 1 < close.size()) {
        return false;
    }
    return text.compare(first, open.size(), open) == 0
        && text.compare(last + 1 - close.size(), close.size(), close) == 0;
}

void writeStep(const TopoDS_Shape& shape, const std::filesystem::path& path) {
    if (!isSingleSolid(shape)) {
        throw std::invalid_argument("STEP export needs a shape holding exactly one solid");
    }
    if (std::filesystem::exists(std::filesystem::symlink_status(path))) {
        throw std::invalid_argument("STEP staging path already exists");
    }

    // Units and options are set on this writer's own model, never through
    // Interface_Static, so caller settings are neither used nor changed.
    DESTEP_Parameters parameters;
    parameters.WriteUnit = UnitsMethods_LengthUnit_Millimeter;
    parameters.WriteAssembly = DESTEP_Parameters::WriteMode_Assembly_Off;

    STEPControl_Writer writer;
    const auto model = writer.Model();
    model->SetLocalLengthUnit(1.0);  // millimetres per model unit
    model->SetWriteLengthUnit(1.0);  // millimetres per file unit
    if (writer.Transfer(shape, STEPControl_AsIs, parameters) != IFSelect_RetDone) {
        throw std::runtime_error("STEP transfer failed");
    }
    // Serialise in memory first so a translator failure leaves no file behind.
    std::ostringstream content;
    if (writer.WriteStream(content) != IFSelect_RetDone || !content) {
        throw std::runtime_error("STEP serialisation failed");
    }
    const std::string text = content.str();
    if (!hasStepEnvelope(text)) {
        throw std::runtime_error("STEP serialisation is incomplete");
    }

    std::ofstream file(path, std::ios::binary);
    if (!file) {
        throw std::runtime_error("cannot create STEP file");
    }
    file.write(text.data(), static_cast<std::streamsize>(text.size()));
    file.close();
    if (!file) {
        std::error_code ignored;
        std::filesystem::remove(path, ignored);
        throw std::runtime_error("writing STEP file failed");
    }
}

std::string loadStepText(const std::filesystem::path& path, std::size_t maxBytes) {
    if (!std::filesystem::is_regular_file(path)) {
        throw std::runtime_error("STEP input is missing or not a regular file");
    }
    const auto size = std::filesystem::file_size(path);
    if (size > maxBytes) {
        throw std::runtime_error("STEP file exceeds the input limit");
    }
    std::ifstream file(path, std::ios::binary);
    if (!file) {
        throw std::runtime_error("cannot open STEP file");
    }
    // Ask for one byte more than expected, so growth shows up as well as shrinkage.
    const auto expected = static_cast<std::size_t>(size);
    std::string text(expected + 1, '\0');
    file.read(text.data(), static_cast<std::streamsize>(text.size()));
    if (file.bad() || (file.fail() && !file.eof())) {
        throw std::runtime_error("reading STEP file failed");
    }
    if (static_cast<std::size_t>(file.gcount()) != expected) {
        throw std::runtime_error("STEP file changed size while being read");
    }
    text.resize(expected);
    return text;
}

TopoDS_Shape readStep(const std::filesystem::path& path, std::size_t maxBytes) {
    const std::string text = loadStepText(path, maxBytes);
    if (!hasStepEnvelope(text)) {
        throw std::runtime_error("STEP file is empty, truncated or not STEP");
    }

    STEPControl_Reader reader;
    std::istringstream content(text);
    // Explicit default parameters instead of process-wide Interface_Static values.
    if (reader.ReadStream("input.step", DESTEP_Parameters(), content) != IFSelect_RetDone) {
        throw std::runtime_error("STEP parse failed");
    }
    const auto model = reader.StepModel();
    if (model.IsNull() || model->GlobalCheck()->HasFailed()
        || !reader.WS()->ModelCheckList(false).IsEmpty(true)) {
        throw std::runtime_error("STEP file has syntax or reference errors");
    }
    reader.SetSystemLengthUnit(1.0);  // translate into millimetres

    if (reader.NbRootsForTransfer() != 1) {
        throw std::runtime_error("STEP file must hold exactly one transferable root");
    }
    NCollection_Sequence<TCollection_AsciiString> lengths;
    NCollection_Sequence<TCollection_AsciiString> angles;
    NCollection_Sequence<TCollection_AsciiString> solidAngles;
    reader.FileUnits(lengths, angles, solidAngles);
    if (lengths.Length() != 1 || !lengths.First().IsEqual("millimetre")) {
        throw std::runtime_error("STEP file length unit is not millimetre");
    }

    if (reader.TransferRoots() != 1 || reader.NbShapes() != 1
        || !reader.WS()->TransferReader()->LastCheckList().IsEmpty(true)) {
        throw std::runtime_error("STEP root transfer failed or was partial");
    }
    const TopoDS_Shape shape = reader.OneShape();
    if (!isSingleSolid(shape)) {
        throw std::runtime_error("STEP root did not yield exactly one solid");
    }
    measureEdgeTolerances(shape);
    return shape;
}

}  // namespace atlas
