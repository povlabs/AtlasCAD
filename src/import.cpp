#include "import.hpp"

#include "fixture.hpp"
#include "step.hpp"

#include <BinTools.hxx>
#include <BinTools_FormatVersion.hxx>
#include <DESTEP_Parameters.hxx>
#include <Interface_Check.hxx>
#include <Interface_CheckIterator.hxx>
#include <NCollection_IndexedMap.hxx>
#include <STEPControl_Reader.hxx>
#include <StepData_StepModel.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <XSControl_TransferReader.hxx>
#include <XSControl_WorkSession.hxx>

#include <algorithm>
#include <cstdint>
#include <initializer_list>
#include <locale>
#include <new>
#include <sstream>
#include <string_view>
#include <system_error>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

namespace atlas {
namespace {

constexpr std::size_t kMaxBytes = 32 * 1024 * 1024;

// The app translates these sentences, so keep them fixed.
constexpr const char* kUnreadable = "The file could not be read.";
constexpr const char* kTooLarge = "The STEP file is larger than the 32 MiB limit.";
constexpr const char* kEmpty = "The STEP file is empty.";
constexpr const char* kDamaged = "The STEP file is damaged or incomplete.";
constexpr const char* kNoUnit = "The STEP file does not state its length unit.";
constexpr const char* kOnlyMesh = "The STEP file holds only a mesh, not an exact solid.";
constexpr const char* kNoSolid = "The STEP file holds no exact solid.";
constexpr const char* kSeveralSolids = "The STEP file holds several solids, and only one is supported.";
constexpr const char* kLoose = "The STEP file holds loose geometry outside the solid.";
constexpr const char* kFailedChecks = "The solid in the STEP file failed the exact geometry checks.";

[[noreturn]] void refuse(const char* sentence) { throw ImportError(sentence); }

// --- What the file says -----------------------------------------------------
//
// OCCT recovers from broken text, takes millimetres when no unit is given and
// leaves out items it cannot translate, all without a word. So the entity graph
// is read here as well, only as far as needed to notice those cases.

using Id = std::uint64_t;

struct Instance {
    std::vector<std::string_view> types;  // several for a complex instance
    std::vector<Id> refs;                 // in order
};
using Instances = std::unordered_map<Id, Instance>;

struct Token {
    char kind;              // 'w' word, '#' reference, '.' other value, or the punctuation itself
    std::string_view text;  // words only
    Id id;                  // references only
};

bool isDigit(char c) { return c >= '0' && c <= '9'; }
bool isLetter(char c) { return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_' || c == '!'; }

// Reads the next statement without its semicolon. False at the end of the text.
bool nextStatement(std::string_view text, std::size_t& at, std::vector<Token>& out) {
    out.clear();
    int depth = 0;
    while (at < text.size()) {
        const char c = text[at];
        const std::size_t begin = at++;
        const auto run = [&](auto belongs) {
            while (at < text.size() && belongs(text[at])) ++at;
            return text.substr(begin, at - begin);
        };
        if (c == '/' && at < text.size() && text[at] == '*') {
            at = text.find("*/", at + 1);
            if (at == std::string_view::npos) refuse(kDamaged);
            at += 2;
        } else if (c == '\'' || c == '"') {
            // A doubled quote reads as two strings in a row, which is fine here.
            at = text.find(c, at);
            if (at == std::string_view::npos) refuse(kDamaged);
            ++at;
            out.push_back({'.', {}, 0});
        } else if (isLetter(c)) {
            out.push_back({'w', run([](char k) { return isLetter(k) || isDigit(k) || k == '-'; }), 0});
        } else if (c == '#') {
            const std::string_view digits = run(isDigit).substr(1);
            if (digits.empty() || digits.size() > 18) refuse(kDamaged);
            Id id = 0;
            for (const char digit : digits) id = id * 10 + static_cast<Id>(digit - '0');
            out.push_back({'#', {}, id});
        } else if (isDigit(c)) {
            run([](char k) { return isDigit(k) || isLetter(k) || k == '.' || k == '+' || k == '-'; });
            out.push_back({'.', {}, 0});
        } else if (c == ';') {
            if (depth != 0) refuse(kDamaged);
            return true;
        } else if (static_cast<unsigned char>(c) > ' ') {
            depth += c == '(' ? 1 : c == ')' ? -1 : 0;
            if (depth < 0) refuse(kDamaged);
            out.push_back({c, {}, 0});
        }
    }
    if (!out.empty()) refuse(kDamaged);
    return false;
}

// #1=NAME(...) or #1=(NAME(...)NAME(...))
Instance readInstance(const std::vector<Token>& s) {
    if (s.size() < 5 || s[1].kind != '=' || (s[2].kind != 'w' && s[2].kind != '(')
        || s.back().kind != ')') {
        refuse(kDamaged);
    }
    const int nameDepth = s[2].kind == 'w' ? 0 : 1;
    Instance instance;
    int depth = 0;
    for (std::size_t i = 2; i < s.size(); ++i) {
        if (s[i].kind == '(') ++depth;
        else if (s[i].kind == ')') --depth;
        else if (s[i].kind == '#') instance.refs.push_back(s[i].id);
        else if (s[i].kind == 'w' && depth == nameDepth && i + 1 < s.size() && s[i + 1].kind == '(') {
            instance.types.push_back(s[i].text);
        }
    }
    if (instance.types.empty() || (nameDepth == 0 && instance.types.size() != 1)) refuse(kDamaged);
    return instance;
}

// Every instance of the data sections, with all references resolved.
Instances readInstances(std::string_view text) {
    Instances instances;
    std::unordered_set<Id> external;  // defined in another file
    std::string_view section;
    bool sawData = false;
    std::vector<Token> statement;
    for (std::size_t at = text.compare(0, 3, "\xEF\xBB\xBF") == 0 ? 3 : 0;
         nextStatement(text, at, statement);) {
        if (statement.empty()) continue;
        const Token& first = statement.front();
        if (section.empty()) {
            if (first.kind != 'w') refuse(kDamaged);
            if (first.text == "HEADER" || first.text == "DATA" || first.text == "ANCHOR"
                || first.text == "REFERENCE") {
                section = first.text;
                sawData = sawData || section == "DATA";
            }
        } else if (first.kind == 'w' && first.text == "ENDSEC") {
            section = {};
        } else if (section == "DATA") {
            if (first.kind != '#' || !instances.emplace(first.id, readInstance(statement)).second) {
                refuse(kDamaged);
            }
        } else if (section == "REFERENCE" && first.kind == '#') {
            external.insert(first.id);
        }
    }
    if (!section.empty() || !sawData) refuse(kDamaged);
    for (const auto& [id, instance] : instances) {
        for (const Id ref : instance.refs) {
            if (instances.count(ref) == 0 && external.count(ref) == 0) refuse(kDamaged);
        }
    }
    return instances;
}

bool startsWith(std::string_view text, std::string_view with) { return text.substr(0, with.size()) == with; }
bool endsWith(std::string_view text, std::string_view with) {
    return text.size() >= with.size() && text.substr(text.size() - with.size()) == with;
}
bool isOneOf(std::string_view type, std::initializer_list<std::string_view> names) {
    return std::find(names.begin(), names.end(), type) != names.end();
}

bool isRepresentation(std::string_view t) { return endsWith(t, "REPRESENTATION"); }
bool isSolid(std::string_view t) {
    return isOneOf(t, {"MANIFOLD_SOLID_BREP", "BREP_WITH_VOIDS", "FACETED_BREP"});
}
bool isMesh(std::string_view t) {
    return startsWith(t, "TESSELLATED_") || startsWith(t, "TRIANGULATED_")
        || startsWith(t, "COMPLEX_TRIANGULATED_");
}
// Curves, surfaces, shells and the kinds of solid that OCCT does not translate.
bool isLoose(std::string_view t) {
    if (isMesh(t)) return false;
    for (const std::string_view end : {"_CURVE", "_SURFACE", "_FACE", "_SHELL", "_SOLID",
                                       "_SURFACE_MODEL", "_WIREFRAME_MODEL"}) {
        if (endsWith(t, end)) return true;
    }
    return startsWith(t, "B_SPLINE_") || startsWith(t, "SURFACE_OF_")
        || isOneOf(t, {"GEOMETRIC_SET", "GEOMETRIC_CURVE_SET", "PLANE", "LINE", "CIRCLE", "ELLIPSE",
                       "HYPERBOLA", "PARABOLA", "POLYLINE"});
}

// Follows the shape of each product through its representations. Annotations
// hang on draughting models, which point at the shape but are never part of it,
// so geometry that only they use is not reached.
void requireOneKindOfModel(const Instances& instances) {
    const auto is = [&](Id id, auto matches) {
        const auto found = instances.find(id);
        return found != instances.end()
            && std::any_of(found->second.types.begin(), found->second.types.end(), matches);
    };
    const auto named = [](std::string_view name) { return [name](std::string_view t) { return t == name; }; };

    std::vector<Id> queue;
    std::unordered_set<Id> reached;
    const auto reachRepresentations = [&](const std::vector<Id>& refs) {
        for (const Id ref : refs) {
            if (is(ref, isRepresentation) && !is(ref, named("DRAUGHTING_MODEL"))
                && reached.insert(ref).second) {
                queue.push_back(ref);
            }
        }
    };
    std::unordered_map<Id, std::vector<Id>> related;
    for (const auto& [id, instance] : instances) {
        if (is(id, named("SHAPE_DEFINITION_REPRESENTATION"))) {
            if (!instance.refs.empty() && is(instance.refs.front(), named("PRODUCT_DEFINITION_SHAPE"))) {
                reachRepresentations(instance.refs);
            }
        } else if (is(id, named("SHAPE_REPRESENTATION_RELATIONSHIP"))
                   || is(id, named("CONSTRUCTIVE_GEOMETRY_REPRESENTATION_RELATIONSHIP"))) {
            for (const Id ref : instance.refs) {
                if (is(ref, isRepresentation)) related[ref].insert(related[ref].end(), instance.refs.begin(), instance.refs.end());
            }
        }
    }

    bool solid = false, mesh = false, strayMesh = false, loose = false, unitless = false;
    while (!queue.empty()) {
        const Id id = queue.back();
        queue.pop_back();
        if (const auto found = related.find(id); found != related.end()) reachRepresentations(found->second);
        bool unit = false;
        for (const Id item : instances.at(id).refs) {
            const auto found = instances.find(item);
            if (found == instances.end()) refuse(kDamaged);  // the shape is in another file
            const std::vector<Id>& refs = found->second.refs;
            const auto refersTo = [&](auto matches) {
                return std::any_of(refs.begin(), refs.end(), [&](Id ref) { return is(ref, matches); });
            };
            if (is(item, named("GLOBAL_UNIT_ASSIGNED_CONTEXT"))) {
                unit = unit || refersTo(named("LENGTH_UNIT"));
            } else if (is(item, named("MAPPED_ITEM"))) {
                for (const Id map : refs) {
                    if (is(map, named("REPRESENTATION_MAP"))) reachRepresentations(instances.at(map).refs);
                }
            } else if (is(item, isSolid)) {
                solid = true;
            } else if (is(item, isMesh)) {
                mesh = true;
                // A mesh that names the exact body it shows loses nothing.
                strayMesh = strayMesh || !refersTo([](std::string_view t) {
                    return isSolid(t) || (endsWith(t, "_SHELL") && !isMesh(t)) || t == "CONNECTED_FACE_SET";
                });
            } else if (is(item, isLoose)) {
                loose = true;
            }
        }
        unitless = unitless || !unit;
    }
    if (!solid) refuse(mesh && !loose ? kOnlyMesh : kNoSolid);
    if (loose || strayMesh) refuse(kLoose);
    if (unitless) refuse(kNoUnit);
}

void checkText(const std::string& text) {
    if (text.find_first_not_of(" \t\r\n\f\v") == std::string::npos) refuse(kEmpty);
    if (!hasStepEnvelope(text)) refuse(kDamaged);
    const Instances instances = readInstances(text);
    if (instances.empty()) refuse(kEmpty);
    requireOneKindOfModel(instances);
}

// --- What OCCT makes of it --------------------------------------------------

bool hasLooseTopology(const TopoDS_Shape& shape) {
    for (const TopAbs_ShapeEnum type : {TopAbs_SHELL, TopAbs_FACE, TopAbs_WIRE, TopAbs_EDGE, TopAbs_VERTEX}) {
        if (TopExp_Explorer(shape, type, TopAbs_SOLID).More()) return true;
    }
    return false;
}

TopoDS_Shape translate(const std::string& text) {
    // Explicit parameters instead of process-wide Interface_Static values.
    DESTEP_Parameters parameters;
    // Off: a mesh that accompanies the exact solid would come out as a second body.
    parameters.ReadTessellated = static_cast<decltype(parameters.ReadTessellated)>(0);
    STEPControl_Reader reader;
    std::istringstream content(text);
    if (reader.ReadStream("input.step", parameters, content) != IFSelect_RetDone) refuse(kDamaged);
    const auto model = reader.StepModel();
    if (model.IsNull() || model->GlobalCheck()->HasFailed()
        || !reader.WS()->ModelCheckList(false).IsEmpty(true)) {
        refuse(kDamaged);
    }
    reader.SetSystemLengthUnit(1.0);  // translate into millimetres

    const int roots = reader.NbRootsForTransfer();
    if (roots < 1) refuse(kNoSolid);
    if (reader.TransferRoots() != roots
        || !reader.WS()->TransferReader()->LastCheckList().IsEmpty(true)) {
        refuse(kDamaged);
    }

    // Counts placements: one solid used twice is two solids.
    int solids = 0;
    bool loose = false;
    TopoDS_Shape solid;
    for (int i = 1; i <= reader.NbShapes(); ++i) {
        const TopoDS_Shape shape = reader.Shape(i);
        if (shape.IsNull()) continue;
        loose = loose || hasLooseTopology(shape);
        for (TopExp_Explorer it(shape, TopAbs_SOLID); it.More(); it.Next()) {
            solid = it.Current();
            ++solids;
        }
    }
    if (solids > 1) refuse(kSeveralSolids);
    if (solids == 0) refuse(kFailedChecks);  // the text did promise one
    if (loose) refuse(kLoose);
    return solid;
}

// Runs one stage and gives any unexpected failure the sentence of that stage.
template <class Work>
auto stage(const char* sentence, Work work) {
    try {
        return work();
    } catch (const ImportError&) {
        throw;
    } catch (const std::bad_alloc&) {
        throw;
    } catch (const std::exception&) {
        refuse(sentence);
    }
}

std::string write(const TopoDS_Shape& solid) {
    std::ostringstream stream(std::ios::out | std::ios::binary);
    stream.imbue(std::locale::classic());
    // A fixed version, so that an OCCT update does not change the format.
    BinTools::Write(solid, stream, false, false, BinTools_FormatVersion_VERSION_4);
    if (!stream) throw std::runtime_error("the solid could not be encoded");
    return stream.str();
}

}  // namespace

TopoDS_Shape importStep(const std::filesystem::path& path) {
    std::error_code error;
    if (std::filesystem::is_regular_file(path, error)) {
        const auto size = std::filesystem::file_size(path, error);
        if (!error && size > kMaxBytes) refuse(kTooLarge);
    }
    const std::string text = stage(kUnreadable, [&] { return loadStepText(path, kMaxBytes); });
    stage(kDamaged, [&] { checkText(text); });
    const TopoDS_Shape translated = stage(kDamaged, [&] { return translate(text); });
    return stage(kFailedChecks, [&] {
        // Check and hand out what will be stored, not what it was made from.
        const TopoDS_Shape solid = decodeSolid(encodeSolid(translated));
        validateSolid(solid);
        if (!(solidVolume(solid) > 0.0)) refuse(kFailedChecks);
        return solid;
    });
}

std::string encodeSolid(const TopoDS_Shape& solid) {
    if (solid.IsNull() || solid.ShapeType() != TopAbs_SOLID) {
        throw std::invalid_argument("only a solid can be encoded");
    }
    // Reading normalises directions, which can move their last bit, and checks
    // can leave a mark on a shape. So repeat until the bytes read back to
    // themselves. Should rounding never settle, the last bytes are still exact.
    std::string data = write(solid);
    for (int i = 0; i < 8; ++i) {
        const TopoDS_Shape copy = decodeSolid(data);
        NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher> parts;
        TopExp::MapShapes(copy, parts);
        for (int k = 1; k <= parts.Extent(); ++k) {
            TopoDS_Shape part = parts(k);
            part.Checked(false);
        }
        std::string again = write(copy);
        if (again == data) break;
        data = std::move(again);
    }
    return data;
}

TopoDS_Shape decodeSolid(const std::string& data) {
    TopoDS_Shape solid;
    try {
        std::istringstream stream(data, std::ios::in | std::ios::binary);
        stream.imbue(std::locale::classic());
        BinTools::Read(solid, stream);
    } catch (const std::bad_alloc&) {
        throw;
    } catch (const std::exception&) {
        throw std::runtime_error("the stored solid is damaged");
    }
    if (solid.IsNull() || solid.ShapeType() != TopAbs_SOLID) {
        throw std::runtime_error("the stored solid is damaged");
    }
    return solid;
}

}  // namespace atlas
