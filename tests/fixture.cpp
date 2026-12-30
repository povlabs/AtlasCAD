#include "../src/fixture.hpp"

#include <BRepAlgoAPI_Cut.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRep_Builder.hxx>
#include <TopExp_Explorer.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Face.hxx>
#include <TopoDS_Shell.hxx>
#include <TopoDS_Solid.hxx>
#include <gp_Ax2.hxx>
#include <gp_Trsf.hxx>

#include <cstdlib>
#include <exception>
#include <functional>
#include <iostream>
#include <limits>
#include <stdexcept>
#include <string>

namespace {

int failures = 0;

void expectPass(const char* name, const std::function<void()>& action)
{
  try
  {
    action();
    std::cout << "PASS " << name << '\n';
  }
  catch (const std::exception& error)
  {
    ++failures;
    std::cout << "FAIL " << name << ": " << error.what() << '\n';
  }
}

// Passes only for the expected exception type, so a stray OCCT failure does not
// count as a rejection.
template <class Expected>
void expectThrow(const char* name, const std::function<void()>& action)
{
  try
  {
    action();
    ++failures;
    std::cout << "FAIL " << name << ": nothing was thrown\n";
  }
  catch (const Expected& error)
  {
    std::cout << "PASS " << name << " (" << error.what() << ")\n";
  }
  catch (const std::exception& error)
  {
    ++failures;
    std::cout << "FAIL " << name << ": unexpected exception: " << error.what() << '\n';
  }
}

void expectRejected(const char* name, const TopoDS_Shape& shape)
{
  expectThrow<std::runtime_error>(name, [&shape] { atlas::validateFixture(shape); });
}

TopoDS_Compound compoundOf(const TopoDS_Shape& first, const TopoDS_Shape& second)
{
  BRep_Builder builder;
  TopoDS_Compound compound;
  builder.MakeCompound(compound);
  builder.Add(compound, first);
  builder.Add(compound, second);
  return compound;
}

TopoDS_Shape firstOf(const TopoDS_Shape& shape, TopAbs_ShapeEnum type)
{
  TopExp_Explorer it(shape, type);
  if (!it.More())
    throw std::logic_error("test setup: sub-shape not found");
  return it.Current();
}

TopoDS_Shape drilled(double x, double zBase, double height)
{
  const TopoDS_Shape box = BRepPrimAPI_MakeBox(40.0, 30.0, 20.0).Shape();
  const gp_Ax2 axis(gp_Pnt(x, 15.0, zBase), gp_Dir(0.0, 0.0, 1.0));
  const TopoDS_Shape tool = BRepPrimAPI_MakeCylinder(axis, 5.0, height).Shape();
  return BRepAlgoAPI_Cut(box, tool).Shape();
}

void run()
{
  const TopoDS_Shape fixture = atlas::makeFixture();
  expectPass("exact fixture validates", [&] { atlas::validateFixture(fixture); });
  std::cout << atlas::signature(fixture) << '\n';

  expectPass("rebuild has the same signature", [&] {
    if (atlas::signature(atlas::makeFixture()) != atlas::signature(fixture))
      throw std::runtime_error("signatures differ");
  });

  const double invalid[] = {0.0,
                            -5.0,
                            15.0,
                            20.0,
                            std::numeric_limits<double>::infinity(),
                            std::numeric_limits<double>::quiet_NaN()};
  for (const double radius : invalid)
  {
    const std::string name = "invalid radius " + std::to_string(radius);
    expectThrow<std::invalid_argument>(name.c_str(), [radius] { atlas::makeFixture(radius); });
  }

  const double other[] = {4.0, 5.001, 12.0};
  for (const double radius : other)
  {
    const std::string name = "valid bore of radius " + std::to_string(radius) + " is rejected";
    TopoDS_Shape shape;
    expectPass("valid variation builds", [&] { shape = atlas::makeFixture(radius); });
    expectRejected(name.c_str(), shape);
    expectPass("variation has a different signature", [&] {
      if (atlas::signature(shape) == atlas::signature(fixture))
        throw std::runtime_error("signatures match");
    });
  }

  const TopoDS_Shape face = firstOf(atlas::makeFixture(), TopAbs_FACE);
  expectRejected("null shape", TopoDS_Shape());
  expectRejected("extra free face", compoundOf(fixture, face));
  expectRejected("extra free shell", compoundOf(fixture, firstOf(atlas::makeFixture(), TopAbs_SHELL)));
  expectRejected("second solid", compoundOf(fixture, atlas::makeFixture()));
  expectRejected("same solid twice", compoundOf(fixture, fixture));
  expectRejected("shell without a solid", firstOf(fixture, TopAbs_SHELL));
  expectRejected("uncut box", BRepPrimAPI_MakeBox(40.0, 30.0, 20.0).Shape());

  {
    TopoDS_Shape solid = firstOf(atlas::makeFixture(), TopAbs_SOLID);
    solid.Free(true);
    // OCCT allows a solid to hold loose edges, but not loose faces.
    BRep_Builder().Add(solid, firstOf(face, TopAbs_EDGE));
    expectRejected("free edge inside the solid", solid);
  }
  {
    TopoDS_Shape shell = firstOf(atlas::makeFixture(), TopAbs_SHELL);
    shell.Free(true);
    BRep_Builder().Add(shell, face);
    TopoDS_Solid solid;
    BRep_Builder().MakeSolid(solid);
    BRep_Builder().Add(solid, shell);
    expectRejected("extra face in the shell", solid);
  }
  {
    BRep_Builder builder;
    TopoDS_Shell shell;
    builder.MakeShell(shell);
    TopExp_Explorer it(fixture, TopAbs_FACE);
    for (it.Next(); it.More(); it.Next())
      builder.Add(shell, it.Current());
    TopoDS_Solid solid;
    builder.MakeSolid(solid);
    builder.Add(solid, shell);
    expectRejected("solid with a missing face", solid);
  }

  expectRejected("inside-out solid", firstOf(fixture, TopAbs_SOLID).Reversed());
  expectRejected("blind bore", drilled(20.0, -1.0, 11.0));
  expectRejected("off-centre bore", drilled(20.001, -1.0, 22.0));

  gp_Trsf translation;
  translation.SetTranslation(gp_Vec(0.001, 0.0, 0.0));
  expectRejected("translated fixture", BRepBuilderAPI_Transform(fixture, translation, true).Shape());

  expectThrow<std::invalid_argument>("signature of a null shape",
                                     [] { atlas::signature(TopoDS_Shape()); });

  expectPass("fixture still validates after the negative cases",
             [&] { atlas::validateFixture(fixture); });
}

} // namespace

int main()
{
  // Standard_Failure derives from std::exception in the pinned OCCT.
  try
  {
    run();
  }
  catch (const std::exception& error)
  {
    std::cerr << "FATAL " << error.what() << '\n';
    return EXIT_FAILURE;
  }
  catch (...)
  {
    std::cerr << "FATAL unknown exception\n";
    return EXIT_FAILURE;
  }

  std::cout << (failures == 0 ? "OK" : "FAILED") << ": " << failures << " failure(s)\n";
  return failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
