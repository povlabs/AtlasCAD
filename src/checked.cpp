#include "checked.hpp"

#include "fixture.hpp"

#include <BOPAlgo_ArgumentAnalyzer.hxx>
#include <BOPAlgo_CheckResult.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepBndLib.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepGProp.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepTools.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <GCPnts_AbscissaPoint.hxx>
#include <GCPnts_QuasiUniformAbscissa.hxx>
#include <GProp_GProps.hxx>
#include <NCollection_List.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Edge.hxx>
#include <TopoDS_Vertex.hxx>
#include <gp_Circ.hxx>
#include <gp_Dir.hxx>
#include <gp_Pln.hxx>
#include <gp_Pnt.hxx>
#include <gp_Vec.hxx>
#include <gp_XYZ.hxx>

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <limits>
#include <new>
#include <string>
#include <utility>

namespace atlas {
namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kInfinity = std::numeric_limits<double>::infinity();
constexpr double kJoin = 1e-5;  // mm, points closer than this meet, as in part.cpp

const char* const kShellFailed = "this solid could not be hollowed";
const char* const kSweepFailed = "this profile could not be swept";
const char* const kLoftFailed = "these sections could not be joined";

[[noreturn]] void refuse(const std::string& why) { throw Refused(why); }

// Turns any other failure, such as an exception from inside OCCT, into a refusal
// that starts with a plain reason.
template <class Work>
auto guarded(const char* reason, const Work& work) {
    try {
        return work();
    } catch (const Refused&) {
        throw;
    } catch (const std::bad_alloc&) {
        throw;
    } catch (const std::exception& error) {
        const char* const what = error.what();
        refuse(what != nullptr && *what != '\0' ? std::string(reason) + ": " + what : reason);
    }
}

bool finite(const gp_XYZ& p) { return std::isfinite(p.X()) && std::isfinite(p.Y()) && std::isfinite(p.Z()); }

void requireFinite(const TopoDS_Shape& shape) {
    for (TopExp_Explorer it(shape, TopAbs_VERTEX); it.More(); it.Next()) {
        const TopoDS_Vertex vertex = TopoDS::Vertex(it.Current());
        if (!finite(BRep_Tool::Pnt(vertex).XYZ()) || !std::isfinite(BRep_Tool::Tolerance(vertex))) {
            refuse("the shape contains a number that is not finite");
        }
    }
}

// What every result must be, whichever tool made it.
void requireExactSolid(const TopoDS_Shape& result) {
    validateSolid(result);
    for (TopExp_Explorer it(result, TopAbs_VERTEX); it.More(); it.Next()) {
        // Written so that a tolerance that is not a number fails too.
        if (!(BRep_Tool::Tolerance(TopoDS::Vertex(it.Current())) <= kMaxVertexTolerance)) {
            refuse("a corner is less exact than 0.01 mm");
        }
    }
}

// OCCT's own test, which intersects every pair of faces. It is exact but slow on
// long curved faces: up to 47 s on a spring. So each caller says why it needs it.
void requireNoSelfIntersection(const TopoDS_Shape& result) {
    BOPAlgo_ArgumentAnalyzer analyzer;
    analyzer.SetShape1(result);
    analyzer.SelfInterMode() = true;
    analyzer.Perform();
    for (const BOPAlgo_CheckResult& fault : analyzer.GetCheckResult()) {
        if (fault.GetCheckStatus() == BOPAlgo_SelfIntersect) refuse("the result crosses itself");
    }
    if (analyzer.HasFaulty()) refuse("the result could not be tested for crossing itself");
}

// --- Sweep: contact, judged from the path ------------------------------------

// The profile lies between two circles around the path: it covers the inner one
// and stays within the outer one. They are equal for a round profile.
struct Reach {
    double inner, outer;
};

Reach reachOf(const TopoDS_Face& profile, const gp_Pnt& centre) {
    const TopoDS_Wire outline = BRepTools::OuterWire(profile);
    Reach reach{kInfinity, 0.0};
    bool round = true;
    for (TopExp_Explorer it(outline, TopAbs_EDGE); it.More(); it.Next()) {
        const BRepAdaptor_Curve curve(TopoDS::Edge(it.Current()));
        if (curve.GetType() == GeomAbs_Circle && curve.Circle().Location().Distance(centre) <= kJoin) {
            const double radius = curve.Circle().Radius();
            reach = {std::min(reach.inner, radius), std::max(reach.outer, radius)};
            continue;
        }
        round = false;
        // Between two samples the distance changes by at most half the length
        // between them, so these bounds are safe for any curve.
        constexpr int kSamples = 65;
        const double slack = GCPnts_AbscissaPoint::Length(curve) / (kSamples - 1) / 2.0;
        const GCPnts_QuasiUniformAbscissa samples(curve, kSamples);
        if (!samples.IsDone()) refuse("the profile outline could not be measured");
        for (int i = 1; i <= samples.NbPoints(); ++i) {
            const double distance = curve.Value(samples.Parameter(i)).Distance(centre);
            reach.inner = std::min(reach.inner, distance - slack);
            reach.outer = std::max(reach.outer, distance + slack);
        }
    }
    if (!round) {
        // A hollow shape such as a U need not cover its own centre at all.
        const BRepClass_FaceClassifier where(profile, centre, kJoin);
        if (where.State() != TopAbs_IN) reach.inner = 0.0;
        reach.inner = std::max(reach.inner, 0.0);
    }
    return reach;
}

// One edge of the path, or several lines that continue each other.
struct Span {
    bool straight;
    gp_XYZ from, to;
    gp_XYZ in, out;  // unit tangents at both ends, along the path
    double length;
    double bend;     // smallest radius of curvature, infinite for a line
    TopoDS_Edge edge;
};

// A turn of more than 0.01 rad is a sharp corner, as in OCCT's pipe builder.
// A smaller one counts as a tight bend, and the volume check judges the result.
constexpr double kSharp = 0.01;
bool sharp(const Span& before, const Span& after) { return gp_Dir(before.out).Angle(gp_Dir(after.in)) > kSharp; }

double tightestBend(const BRepAdaptor_Curve& curve, double length) {
    if (curve.GetType() == GeomAbs_Line) return kInfinity;
    if (curve.GetType() == GeomAbs_Circle) return curve.Circle().Radius();
    // Reads the curvature at many points. The turn between two points also
    // counts, so a kink between them is not missed.
    constexpr int kSamples = 1025;
    const GCPnts_QuasiUniformAbscissa samples(curve, kSamples);
    if (!samples.IsDone()) refuse("the path could not be measured");
    double curvature = 0.0;
    gp_Vec last;
    for (int i = 1; i <= samples.NbPoints(); ++i) {
        gp_Pnt point;
        gp_Vec first, second;
        curve.D2(samples.Parameter(i), point, first, second);
        const double speed = first.Magnitude();
        if (!(speed > 1e-12)) refuse("the path has a point without a direction");
        curvature = std::max(curvature, first.Crossed(second).Magnitude() / (speed * speed * speed));
        if (i > 1) curvature = std::max(curvature, last.Angle(first) * (samples.NbPoints() - 1) / length);
        last = first;
    }
    return curvature > 0.0 ? 1.0 / curvature : kInfinity;
}

std::vector<Span> spansOf(const TopoDS_Wire& path) {
    std::vector<Span> spans;
    int walked = 0;
    for (BRepTools_WireExplorer it(path); it.More(); it.Next(), ++walked) {
        const TopoDS_Edge edge = it.Current();
        const BRepAdaptor_Curve curve(edge);
        const bool reversed = edge.Orientation() == TopAbs_REVERSED;
        gp_Pnt from, to;
        gp_Vec in, out;
        curve.D1(curve.FirstParameter(), from, in);
        curve.D1(curve.LastParameter(), to, out);
        if (reversed) {
            std::swap(from, to);
            std::swap(in, out);
            in.Reverse();
            out.Reverse();
        }
        const double length = GCPnts_AbscissaPoint::Length(curve);
        if (!finite(from.XYZ()) || !finite(to.XYZ()) || !std::isfinite(length)) {
            refuse("the path contains a number that is not finite");
        }
        if (!(length > kJoin)) refuse("the path has an edge without length");
        if (!(in.Magnitude() > 1e-12 && out.Magnitude() > 1e-12)) refuse("the path has a point without a direction");
        Span span{curve.GetType() == GeomAbs_Line, from.XYZ(), to.XYZ(), in.Normalized().XYZ(),
                  out.Normalized().XYZ(), length, tightestBend(curve, length), edge};
        if (!spans.empty()) {
            Span& before = spans.back();
            if ((span.from - before.to).Modulus() > kJoin) refuse("the path must be one unbroken line");
            if (before.straight && span.straight && gp_Dir(before.out).Angle(gp_Dir(span.in)) < 1e-9) {
                before.to = span.to;
                before.length += span.length;
                continue;
            }
        }
        spans.push_back(span);
    }
    int edges = 0;
    for (TopExp_Explorer it(path, TopAbs_EDGE); it.More(); it.Next()) ++edges;
    if (spans.empty() || walked != edges) refuse("the path must be one unbroken line");
    if ((spans.front().from - spans.back().to).Modulus() <= kJoin) refuse("the path must have two ends");
    return spans;
}

double lengthOf(const std::vector<Span>& spans) {
    double length = 0.0;
    for (const Span& span : spans) length += span.length;
    return length;
}

// A short straight piece of the path. Curves are cut so finely that a piece
// stays within Contact::error of them.
struct Piece {
    gp_XYZ from, to;
    double start, end;            // distance along the path
    double reach;                 // how far the solid may extend from this piece
    double wholeFrom, wholeTo;    // where no corner cuts the profile
    std::size_t run;              // pieces without a sharp corner between them
    std::size_t cornerBefore, cornerAfter;  // of its leg, kNone without one
};
constexpr std::size_t kNone = static_cast<std::size_t>(-1);

// Finds out from the path whether the swept solid can touch itself.
//
// Within one smooth run, take the smallest bend radius b. Two points less than
// pi * b apart along the path cannot be in contact while the profile reaches
// less than b. Points further apart along it start at least 2b apart in space
// (Schur's theorem). So only pairs that are "far" along the path need a look, and
// without one closer than twice the reach there is no contact. A close pair whose
// connecting line is square to the path at both ends is certain contact.
//
// This takes milliseconds where OCCT's test takes up to 47 s. For a round
// profile it decides, except where a path end or a corner comes close to another
// part of the path. For other profiles it may only prove that there is none.
class Contact {
public:
    Contact(const std::vector<Span>& spans, Reach reach) : inner_(reach.inner), outer_(reach.outer) {
        // Touching counts as contact, and this much is lost to the short pieces.
        error_ = 1e-4 * outer_;
        cut(spans);
        limit_ = 0.0;
        for (const Piece& piece : pieces_) limit_ = std::max(limit_, 2.0 * piece.reach);
    }

    // Throws Refused for certain contact. Returns whether there is none for sure.
    bool provenClear() {
        search(0, pieces_.size(), 0, pieces_.size());
        if (touching_) refuse("the sweep would touch itself");
        return !unclear_;
    }

private:
    void cut(const std::vector<Span>& spans) {
        // More would need too much memory. A normal part has a few thousand.
        constexpr double kMostPieces = 500000;
        double at = 0.0;
        for (std::size_t first = 0; first < spans.size();) {
            std::size_t last = first;
            double bend = spans[first].bend;
            while (last + 1 < spans.size() && !sharp(spans[last], spans[last + 1])) {
                const Span& a = spans[last];
                const Span& b = spans[++last];
                // A turn too small for a corner bends like an arc over both halves.
                const double turn = gp_Dir(a.out).Angle(gp_Dir(b.in));
                if (turn > 1e-6) bend = std::min(bend, (a.length + b.length) / 2.0 / turn);
                bend = std::min(bend, b.bend);
            }
            const std::size_t run = far_.size();
            far_.push_back(kPi * bend);
            const double step = std::min(bend / 32.0, std::sqrt(8.0 * bend * error_));
            for (std::size_t i = first; i <= last; ++i) {
                const Span& span = spans[i];
                const bool cornerBefore = i == first && first > 0, cornerAfter = i == last && last + 1 < spans.size();
                // At a corner the solid is cut along the plane halfway between both
                // legs. It reaches further than the profile outside the turn, and
                // less far than the leg inside it.
                double reach = outer_, before = 0.0, after = 0.0;
                const auto corner = [&](const gp_XYZ& in, const gp_XYZ& out, double& lost) {
                    const double cosine = in.Dot(out);
                    reach = std::max(reach, outer_ * std::sqrt(2.0 / (1.0 + cosine)));
                    lost = inner_ * std::sqrt(std::max(0.0, 1.0 - cosine) / (1.0 + cosine));
                };
                if (cornerBefore) corner(spans[i - 1].out, span.in, before);
                if (cornerAfter) corner(span.out, spans[i + 1].in, after);

                const double wanted = std::isfinite(step) ? std::ceil(span.length / step) : 1.0;
                if (static_cast<double>(pieces_.size()) + wanted > kMostPieces) {
                    refuse("the path is too long to check for this profile");
                }
                const int count = std::max(1, static_cast<int>(wanted));
                const std::vector<gp_XYZ> points = pointsOn(span, count);
                for (std::size_t k = 0; k + 1 < points.size(); ++k) {
                    const double part = span.length / static_cast<double>(points.size() - 1);
                    pieces_.push_back({points[k], points[k + 1], at + part * static_cast<double>(k),
                                       at + part * static_cast<double>(k + 1), reach, at + before,
                                       at + span.length - after, run, cornerBefore ? i : kNone,
                                       cornerAfter ? i + 1 : kNone});
                }
                at += span.length;
            }
            first = last + 1;
        }
    }

    static std::vector<gp_XYZ> pointsOn(const Span& span, int count) {
        std::vector<gp_XYZ> points;
        if (span.straight) {
            for (int i = 0; i <= count; ++i) points.push_back(span.from + (span.to - span.from) * (double(i) / count));
            return points;
        }
        const BRepAdaptor_Curve curve(span.edge);
        const GCPnts_QuasiUniformAbscissa samples(curve, count + 1);
        if (!samples.IsDone() || samples.NbPoints() < 2) refuse("the path could not be measured");
        for (int i = 1; i <= samples.NbPoints(); ++i) {
            points.push_back(curve.Value(samples.Parameter(i)).XYZ());
            if (!finite(points.back())) refuse("the path contains a number that is not finite");
        }
        if (span.edge.Orientation() == TopAbs_REVERSED) std::reverse(points.begin(), points.end());
        return points;
    }

    // Looks at all pairs from two ranges of pieces, which are equal or apart.
    // A range lies in a ball around its middle, so most pairs are skipped.
    void search(std::size_t a, std::size_t aEnd, std::size_t b, std::size_t bEnd) {
        const Piece &a0 = pieces_[a], &b1 = pieces_[bEnd - 1];
        if (a0.run == b1.run && b1.end - a0.start < far_[a0.run]) return;
        const std::size_t aSize = aEnd - a, bSize = bEnd - b;
        if (a == b) {
            if (aSize == 1) return;
            const std::size_t middle = a + aSize / 2;
            search(a, middle, a, middle);
            search(middle, aEnd, middle, aEnd);
            search(a, middle, middle, aEnd);
            return;
        }
        const auto ball = [&](std::size_t from, std::size_t to, double& radius) {
            const Piece& middle = pieces_[from + (to - from) / 2];
            radius = std::max(middle.start - pieces_[from].start, pieces_[to - 1].end - middle.start);
            return middle.from;
        };
        double aRadius = 0.0, bRadius = 0.0;
        const gp_XYZ aBall = ball(a, aEnd, aRadius), bBall = ball(b, bEnd, bRadius);
        if ((aBall - bBall).Modulus() - aRadius - bRadius > limit_ + 2.0 * error_) return;
        if (aSize == 1 && bSize == 1) {
            judge(a0, b1);
        } else if (aSize >= bSize) {
            search(a, a + aSize / 2, b, bEnd);
            search(a + aSize / 2, aEnd, b, bEnd);
        } else {
            search(a, aEnd, b, b + bSize / 2);
            search(a, aEnd, b + bSize / 2, bEnd);
        }
    }

    // One pair, a before b.
    void judge(const Piece& a, const Piece& b) {
        // The plane through a corner keeps its two legs apart.
        if (a.cornerAfter != kNone && a.cornerAfter == b.cornerBefore) return;

        // Closest points of two segments.
        const gp_XYZ u = a.to - a.from, v = b.to - b.from, w = a.from - b.from;
        const double uu = u.Dot(u), vv = v.Dot(v), uv = u.Dot(v), uw = u.Dot(w), vw = v.Dot(w);
        const double size = uu * vv - uv * uv;
        double s = size > 1e-12 * uu * vv ? std::clamp((uv * vw - vv * uw) / size, 0.0, 1.0) : 0.5;
        double t = (uv * s + vw) / vv;
        if (t < 0.0 || t > 1.0) {
            t = std::clamp(t, 0.0, 1.0);
            s = std::clamp((uv * t - uw) / uu, 0.0, 1.0);
        }
        const gp_XYZ between = w + u * s - v * t;
        const double distance = between.Modulus();

        if (distance <= 10.0 * error_) refuse("the path crosses itself");
        if (distance > a.reach + b.reach + 2.0 * error_) return;

        // Square to both, within the few degrees lost to the short pieces, and
        // where both profiles are whole.
        const double aAt = a.start + s * (a.end - a.start), bAt = b.start + t * (b.end - b.start);
        constexpr double kSquare = 0.05;
        const bool certain = distance <= 2.0 * inner_ + error_
            && std::fabs(between.Dot(u)) <= kSquare * distance * std::sqrt(uu)
            && std::fabs(between.Dot(v)) <= kSquare * distance * std::sqrt(vv)
            && aAt >= a.wholeFrom && aAt <= a.wholeTo && bAt >= b.wholeFrom && bAt <= b.wholeTo;
        (certain ? touching_ : unclear_) = true;
        // From here on only a worse finding matters: a path that crosses itself
        // after certain contact, and certain contact after a doubt.
        limit_ = touching_ ? 10.0 * error_ : 2.0 * inner_ + error_;
    }

    double inner_, outer_, error_ = 0.0, limit_ = 0.0;
    std::vector<Piece> pieces_;
    std::vector<double> far_;  // for each run
    bool touching_ = false, unclear_ = false;
};

// Throws Refused where the path cannot carry the profile. Returns whether the
// solid is sure not to touch itself. Without that, the result needs OCCT's test.
bool fitsPath(const std::vector<Span>& spans, Reach reach) {
    bool clear = true;
    double bend = kInfinity;
    for (std::size_t i = 0; i < spans.size(); ++i) {
        bend = std::min(bend, spans[i].bend);
        // How much longer each side of a straight leg gets for every millimetre
        // away from the path, because of the slanted cuts at its corners.
        gp_XYZ slant(0.0, 0.0, 0.0);
        bool corners = false;
        const auto corner = [&](const Span& before, const Span& after, const gp_XYZ& other, double sign) {
            if (!sharp(before, after)) return;
            // OCCT made an invalid solid for an arc of 30 mm and one of 300 mm
            // that met a line at a sharp corner.
            if (!before.straight || !after.straight) refuse("a sharp corner must join two straight legs");
            const double sum = 1.0 + before.out.Dot(after.in);
            if (sum < 1e-9) refuse("the path crosses itself");  // it turns straight back
            slant += other * (sign / sum);
            corners = true;
        };
        if (i > 0) corner(spans[i - 1], spans[i], spans[i - 1].out, 1.0);
        if (i + 1 < spans.size()) corner(spans[i], spans[i + 1], spans[i + 1].in, -1.0);
        if (corners) {
            const double lost = (slant - spans[i].in * slant.Dot(spans[i].in)).Modulus();
            if (reach.inner * lost >= spans[i].length) refuse("a leg of the path is too short for its corner");
            if (reach.outer * lost >= spans[i].length) clear = false;
        }
    }
    if (bend <= reach.inner * (1.0 + 1e-6)) refuse("the path bends too tightly for this profile");
    if (bend <= reach.outer * (1.0 + 1e-6)) clear = false;
    return Contact(spans, reach).provenClear() && clear;
}

GProp_GProps areaOf(const TopoDS_Face& face) {
    GProp_GProps properties;
    BRepGProp::SurfaceProperties(face, properties);
    return properties;
}

// --- Loft --------------------------------------------------------------------

gp_Pln planeOf(const TopoDS_Wire& section) {
    if (section.IsNull()) refuse("a chosen section is missing");
    requireFinite(section);
    if (!BRep_Tool::IsClosed(section)) refuse("every section must be a closed outline");
    BRepBuilderAPI_MakeFace face(section, true);
    if (!face.IsDone()) refuse("every section must be flat");
    if (!BRepCheck_Analyzer(face.Face(), true, false, true).IsValid()) refuse("a section is not a clean outline");
    return BRepAdaptor_Surface(face.Face()).Plane();
}

}  // namespace

// --- Shell -------------------------------------------------------------------

void checkShellInput(const ShellInput& input) {
    guarded(kShellFailed, [&] {
        if (input.solid.IsNull()) refuse("the solid is missing");
        // Without an opening OCCT returns only the inner body.
        if (input.openings.empty()) refuse("choose at least one face to open");
        for (const TopoDS_Face& opening : input.openings) {
            // A null face crashes OCCT, which no handler can catch.
            if (opening.IsNull()) refuse("a chosen face is missing");
            bool found = false;
            for (TopExp_Explorer it(input.solid, TopAbs_FACE); it.More() && !found; it.Next()) {
                found = it.Current().IsSame(opening);
            }
            if (!found) refuse("a chosen face is not part of the solid");
        }
        if (!(std::isfinite(input.thickness) && input.thickness > 0.0)) {
            refuse("the wall thickness must be above zero");
        }
        requireFinite(input.solid);
        validateSolid(input.solid);
        // Keeps absurd numbers away from OCCT.
        Bnd_Box box;
        BRepBndLib::Add(input.solid, box);
        if (input.thickness >= std::sqrt(box.SquareExtent())) refuse("the walls leave no cavity");
    });
}

// No self-intersection test: every wrong shell that we know shows up in the
// volume, in a vertex tolerance or as an invalid solid.
void checkShellResult(const ShellInput& input, const TopoDS_Shape& result) {
    guarded(kShellFailed, [&] {
        requireExactSolid(result);
        const double before = solidVolume(input.solid), after = solidVolume(result);
        if (!(after > 0.0)) refuse("this solid could not be hollowed: its volume is not above zero");
        // OCCT returns the input unchanged when the walls fill it. The integration
        // is good to 1e-9, so a smaller change than this is no cavity.
        if (!(after < before * (1.0 - 1e-7))) refuse("the walls leave no cavity");
    });
}

TopoDS_Shape makeShell(const ShellInput& input) {
    checkShellInput(input);
    const TopoDS_Shape result = guarded(kShellFailed, [&] {
        NCollection_List<TopoDS_Shape> openings;
        for (const TopoDS_Face& opening : input.openings) openings.Append(opening);
        BRepOffsetAPI_MakeThickSolid shell;
        // A negative offset goes inwards. The full intersection option compares all
        // walls, not only neighbours. Without it a wall thicker than a fillet fails.
        constexpr double kTolerance = 1e-3;
        constexpr bool kFullIntersection = true, kRemoveSelfIntersection = false;  // the second is not implemented
        shell.MakeThickSolidByJoin(input.solid, openings, -input.thickness, kTolerance, BRepOffset_Skin,
                                   kFullIntersection, kRemoveSelfIntersection, GeomAbs_Arc);
        if (!shell.IsDone()) refuse(kShellFailed);
        return shell.Shape();
    });
    checkShellResult(input, result);
    return result;
}

// --- Sweep -------------------------------------------------------------------

void checkSweepInput(const SweepInput& input) {
    guarded(kSweepFailed, [&] {
        if (input.profile.IsNull()) refuse("the profile is missing");
        if (input.path.IsNull()) refuse("the path is missing");
        requireFinite(input.profile);
        requireFinite(input.path);
        const BRepAdaptor_Surface surface(input.profile);
        if (surface.GetType() != GeomAbs_Plane) refuse("the profile must be flat");
        if (!BRepCheck_Analyzer(input.profile, true, false, true).IsValid()) refuse("the profile is not a clean outline");
        int outlines = 0;
        for (TopExp_Explorer it(input.profile, TopAbs_WIRE); it.More(); it.Next()) ++outlines;
        if (outlines != 1) refuse("the profile must have one outline and no holes");

        // Only then is the volume the area times the length of the path. An offset
        // of 1e-5 mm on a bend of 1 mm already costs the whole volume tolerance.
        const std::vector<Span> spans = spansOf(input.path);
        const GProp_GProps area = areaOf(input.profile);
        if (!(area.Mass() > 0.0)) refuse("the profile has no area");
        if ((area.CentreOfMass().XYZ() - spans.front().from).Modulus() > kJoin) {
            refuse("the profile must be centred on the start of the path");
        }
        if (!surface.Plane().Axis().Direction().IsParallel(gp_Dir(spans.front().in), 1e-4)) {
            refuse("the profile must be square to the start of the path");
        }
        fitsPath(spans, reachOf(input.profile, area.CentreOfMass()));
    });
}

void checkSweepResult(const SweepInput& input, const TopoDS_Shape& result) {
    guarded(kSweepFailed, [&] {
        requireExactSolid(result);
        // Pappus: a centred profile makes area times length, also round a corner.
        // Good springs are up to 2e-6 off, because OCCT approximates them. A lost
        // 1 degree corner on a path of 100 mm is 7.6e-5 off. The limit lies between.
        constexpr double kVolumeTolerance = 1e-5;
        const std::vector<Span> spans = spansOf(input.path);
        const GProp_GProps area = areaOf(input.profile);
        const double expected = area.Mass() * lengthOf(spans);
        if (!(std::fabs(solidVolume(result) - expected) <= kVolumeTolerance * expected)) {
            refuse("the swept volume is wrong");
        }
        // The volume stays right when a sweep crosses itself. The path usually
        // proves that it does not, and only without that proof is the slow test
        // worth its time. A spring of round wire never needs it.
        if (!fitsPath(spans, reachOf(input.profile, area.CentreOfMass()))) requireNoSelfIntersection(result);
    });
}

TopoDS_Shape makeSweep(const SweepInput& input) {
    checkSweepInput(input);
    const TopoDS_Shape result = guarded(kSweepFailed, [&] {
        BRepOffsetAPI_MakePipeShell sweep(input.path);
        sweep.SetMode(false);  // no sudden twist where a curve meets a straight leg
        // Pointed corners. The default mode loses half the volume at 90 degrees.
        sweep.SetTransitionMode(BRepBuilderAPI_RightCorner);
        sweep.Add(BRepTools::OuterWire(input.profile), false, false);
        sweep.Build();
        if (!sweep.IsDone() || !sweep.MakeSolid()) refuse(kSweepFailed);
        return sweep.Shape();
    });
    checkSweepResult(input, result);
    return result;
}

// --- Loft --------------------------------------------------------------------

void checkLoftInput(const LoftInput& input) {
    guarded(kLoftFailed, [&] {
        // One section crashes OCCT or gives a solid without volume.
        if (input.sections.size() < 2) refuse("a loft needs at least two sections");
        std::vector<gp_Pln> planes;
        for (const TopoDS_Wire& section : input.sections) planes.push_back(planeOf(section));

        const gp_Dir up = planes.front().Axis().Direction();
        bool parallel = true;
        for (const gp_Pln& plane : planes) parallel = parallel && plane.Axis().Direction().IsParallel(up, 1e-6);
        int rising = 0, falling = 0;
        for (std::size_t i = 1; i < planes.size(); ++i) {
            const gp_Dir normal = planes[i - 1].Axis().Direction();
            const double step = (planes[i].Location().XYZ() - planes[i - 1].Location().XYZ()).Dot(normal.XYZ());
            if (planes[i].Axis().Direction().IsParallel(normal, 1e-6) && std::fabs(step) <= kJoin) {
                refuse("the sections lie in one plane");
            }
            // The normals of parallel sections may still point in opposite directions.
            ((normal.Dot(up) > 0.0 ? step : -step) > 0.0 ? rising : falling) += 1;
        }
        // Tilted sections have no simple order, so the result check judges them.
        if (parallel && rising > 0 && falling > 0) refuse("the sections are not in order");
    });
}

void checkLoftResult(const LoftInput& input, const TopoDS_Shape& result) {
    guarded(kLoftFailed, [&] {
        requireExactSolid(result);
        Bnd_Box box;
        for (const TopoDS_Wire& section : input.sections) BRepBndLib::AddOptimal(section, box, false, false);
        const gp_XYZ size = box.CornerMax().XYZ() - box.CornerMin().XYZ();
        // Straight sides stay within the box around the sections. Smooth sides may
        // bulge out of it: 1.07 times its volume in our trials. Four times leaves
        // room for twice the width both ways and still stops a runaway surface.
        const double most = size.X() * size.Y() * size.Z() * (input.ruled ? 1.0 + 1e-6 : 4.0);
        const double volume = solidVolume(result);
        if (!(volume > 0.0 && volume <= most)) refuse("the loft volume is wrong");
        // Always: a body that folds back through itself can have a likely volume,
        // and a loft has few faces, so the test is quick.
        requireNoSelfIntersection(result);
    });
}

TopoDS_Shape makeLoft(const LoftInput& input) {
    checkLoftInput(input);
    const TopoDS_Shape result = guarded(kLoftFailed, [&] {
        constexpr bool kSolid = true;
        BRepOffsetAPI_ThruSections loft(kSolid, input.ruled);
        loft.SetMutableInput(false);
        for (const TopoDS_Wire& section : input.sections) loft.AddWire(section);
        loft.Build();
        if (!loft.IsDone()) refuse(kLoftFailed);
        return loft.Shape();
    });
    checkLoftResult(input, result);
    return result;
}

}  // namespace atlas
