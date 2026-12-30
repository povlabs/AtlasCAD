#include "fixture.hpp"

#include <BRepAdaptor_Surface.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepBndLib.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepCheck_Shell.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <BRepGProp.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRep_Tool.hxx>
#include <Bnd_Box.hxx>
#include <GProp_GProps.hxx>
#include <NCollection_IndexedDataMap.hxx>
#include <NCollection_IndexedMap.hxx>
#include <NCollection_List.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TopTools_ShapeMapHasher.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Iterator.hxx>
#include <TopoDS_Shell.hxx>
#include <TopoDS_Solid.hxx>
#include <gp_Ax2.hxx>
#include <gp_Cylinder.hxx>
#include <gp_Lin.hxx>

#include <algorithm>
#include <cmath>
#include <iomanip>
#include <locale>
#include <sstream>
#include <stdexcept>
#include <vector>

namespace atlas {
namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kWidth = 40.0;
constexpr double kDepth = 30.0;
constexpr double kHeight = 20.0;
constexpr double kAxisX = 20.0;
constexpr double kAxisY = 15.0;
constexpr double kRadius = 5.0;
constexpr double kLengthTolerance = 1e-4;
constexpr double kClassifyTolerance = 1e-5;
constexpr double kRelativeTolerance = 1e-6;
constexpr double kIntegrationEps = 1e-9;

using ShapeMap = NCollection_IndexedMap<TopoDS_Shape, TopTools_ShapeMapHasher>;

void require(bool condition, const char* message)
{
  if (!condition)
    throw std::runtime_error(message);
}

bool isBoundaryOrientation(const TopoDS_Shape& shape)
{
  return shape.Orientation() == TopAbs_FORWARD || shape.Orientation() == TopAbs_REVERSED;
}

// Collects the solids of a shape that may only consist of compounds and solids.
// Anything else at this level is free geometry. Occurrences are counted, so the
// same solid listed twice is two solids.
void collectSolids(const TopoDS_Shape& shape, std::vector<TopoDS_Solid>& solids)
{
  require(!shape.IsNull(), "shape contains a null shape");
  if (shape.ShapeType() == TopAbs_SOLID)
  {
    solids.push_back(TopoDS::Solid(shape));
    return;
  }
  require(shape.ShapeType() == TopAbs_COMPOUND, "shape contains free geometry outside the solid");
  for (TopoDS_Iterator child(shape); child.More(); child.Next())
    collectSolids(child.Value(), solids);
}

// Every face may only hold boundary wires made of boundary edges.
void requireCleanFace(const TopoDS_Shape& face)
{
  require(face.ShapeType() == TopAbs_FACE && isBoundaryOrientation(face),
          "shell contains something other than a boundary face");
  for (TopoDS_Iterator wire(face); wire.More(); wire.Next())
  {
    require(wire.Value().ShapeType() == TopAbs_WIRE && isBoundaryOrientation(wire.Value()),
            "face contains free geometry");
    for (TopoDS_Iterator edge(wire.Value()); edge.More(); edge.Next())
      require(edge.Value().ShapeType() == TopAbs_EDGE && isBoundaryOrientation(edge.Value()),
              "wire contains free geometry");
  }
}

// Each non-degenerate edge must be used exactly once in each direction.
void requireClosedShell(const TopoDS_Shell& shell)
{
  struct Uses
  {
    int forward = 0;
    int reversed = 0;
  };
  NCollection_IndexedDataMap<TopoDS_Shape, Uses, TopTools_ShapeMapHasher> edges;

  for (TopoDS_Iterator face(shell); face.More(); face.Next())
  {
    requireCleanFace(face.Value());
    for (TopExp_Explorer it(face.Value(), TopAbs_EDGE); it.More(); it.Next())
    {
      if (BRep_Tool::Degenerated(TopoDS::Edge(it.Current())))
        continue;
      int index = edges.FindIndex(it.Current());
      if (index == 0)
        index = edges.Add(it.Current(), Uses{});
      Uses& uses = edges.ChangeFromIndex(index);
      if (it.Current().Orientation() == TopAbs_FORWARD)
        ++uses.forward;
      else
        ++uses.reversed;
    }
  }

  require(!edges.IsEmpty(), "shell has no edges");
  for (int i = 1; i <= edges.Extent(); ++i)
    require(edges.FindFromIndex(i).forward == 1 && edges.FindFromIndex(i).reversed == 1,
            "shell is open, non-manifold or inconsistently oriented");

  BRepCheck_Shell check(shell);
  require(check.Closed() == BRepCheck_NoError, "shell fails the closure check");
  require(check.Orientation() == BRepCheck_NoError, "shell fails the orientation check");
}

// Exactly one valid solid bounded by closed shells, and nothing else.
TopoDS_Solid requireSingleSolid(const TopoDS_Shape& shape, bool allowVoids = false)
{
  require(!shape.IsNull(), "shape is null");
  std::vector<TopoDS_Solid> solids;
  collectSolids(shape, solids);
  require(solids.size() == 1, "shape must contain exactly one solid");

  int shells = 0;
  for (TopoDS_Iterator child(solids.front()); child.More(); child.Next())
  {
    require(child.Value().ShapeType() == TopAbs_SHELL && isBoundaryOrientation(child.Value()),
            "solid contains free geometry");
    requireClosedShell(TopoDS::Shell(child.Value()));
    ++shells;
  }
  require(shells == 1 || (allowVoids && shells > 1), "solid must have exactly one shell");

  const BRepCheck_Analyzer analyzer(shape, true, false, true);
  require(analyzer.IsValid(), "shape fails B-Rep validity analysis");
  return solids.front();
}

double volumeOf(const TopoDS_Shape& shape)
{
  GProp_GProps properties;
  const double error =
    BRepGProp::VolumeProperties(shape, properties, kIntegrationEps, true);
  require(error >= 0.0 && std::isfinite(properties.Mass()), "volume integration failed");
  return properties.Mass();
}

// Signature plus every sub-shape tolerance: enough to notice a Boolean that
// splits, adds to or loosens its input.
std::string inputState(const TopoDS_Shape& shape)
{
  std::ostringstream state;
  state.imbue(std::locale::classic());
  state << signature(shape) << std::setprecision(17);

  ShapeMap map;
  TopExp::MapShapes(shape, map);
  for (int i = 1; i <= map.Extent(); ++i)
  {
    const TopoDS_Shape& item = map(i);
    if (item.ShapeType() == TopAbs_FACE)
      state << ' ' << BRep_Tool::Tolerance(TopoDS::Face(item));
    else if (item.ShapeType() == TopAbs_EDGE)
      state << ' ' << BRep_Tool::Tolerance(TopoDS::Edge(item));
    else if (item.ShapeType() == TopAbs_VERTEX)
    {
      const gp_Pnt point = BRep_Tool::Pnt(TopoDS::Vertex(item));
      state << ' ' << BRep_Tool::Tolerance(TopoDS::Vertex(item)) << ' ' << point.X() << ' '
            << point.Y() << ' ' << point.Z();
    }
  }
  return state.str();
}

void requireBore(const TopoDS_Solid& solid)
{
  const gp_Pnt bottom(kAxisX, kAxisY, 0.0);
  const gp_Pnt top(kAxisX, kAxisY, kHeight);
  double cylinderArea = 0.0;

  ShapeMap faces;
  TopExp::MapShapes(solid, TopAbs_FACE, faces);
  for (int i = 1; i <= faces.Extent(); ++i)
  {
    const TopoDS_Face face = TopoDS::Face(faces(i));
    const BRepAdaptor_Surface surface(face);
    if (surface.GetType() == GeomAbs_Plane)
      continue;
    require(surface.GetType() == GeomAbs_Cylinder, "unexpected non-analytic or curved surface");

    const gp_Cylinder cylinder = surface.Cylinder();
    require(std::abs(cylinder.Radius() - kRadius) <= kLengthTolerance, "bore radius is wrong");
    const gp_Lin axis(cylinder.Axis());
    require(axis.Distance(bottom) <= kLengthTolerance && axis.Distance(top) <= kLengthTolerance,
            "bore axis is not the Z axis at (20, 15)");

    // A bore wall has material outside it, so its face normal points inwards.
    gp_Pnt point;
    gp_Vec du;
    gp_Vec dv;
    surface.D1(0.5 * (surface.FirstUParameter() + surface.LastUParameter()),
               0.5 * (surface.FirstVParameter() + surface.LastVParameter()),
               point,
               du,
               dv);
    gp_Vec normal = du.Crossed(dv);
    if (face.Orientation() == TopAbs_REVERSED)
      normal.Reverse();
    const gp_Vec radial(point.X() - kAxisX, point.Y() - kAxisY, 0.0);
    require(normal.Dot(radial) < 0.0, "cylindrical face is not the wall of a bore");

    GProp_GProps properties;
    BRepGProp::SurfaceProperties(face, properties, kIntegrationEps);
    cylinderArea += properties.Mass();
  }

  const double expected = 2.0 * kPi * kRadius * kHeight;
  require(std::abs(cylinderArea - expected) <= kRelativeTolerance * expected,
          "bore wall does not cover the full through-hole");
}

void requireExtents(const TopoDS_Shape& shape)
{
  Bnd_Box bounds;
  BRepBndLib::AddOptimal(shape, bounds, false, false);
  require(!bounds.IsVoid() && !bounds.IsOpen(), "bounds are void or unbounded");
  bounds.SetGap(0.0);

  double actual[6];
  bounds.Get(actual[0], actual[1], actual[2], actual[3], actual[4], actual[5]);
  const double expected[6] = {0.0, 0.0, 0.0, kWidth, kDepth, kHeight};
  for (int i = 0; i < 6; ++i)
    require(std::abs(actual[i] - expected[i]) <= kLengthTolerance, "extents are wrong");
}

void requirePoints(const TopoDS_Solid& solid)
{
  struct Sample
  {
    double x, y, z;
    TopAbs_State state;
  };
  const Sample samples[] = {{5.0, 5.0, 10.0, TopAbs_IN},
                            {26.0, 15.0, 10.0, TopAbs_IN},
                            {20.0, 15.0, 10.0, TopAbs_OUT},
                            {22.0, 15.0, 10.0, TopAbs_OUT},
                            {45.0, 15.0, 10.0, TopAbs_OUT},
                            {25.0, 15.0, 10.0, TopAbs_ON},
                            {0.0, 15.0, 10.0, TopAbs_ON}};

  BRepClass3d_SolidClassifier classifier(solid);
  for (const Sample& sample : samples)
  {
    classifier.Perform(gp_Pnt(sample.x, sample.y, sample.z), kClassifyTolerance);
    if (classifier.State() != sample.state)
    {
      std::ostringstream message;
      message << "point (" << sample.x << ", " << sample.y << ", " << sample.z
              << ") is classified wrongly";
      throw std::runtime_error(message.str());
    }
  }
}

} // namespace

TopoDS_Shape makeFixture(double radius)
{
  const double clearance = std::min(kAxisX, kAxisY);
  if (!std::isfinite(radius) || radius <= kLengthTolerance
      || radius >= clearance - kLengthTolerance)
    throw std::invalid_argument("bore radius must be finite and strictly within the box");

  BRepPrimAPI_MakeBox boxBuilder(kWidth, kDepth, kHeight);
  const TopoDS_Shape box = boxBuilder.Shape();
  const gp_Ax2 toolAxis(gp_Pnt(kAxisX, kAxisY, -1.0), gp_Dir(0.0, 0.0, 1.0));
  BRepPrimAPI_MakeCylinder cylinderBuilder(toolAxis, radius, kHeight + 2.0);
  const TopoDS_Shape tool = cylinderBuilder.Shape();
  const std::string boxBefore = inputState(box);

  NCollection_List<TopoDS_Shape> arguments;
  arguments.Append(box);
  NCollection_List<TopoDS_Shape> tools;
  tools.Append(tool);

  BRepAlgoAPI_Cut cut;
  cut.SetArguments(arguments);
  cut.SetTools(tools);
  cut.SetNonDestructive(true);
  cut.SetRunParallel(false);
  cut.Build();
  require(cut.IsDone() && !cut.HasErrors(), "Boolean cut failed");
  require(!cut.HasWarnings(), "Boolean cut reported warnings");

  const TopoDS_Shape result = cut.Shape();
  requireSingleSolid(result);

  require(inputState(box) == boxBefore && BRepCheck_Analyzer(box, true, false, true).IsValid(),
          "Boolean cut altered the input box");
  return result;
}

void validateSolid(const TopoDS_Shape& shape)
{
  requireSingleSolid(shape, true);
}

double solidVolume(const TopoDS_Shape& shape)
{
  return volumeOf(shape);
}

void validateFixture(const TopoDS_Shape& shape)
{
  const TopoDS_Solid solid = requireSingleSolid(shape);
  requireBore(solid);
  requireExtents(shape);

  // Signed volume: an inside-out solid is negative and fails.
  const double expected = kWidth * kDepth * kHeight - kPi * kRadius * kRadius * kHeight;
  require(std::abs(volumeOf(solid) - expected) <= kRelativeTolerance * expected,
          "volume is wrong");

  requirePoints(solid);
}

std::string signature(const TopoDS_Shape& shape)
{
  if (shape.IsNull())
    throw std::invalid_argument("cannot describe a null shape");

  const auto count = [&shape](TopAbs_ShapeEnum type) {
    ShapeMap map;
    TopExp::MapShapes(shape, type, map);
    return map.Extent();
  };

  int planes = 0;
  int cylinders = 0;
  int others = 0;
  ShapeMap faces;
  TopExp::MapShapes(shape, TopAbs_FACE, faces);
  for (int i = 1; i <= faces.Extent(); ++i)
  {
    const BRepAdaptor_Surface surface(TopoDS::Face(faces(i)));
    if (surface.GetType() == GeomAbs_Plane)
      ++planes;
    else if (surface.GetType() == GeomAbs_Cylinder)
      ++cylinders;
    else
      ++others;
  }

  std::ostringstream out;
  out.imbue(std::locale::classic());
  out << "solids=" << count(TopAbs_SOLID) << " shells=" << count(TopAbs_SHELL)
      << " faces=" << faces.Extent() << " wires=" << count(TopAbs_WIRE)
      << " edges=" << count(TopAbs_EDGE) << " vertices=" << count(TopAbs_VERTEX)
      << " planes=" << planes << " cylinders=" << cylinders << " other=" << others
      << " volume=" << std::fixed << std::setprecision(6) << volumeOf(shape);
  return out.str();
}

} // namespace atlas
