# Imported solids are stored as OCCT binary B-Rep

A part that starts from a STEP file keeps the translated solid as [OCCT binary B-Rep](../../src/import.hpp), not the STEP file itself. Translating the file again on every rebuild could change the solid or renumber its faces when OCCT changes, which would move the sketches placed on them. The cost is data that only OCCT can read, and the original file is not kept.
