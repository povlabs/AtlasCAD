# AtlasCAD

Mechanical part design on the iPad, offline and in millimetres. These words come from the product invariants and from D0, D1 and D7 in the [decision log](../../docs/DECISIONS.md).

## Language

**B-Rep**:
The exact boundary representation of a solid, including its curves, surfaces and topology. It is the authoritative geometry.

**Mesh**:
Triangles derived from a **B-Rep** for display or interchange. It is never the source of the geometry.

**Document**:
The description of a part in terms of **Features**, **Sketches** and dimensions. The part is rebuilt from it.

**Sketch**:
A 2D drawing with dimensions, placed on a plane or on a planar face of the part.

**Feature**:
One step in a **Document** that shapes the part, such as extruding or cutting a **Sketch**.

**Face reference**:
The identity of a face by its originating **Feature** and its role as a start cap, end cap or side. A side also identifies the **Sketch** edge that produced it.
_Avoid_: Face number
