// STEP adapter tests. Usage: <test> <scratch directory>
// Creates and removes its own subdirectory of the scratch directory.

#include "../src/step.hpp"

#include <BRepAlgoAPI_Cut.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeVertex.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRep_Builder.hxx>
#include <DESTEP_Parameters.hxx>
#include <GProp_GProps.hxx>
#include <Interface_Static.hxx>
#include <STEPControl_Controller.hxx>
#include <STEPControl_Writer.hxx>
#include <StepData_StepModel.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <gp_Ax2.hxx>
#include <gp_Dir.hxx>
#include <gp_Pnt.hxx>

#include <cmath>
#include <cstdio>
#include <exception>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>

namespace fs = std::filesystem;

namespace {

int failures = 0;

void check(bool condition, const std::string& what) {
    if (!condition) {
        std::fprintf(stderr, "FAIL: %s\n", what.c_str());
        ++failures;
    }
}

// The call must fail with a std::exception.
template <class Call>
void rejects(const std::string& what, Call call) {
    try {
        call();
        check(false, what + " was accepted");
    } catch (const std::exception& error) {
        std::printf("rejected %s: %s\n", what.c_str(), error.what());
    }
}

std::string slurp(const fs::path& path) {
    std::ifstream file(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(file), std::istreambuf_iterator<char>()};
}

void spit(const fs::path& path, const std::string& text) {
    std::ofstream file(path, std::ios::binary);
    file << text;
    file.close();
    check(static_cast<bool>(file), "test input could be written");
}

double volume(const TopoDS_Shape& shape) {
    GProp_GProps properties;
    BRepGProp::VolumeProperties(shape, properties);
    return properties.Mass();
}

int faceCount(const TopoDS_Shape& shape) {
    int count = 0;
    for (TopExp_Explorer it(shape, TopAbs_FACE); it.More(); it.Next()) {
        ++count;
    }
    return count;
}

TopoDS_Shape drilledBox() {
    const TopoDS_Shape box = BRepPrimAPI_MakeBox(40.0, 30.0, 20.0).Shape();
    const gp_Ax2 axis(gp_Pnt(20.0, 15.0, -1.0), gp_Dir(0.0, 0.0, 1.0));
    return BRepAlgoAPI_Cut(box, BRepPrimAPI_MakeCylinder(axis, 5.0, 22.0).Shape()).Shape();
}

// Writes with the raw OCCT writer to produce files the adapter must refuse.
void writeRaw(const fs::path& path, const TopoDS_Shape& first, const TopoDS_Shape* second,
              UnitsMethods_LengthUnit unit) {
    DESTEP_Parameters parameters;
    parameters.WriteUnit = unit;
    STEPControl_Writer writer;
    check(writer.Transfer(first, STEPControl_AsIs, parameters) == IFSelect_RetDone, "raw transfer");
    if (second != nullptr) {
        check(writer.Transfer(*second, STEPControl_AsIs, parameters) == IFSelect_RetDone,
              "raw second transfer");
    }
    std::ofstream file(path, std::ios::binary);
    check(writer.WriteStream(file) == IFSelect_RetDone, "raw write");
}

void run(const fs::path& dir) {
    const TopoDS_Shape part = drilledBox();
    const double expected = 24000.0 - 500.0 * std::acos(-1.0);

    // Round trip through a non-ASCII path.
    const fs::path good = dir / fs::u8path(u8"part-\u00D6-\u6E2C.step");
    atlas::writeStep(part, good);
    const TopoDS_Shape loaded = atlas::readStep(good);
    check(std::abs(volume(loaded) - expected) <= expected * 1e-6, "round trip volume");
    check(faceCount(loaded) > 0, "round trip faces");
    const std::string text = slurp(good);

    // Caller settings are neither honoured nor changed.
    STEPControl_Controller::Init();
    const std::string previous = Interface_Static::CVal("write.step.unit");
    check(Interface_Static::SetCVal("write.step.unit", "INCH"), "set global unit");
    const int inchSetting = Interface_Static::IVal("write.step.unit");
    atlas::writeStep(part, dir / "global.step");
    check(std::abs(volume(atlas::readStep(dir / "global.step")) - expected) <= expected * 1e-6,
          "round trip with inch global setting");
    check(Interface_Static::IVal("write.step.unit") == inchSetting, "global unit left alone");
    Interface_Static::SetCVal("write.step.unit", previous.c_str());

    // Bad writes.
    rejects("existing staging path", [&] { atlas::writeStep(part, good); });
    check(slurp(good) == text, "existing file untouched");
    rejects("directory as target", [&] { atlas::writeStep(part, dir); });
    rejects("missing parent", [&] { atlas::writeStep(part, dir / "absent" / "a.step"); });

    const fs::path unwanted = dir / "unwanted.step";
    rejects("null shape", [&] { atlas::writeStep(TopoDS_Shape(), unwanted); });
    BRep_Builder builder;
    TopoDS_Compound compound;
    builder.MakeCompound(compound);
    rejects("empty compound", [&] { atlas::writeStep(compound, unwanted); });
    const TopoDS_Shape face = TopExp_Explorer(part, TopAbs_FACE).Current();
    rejects("bare face", [&] { atlas::writeStep(face, unwanted); });
    const TopoDS_Shape other = BRepPrimAPI_MakeBox(gp_Pnt(100.0, 0.0, 0.0), 1.0, 1.0, 1.0).Shape();
    builder.Add(compound, part);
    builder.Add(compound, other);
    rejects("two solids", [&] { atlas::writeStep(compound, unwanted); });
    const TopoDS_Edge edge = BRepBuilderAPI_MakeEdge(gp_Pnt(100.0, 0.0, 0.0),
                                                     gp_Pnt(110.0, 0.0, 0.0)).Edge();
    const auto rejectsExtra = [&](const std::string& what, const TopoDS_Shape& extra) {
        TopoDS_Compound mixed;
        builder.MakeCompound(mixed);
        builder.Add(mixed, part);
        builder.Add(mixed, extra);
        rejects(what, [&] { atlas::writeStep(mixed, unwanted); });
    };
    rejectsExtra("solid plus wire", BRepBuilderAPI_MakeWire(edge).Wire());
    rejectsExtra("solid plus edge", edge);
    rejectsExtra("solid plus vertex",
                 BRepBuilderAPI_MakeVertex(gp_Pnt(100.0, 0.0, 0.0)).Vertex());
    check(!fs::exists(unwanted), "rejected writes leave no file");

    // Bad reads.
    const fs::path bad = dir / "bad.step";
    rejects("missing file", [&] { atlas::readStep(dir / "absent.step"); });
    rejects("directory as input", [&] { atlas::readStep(dir); });
    const auto rejectsText = [&](const std::string& what, const std::string& content) {
        spit(bad, content);
        rejects(what, [&] { atlas::readStep(bad); });
    };
    rejectsText("empty file", "");
    rejectsText("not STEP", "solid nothing\nendsolid nothing\n");
    rejectsText("empty exchange",
                "ISO-10303-21;\nHEADER;\nENDSEC;\nDATA;\nENDSEC;\nEND-ISO-10303-21;\n");
    rejectsText("half file", text.substr(0, text.size() / 2));
    const std::size_t footer = text.rfind("END-ISO-10303-21;");
    check(footer != std::string::npos, "footer present");
    rejectsText("missing footer", text.substr(0, footer));
    rejectsText("truncated footer", text.substr(0, footer + 8));
    rejectsText("half file with footer",
                text.substr(0, text.size() / 2) + "\nEND-ISO-10303-21;\n");

    // A valid file padded past the limit is refused for its size alone.
    rejectsText("oversize file", text + std::string(8 * 1024 * 1024, '\n'));

    std::string dangling = text;
    const std::size_t surface = dangling.find("CYLINDRICAL_SURFACE");
    check(surface != std::string::npos, "bore surface present");
    if (surface != std::string::npos) {
        const std::size_t begin = dangling.rfind('#', surface);
        dangling.erase(begin, dangling.find(';', surface) + 1 - begin);
        rejectsText("missing entity", dangling);
    }

    std::string garbled = text;
    const std::size_t point = garbled.find("CARTESIAN_POINT");
    check(point != std::string::npos, "point present");
    if (point != std::string::npos) {
        garbled.insert(garbled.find('(', point), ")) ??? ");
        rejectsText("malformed entity", garbled);
    }

    writeRaw(dir / "inch.step", part, nullptr, UnitsMethods_LengthUnit_Inch);
    rejects("inch units", [&] { atlas::readStep(dir / "inch.step"); });
    writeRaw(dir / "roots.step", part, &other, UnitsMethods_LengthUnit_Millimeter);
    rejects("two roots", [&] { atlas::readStep(dir / "roots.step"); });
    writeRaw(dir / "face.step", face, nullptr, UnitsMethods_LengthUnit_Millimeter);
    rejects("face-only root", [&] { atlas::readStep(dir / "face.step"); });

    // Failures leave the reader usable.
    check(faceCount(atlas::readStep(good)) == faceCount(loaded), "read after failures");
}

}  // namespace

int main(int argc, char** argv) {
    if (argc != 2) {
        std::fputs("usage: step-test <scratch directory>\n", stderr);
        return 2;
    }
    try {
        const fs::path dir = fs::path(argv[1]) / "atlas-step-test";
        if (!fs::create_directory(dir)) {
            std::fprintf(stderr, "FAIL: %s already exists\n", dir.string().c_str());
            return 1;
        }
        run(dir);
        if (failures == 0) {
            fs::remove_all(dir);
        }
    } catch (const std::exception& error) {
        std::fprintf(stderr, "FAIL: exception: %s\n", error.what());
        return 1;
    }
    if (failures != 0) {
        return 1;
    }
    std::puts("OK: STEP adapter");
    return 0;
}
