// STEP import, exact storage and parts that start from an imported solid.
// Usage: <test> <scratch directory> <directory of the sample files>
// Creates and removes its own subdirectory of the scratch directory.

#include "fixture.hpp"
#include "import.hpp"
#include "part.hpp"
#include "step.hpp"

#include <BRepBndLib.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRep_Builder.hxx>
#include <Bnd_Box.hxx>
#include <DESTEP_Parameters.hxx>
#include <GProp_GProps.hxx>
#include <STEPControl_Writer.hxx>
#include <TopExp_Explorer.hxx>
#include <TopLoc_Location.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Face.hxx>
#include <gp_Pnt.hxx>
#include <gp_Trsf.hxx>
#include <gp_Vec.hxx>

#include <cmath>
#include <cstdio>
#include <exception>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace atlas;
namespace fs = std::filesystem;

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kBoxVolume = 24000.0 - 500.0 * kPi;  // makeFixture()
// Worked out by hand from the files, see tests/step-files/README.md.
constexpr double kNxVolume = 272.2753042097;
constexpr double kSolidWorksVolume = 18231.4726996862;

const std::string kDamaged = "The STEP file is damaged or incomplete.";
const std::string kEmpty = "The STEP file is empty.";
const std::string kLoose = "The STEP file holds loose geometry outside the solid.";
const std::string kNoSolid = "The STEP file holds no exact solid.";
const std::string kNoUnit = "The STEP file does not state its length unit.";
const std::string kOnlyMesh = "The STEP file holds only a mesh, not an exact solid.";
const std::string kSeveral = "The STEP file holds several solids, and only one is supported.";
const std::string kTooLarge = "The STEP file is larger than the 32 MiB limit.";

int failures = 0;
void check(bool ok, const std::string& what, int line) {
    if (!ok) {
        std::fprintf(stderr, "FAIL line %d: %s\n", line, what.c_str());
        ++failures;
    }
}
#define CHECK(c) check((c), #c, __LINE__)
bool close(double a, double b) { return std::fabs(a - b) <= 1e-6 * std::fabs(b); }

fs::path scratch;  // set once by main

std::string slurp(const fs::path& path) {
    std::ifstream file(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
}

fs::path spit(const std::string& text) {
    const fs::path path = scratch / "input.step";
    std::ofstream file(path, std::ios::binary);
    file << text;
    file.close();
    check(static_cast<bool>(file), "test input could be written", __LINE__);
    return path;
}

TopoDS_Shape importText(const std::string& text) { return importStep(spit(text)); }

void refuses(const std::string& what, const std::string& text, const std::string& sentence) {
    try {
        importText(text);
        check(false, what + " was accepted", __LINE__);
    } catch (const ImportError& error) {
        check(error.what() == sentence, what + " gave: " + error.what(), __LINE__);
    }
}

// --- Making files -----------------------------------------------------------

std::string textOf(const TopoDS_Shape& solid) {
    const fs::path path = scratch / "made.step";
    writeStep(solid, path);
    const std::string text = slurp(path);
    fs::remove(path);
    return text;
}

// Straight from OCCT's writer, for files that writeStep refuses to make.
std::string rawText(const std::vector<TopoDS_Shape>& roots, bool assembly = false) {
    DESTEP_Parameters parameters;
    if (assembly) parameters.WriteAssembly = DESTEP_Parameters::WriteMode_Assembly_On;
    STEPControl_Writer writer;
    for (const TopoDS_Shape& root : roots) {
        CHECK(writer.Transfer(root, STEPControl_AsIs, parameters) == IFSelect_RetDone);
    }
    const fs::path path = scratch / "raw.step";
    std::ofstream file(path, std::ios::binary);
    CHECK(writer.WriteStream(file) == IFSelect_RetDone);
    file.close();
    const std::string text = slurp(path);
    fs::remove(path);
    return text;
}

// The first statement that holds the keyword: its offset and its length with
// the semicolon.
std::pair<std::size_t, std::size_t> statementWith(const std::string& text, const std::string& keyword) {
    const std::size_t at = text.find(keyword);
    if (at == std::string::npos) throw std::runtime_error("the test file has no " + keyword);
    const std::size_t begin = text.rfind(';', at) + 1;
    return {begin, text.find(';', at) + 1 - begin};
}

// "#12" of a statement: its own ID, or the last one it refers to.
std::string idAt(const std::string& statement, std::size_t at) {
    return statement.substr(at, statement.find_first_not_of("0123456789", at + 1) - at);
}
std::string ownId(const std::string& statement) { return idAt(statement, statement.find('#')); }
std::string lastId(const std::string& statement) { return idAt(statement, statement.rfind('#')); }

std::string withEntities(std::string text, const std::string& entities) {
    return text.insert(text.rfind("ENDSEC;"), entities);
}

const char* const kShapeKeyword = "ADVANCED_BREP_SHAPE_REPRESENTATION";

// --- Sample files -----------------------------------------------------------

void checkExtents(const TopoDS_Shape& shape, const gp_Pnt& low, const gp_Pnt& high) {
    Bnd_Box box;
    BRepBndLib::AddOptimal(shape, box, false, false);
    box.SetGap(0.0);
    CHECK(box.CornerMin().Distance(low) <= 1e-4);
    CHECK(box.CornerMax().Distance(high) <= 1e-4);
}

int faceCount(const TopoDS_Shape& shape) {
    int count = 0;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) ++count;
    return count;
}

// Encoding is exact and repeatable.
void checkStorage(const TopoDS_Shape& solid) {
    const std::string stored = encodeSolid(solid);
    const TopoDS_Shape decoded = decodeSolid(stored);
    CHECK(encodeSolid(decoded) == stored);
    CHECK(signature(decoded) == signature(solid));
    CHECK(solidVolume(decoded) == solidVolume(solid));
    validateSolid(decoded);
}

void testSamples(const TopoDS_Shape& nx, const TopoDS_Shape& solidWorks) {
    validateSolid(nx);  // inches
    CHECK(close(solidVolume(nx), kNxVolume));
    CHECK(faceCount(nx) == 9);
    checkExtents(nx, {-2.7813, -2.7813, -23.114}, {2.7813, 2.7813, 2.159});
    checkStorage(nx);

    validateSolid(solidWorks);  // millimetres
    CHECK(close(solidVolume(solidWorks), kSolidWorksVolume));
    CHECK(faceCount(solidWorks) == 25);
    checkExtents(solidWorks, {-42.5, 0.0, -42.5}, {42.5, 4.6, 42.5});
    checkStorage(solidWorks);
}

// --- Files the test makes ---------------------------------------------------

void testUnits(const std::string& good) {
    CHECK(close(solidVolume(importText(good)), kBoxVolume));

    const auto [begin, size] = statementWith(good, "LENGTH_UNIT()");
    const std::string id = ownId(good.substr(begin, size));
    std::string inches = good;
    inches.replace(begin, size, "\n" + id + "=(CONVERSION_BASED_UNIT('INCH',#990001)LENGTH_UNIT()"
                                "NAMED_UNIT(#990002));\n"
                                "#990001=LENGTH_MEASURE_WITH_UNIT(LENGTH_MEASURE(25.4),#990003);\n"
                                "#990002=DIMENSIONAL_EXPONENTS(1.,0.,0.,0.,0.,0.,0.);\n"
                                "#990003=(LENGTH_UNIT()NAMED_UNIT(*)SI_UNIT(.MILLI.,.METRE.));");
    CHECK(close(solidVolume(importText(inches)), kBoxVolume * 25.4 * 25.4 * 25.4));

    // The unit stays in the file, but the shape no longer refers to it.
    std::string unitless = good;
    const std::size_t list = unitless.find("(" + id + ",", unitless.find("GLOBAL_UNIT_ASSIGNED_CONTEXT"));
    CHECK(list != std::string::npos);
    unitless.erase(list + 1, id.size() + 1);
    refuses("no length unit", unitless, kNoUnit);
}

void testDamaged(const std::string& good) {
    const std::string end = "\nEND-ISO-10303-21;\n";
    refuses("half a file", good.substr(0, good.size() / 2), kDamaged);
    refuses("half a file with a footer", good.substr(0, good.size() / 2) + end, kDamaged);
    refuses("plain text", "solid nothing\nendsolid nothing\n", kDamaged);
    refuses("no data section", "ISO-10303-21;\nHEADER;\nENDSEC;" + end, kDamaged);

    std::string missing = good;
    const auto [begin, size] = statementWith(good, "CYLINDRICAL_SURFACE");
    missing.erase(begin, size);
    refuses("missing entity", missing, kDamaged);

    std::string garbled = good;
    garbled.insert(garbled.find('(', garbled.find("CARTESIAN_POINT")), ")) ??? ");
    refuses("garbled entity", garbled, kDamaged);

    refuses("empty file", "", kEmpty);
    refuses("blank file", " \r\n\n", kEmpty);
    refuses("empty data section", "ISO-10303-21;\nHEADER;\nENDSEC;\nDATA;\nENDSEC;" + end, kEmpty);

    // Valid but for its size.
    refuses("oversized file", good + std::string(32 * 1024 * 1024, '\n'), kTooLarge);

    try {
        importStep(scratch / "absent.step");
        CHECK(!"a missing file was accepted");
    } catch (const ImportError&) {
    }
}

void testOtherContents(const std::string& good) {
    const TopoDS_Shape part = makeFixture();
    const TopoDS_Shape other = BRepPrimAPI_MakeBox(gp_Pnt(100.0, 0.0, 0.0), 1.0, 2.0, 3.0).Shape();
    // Not one of part's own faces: OCCT would see that it is written already and
    // leave it out, so the file would hold no loose geometry.
    const TopoDS_Shape face = TopExp_Explorer(other, TopAbs_FACE).Current();
    refuses("two solids", rawText({part, other}), kSeveral);
    refuses("only a face", rawText({face}), kNoSolid);
    BRep_Builder builder;
    TopoDS_Compound mixed;
    builder.MakeCompound(mixed);
    builder.Add(mixed, part);
    builder.Add(mixed, face);
    for (const std::string& text : {rawText({part, face}), rawText({mixed})}) {
        CHECK(text.find("SHELL_BASED_SURFACE_MODEL") != std::string::npos);
        refuses("solid and a face", text, kLoose);
    }

    // One product, placed twice.
    gp_Trsf shift;
    shift.SetTranslation(gp_Vec(100.0, 0.0, 0.0));
    TopoDS_Compound twice;
    builder.MakeCompound(twice);
    builder.Add(twice, part);
    builder.Add(twice, part.Moved(TopLoc_Location(shift)));
    const std::string placed = rawText({twice}, true);
    CHECK(placed.find("MANIFOLD_SOLID_BREP") == placed.rfind("MANIFOLD_SOLID_BREP"));
    refuses("one solid placed twice", placed, kSeveral);

    refuses("only a mesh",
            "ISO-10303-21;\nHEADER;\nFILE_DESCRIPTION(('mesh'),'2;1');\n"
            "FILE_NAME('mesh.step','2027-01-02T00:00:00',(''),(''),'','','');\n"
            "FILE_SCHEMA(('AP242_MANAGED_MODEL_BASED_3D_ENGINEERING_MIM_LF'));\nENDSEC;\nDATA;\n"
            "#1=APPLICATION_CONTEXT('managed model based 3d engineering');\n"
            "#2=PRODUCT_CONTEXT('',#1,'mechanical');\n#3=PRODUCT('mesh','mesh','',(#2));\n"
            "#4=PRODUCT_DEFINITION_FORMATION('','',#3);\n"
            "#5=PRODUCT_DEFINITION_CONTEXT('part definition',#1,'design');\n"
            "#6=PRODUCT_DEFINITION('design','',#4,#5);\n#7=PRODUCT_DEFINITION_SHAPE('','',#6);\n"
            "#8=SHAPE_DEFINITION_REPRESENTATION(#7,#9);\n"
            "#9=TESSELLATED_SHAPE_REPRESENTATION('',(#10),#13);\n"
            "#10=TESSELLATED_SOLID('',(#11),$);\n"
            "#11=TRIANGULATED_FACE('',#12,4,(),$,(),((1,3,2),(1,2,4),(2,3,4),(1,4,3)));\n"
            "#12=COORDINATES_LIST('',4,((0.,0.,0.),(9.,0.,0.),(0.,9.,0.),(0.,0.,9.)));\n"
            "#13=(GEOMETRIC_REPRESENTATION_CONTEXT(3)GLOBAL_UNIT_ASSIGNED_CONTEXT((#14,#15,#16))"
            "REPRESENTATION_CONTEXT('',''));\n"
            "#14=(LENGTH_UNIT()NAMED_UNIT(*)SI_UNIT(.MILLI.,.METRE.));\n"
            "#15=(NAMED_UNIT(*)PLANE_ANGLE_UNIT()SI_UNIT($,.RADIAN.));\n"
            "#16=(NAMED_UNIT(*)SI_UNIT($,.STERADIAN.)SOLID_ANGLE_UNIT());\n"
            "ENDSEC;\nEND-ISO-10303-21;\n",
            kOnlyMesh);

    // The same curves and plane, first as a drawn note and then in the model.
    const auto [begin, size] = statementWith(good, kShapeKeyword);
    const std::string context = lastId(good.substr(begin, size));
    const std::string geometry = "#990001=CARTESIAN_POINT('',(0.,0.,30.));\n"
                                 "#990002=CARTESIAN_POINT('',(10.,0.,30.));\n"
                                 "#990003=DIRECTION('',(0.,0.,1.));\n#990004=DIRECTION('',(1.,0.,0.));\n"
                                 "#990005=AXIS2_PLACEMENT_3D('',#990001,#990003,#990004);\n"
                                 "#990006=POLYLINE('',(#990001,#990002));\n"
                                 "#990007=CIRCLE('',#990005,2.);\n"
                                 "#990008=GEOMETRIC_CURVE_SET('',(#990006,#990007));\n"
                                 "#990009=PLANE('',#990005);\n";
    const std::string drawn = withEntities(good, geometry
        + "#990010=DRAUGHTING_PRE_DEFINED_CURVE_FONT('continuous');\n"
          "#990011=COLOUR_RGB('',0.,0.,0.);\n"
          "#990012=CURVE_STYLE('',#990010,POSITIVE_LENGTH_MEASURE(0.1),#990011);\n"
          "#990013=PRESENTATION_STYLE_ASSIGNMENT((#990012));\n"
          "#990014=ANNOTATION_CURVE_OCCURRENCE('',(#990013),#990008);\n"
          "#990015=ANNOTATION_PLANE('',(#990013),#990009,(#990014));\n"
          "#990016=DRAUGHTING_MODEL('',(#990014,#990015)," + context + ");\n");
    const TopoDS_Shape annotated = importText(drawn);
    CHECK(close(solidVolume(annotated), kBoxVolume));
    CHECK(faceCount(annotated) == 7);

    for (const char* const item : {"#990008", "#990009"}) {
        std::string loose = good;
        loose.insert(loose.find(",(", loose.find(kShapeKeyword)) + 2, std::string(item) + ",");
        refuses(std::string("loose ") + item, withEntities(loose, geometry), kLoose);
    }
}

// --- Parts that start from an import ----------------------------------------

Feature importOf(std::uint32_t id, std::string solid) {
    Feature f{};
    f.id = id;
    f.operation = Operation::Import;
    f.solid = std::move(solid);
    return f;
}
Feature circleOn(std::uint32_t id, FaceName face, Operation operation, double distance, double x,
                 double y, double radius) {
    return {id, operation, Extent::OneSide, false, distance, BasePlane::Face, face,
            {{1, EntityKind::Circle, false, {x, y, radius, 0.0}}}, {}};
}

const PartFace* find(const Part& part, const FaceName& name) {
    for (const PartFace& face : part.faces) {
        for (const FaceName& known : face.names) {
            if (known == name) return &face;
        }
    }
    return nullptr;
}

// The imported face in the plane through `point` with that outward normal.
FaceName faceAt(const Part& part, const gp_Pnt& point, const gp_Dir& normal) {
    for (const PartFace& face : part.faces) {
        if (face.planar && face.frame.normal.IsEqual(normal, 1e-9)
            && std::fabs(gp_Vec(face.frame.origin, point).Dot(gp_Vec(normal))) < 1e-6) {
            return face.names.front();
        }
    }
    throw std::runtime_error("the expected flat face is missing");
}

// Area and centre of each face, in the order of Part::faces.
std::vector<std::pair<double, gp_Pnt>> places(const TopoDS_Shape& shape) {
    std::vector<std::pair<double, gp_Pnt>> all;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        GProp_GProps properties;
        BRepGProp::SurfaceProperties(TopoDS::Face(it.Current()), properties);
        all.emplace_back(properties.Mass(), properties.CentreOfMass());
    }
    return all;
}

void testNames(const std::string& stored) {
    const Part first = buildPart({importOf(5, stored)});
    const Part second = buildPart({importOf(5, stored)});
    const auto before = places(first.shape), after = places(second.shape);
    CHECK(first.faces.size() == before.size() && second.faces.size() == after.size());
    CHECK(first.faces.size() == second.faces.size());
    for (std::size_t i = 0; i < first.faces.size(); ++i) {
        const PartFace& face = first.faces[i];
        CHECK(face.names.size() == 1);
        if (face.names.empty()) continue;
        const FaceName name = face.names.front();
        CHECK(name.feature == 5 && name.role == FaceRole::Imported);
        CHECK(name.entity >= 1 && name.entity <= first.faces.size());
        for (std::size_t k = 0; k < i; ++k) CHECK(!(first.faces[k].names.front() == name));

        const PartFace* const same = find(second, name);
        CHECK(same != nullptr);
        if (same == nullptr) continue;
        const auto at = static_cast<std::size_t>(same - second.faces.data());
        CHECK(same->planar == face.planar);
        CHECK(same->frame.origin.Distance(face.frame.origin) < 1e-9);
        CHECK(same->frame.normal.IsEqual(face.frame.normal, 1e-9));
        CHECK(close(after[at].first, before[i].first));
        CHECK(after[at].second.Distance(before[i].second) < 1e-9);
    }
}

void testWorkOnFace(const std::string& stored, double volume, const gp_Pnt& point, const gp_Dir& normal,
                    double bossX, double holeX, double y) {
    const Feature base = importOf(1, stored);
    const Part imported = buildPart({base});
    CHECK(solidVolume(imported.shape) == solidVolume(decodeSolid(stored)));
    const FaceName flat = faceAt(imported, point, normal);

    const Feature boss = circleOn(2, flat, Operation::Add, 4.0, bossX, y, 3.0);
    const Part raised = buildPart({base, boss});
    CHECK(close(solidVolume(raised.shape), volume + 36.0 * kPi));
    const PartFace* const kept = find(raised, flat);
    CHECK(kept != nullptr && kept->frame.normal.IsEqual(normal, 1e-9));

    const Part drilled = buildPart({base, boss, circleOn(3, flat, Operation::Cut, 2.0, holeX, y, 2.0)});
    CHECK(close(solidVolume(drilled.shape), volume + 36.0 * kPi - 8.0 * kPi));
    for (const PartFace& face : drilled.faces) CHECK(!face.names.empty());
}

void testImportAsStep(const std::string& stored) {
    Feature block{2, Operation::Add, Extent::OneSide, false, 20.0, BasePlane::XY, {}, {}, {}};
    const double corners[5][2] = {{40, 0}, {50, 0}, {50, 30}, {40, 30}, {40, 0}};
    for (std::uint32_t i = 0; i < 4; ++i) {
        block.entities.push_back({i + 1, EntityKind::Line, false,
                                  {corners[i][0], corners[i][1], corners[i + 1][0], corners[i + 1][1]}});
    }
    // A flush block is joined, but the imported faces stay apart from it.
    const Part joined = buildPart({importOf(1, stored), block});
    CHECK(close(solidVolume(joined.shape), kBoxVolume + 6000.0));
    CHECK(joined.faces.size() == 11);

    const auto fails = [](const std::vector<Feature>& features, std::uint32_t id) {
        try {
            buildPart(features);
            CHECK(!"the part was built");
        } catch (const FeatureError& error) {
            CHECK(error.feature == id);
        }
    };
    fails({block, importOf(7, stored)}, 7);
    fails({importOf(1, stored), importOf(7, stored)}, 7);
    fails({importOf(1, stored), block, importOf(7, stored)}, 7);
    fails({importOf(7, "not a solid")}, 7);
    fails({importOf(7, "")}, 7);
    Feature mixed = block;
    mixed.solid = stored;
    fails({mixed}, 2);
}

}  // namespace

int main(int argc, char** argv) {
    if (argc != 3) {
        std::fputs("usage: import-test <scratch directory> <sample directory>\n", stderr);
        return 2;
    }
    try {
        scratch = fs::path(argv[1]) / "atlas-import-test";
        if (!fs::create_directory(scratch)) {
            std::fprintf(stderr, "FAIL: %s already exists\n", scratch.string().c_str());
            return 1;
        }
        const fs::path samples(argv[2]);
        const std::string good = textOf(makeFixture());
        testUnits(good);
        testDamaged(good);
        testOtherContents(good);

        const TopoDS_Shape nx = importStep(samples / "827-9999-905.stp");
        const TopoDS_Shape solidWorks = importStep(samples / "innerBearingLimiter.STEP");
        testSamples(nx, solidWorks);

        const TopoDS_Shape box = importText(good);
        checkStorage(box);
        const std::string stored = encodeSolid(box);
        testNames(stored);
        testNames(encodeSolid(nx));
        testNames(encodeSolid(solidWorks));
        testImportAsStep(stored);
        // On the top of the box, clear of its bore.
        testWorkOnFace(stored, kBoxVolume, {0, 0, 20}, {0, 0, 1}, 8.0, 32.0, 8.0);
        // Between the bore and the bolt holes.
        testWorkOnFace(encodeSolid(solidWorks), kSolidWorksVolume, {0, 4.6, 0}, {0, 1, 0}, 28.0, -28.0, 0.0);
        if (failures == 0) fs::remove_all(scratch);
    } catch (const std::exception& error) {
        std::fprintf(stderr, "FAIL: exception: %s\n", error.what());
        return 1;
    }
    if (failures != 0) return 1;
    std::puts("OK: STEP import");
    return 0;
}
