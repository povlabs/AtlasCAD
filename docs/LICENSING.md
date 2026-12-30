# Candidate Licensing Register

Phase 0 planning for a native, offline iPadOS CAD app. This engineering review leaves legal conclusions to qualified counsel.

No dependency has been adopted and no AtlasCAD project license has been selected. This register authorizes no paid services and no distribution.

## Candidates

| Candidate and tag | Reported license and primary sources | Due diligence |
| --- | --- | --- |
| Open CASCADE Technology V8_0_2 | [LGPL 2.1](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/LICENSE_LGPL_21.txt), with an [OCCT exception](https://github.com/Open-Cascade-SAS/OCCT/blob/V8_0_2/OCCT_LGPL_EXCEPTION.txt) | Review section 6. The exception covers material from header files and requires prominent notice. It is not blanket permission to link statically. |
| OCCTSwift v4.1.1 | [LGPL 2.1](https://github.com/SecondMouseAU/OCCTSwift/blob/v4.1.1/LICENSE). [Package.swift](https://github.com/SecondMouseAU/OCCTSwift/blob/v4.1.1/Package.swift) uses a patched kernel, 8.0.2-c3 | Audit wrapper source and kernel build separately. Confirm patches, corresponding source and build steps. The upstream OCCT tag alone does not describe this build. |
| FreeCAD planegcs 26.3 | [GCS.cpp](https://github.com/FreeCAD/FreeCAD/blob/26.3/src/Mod/Sketcher/App/planegcs/GCS.cpp) states LGPL 2.1 or later | Audit every extracted file, plus Eigen and Boost, including their versions and notices. |
| SolveSpace libslvs v3.3 | [README](https://github.com/solvespace/solvespace/blob/v3.3/README.md) states GPL version 3 or later | Assess GPL obligations before adoption. Make no assumption that they fit a future AtlasCAD distribution license. |

## Local proof and distribution

A private local proof and distribution are separate decisions. A proof does not establish that a dependency can be shipped. TestFlight, App Store, ad hoc, enterprise and binary or source sharing each need review and Product Owner approval first.

## Checklist before adoption

- [ ] Record the exact tag, commit, origin and artifact checksums.
- [ ] Inventory licenses and copyright headers, including transitive and bundled code.
- [ ] Separate upstream code, wrappers, patches and prebuilt binaries.
- [ ] Confirm that binaries can be rebuilt from the matching source.
- [ ] Record the linking method and any local modifications.
- [ ] Obtain Product Owner approval and record it in `docs/DECISIONS.md`.

## Checklist before distribution

- [ ] Include required license texts, copyright notices and prominent library notices in the app and supporting documentation.
- [ ] Provide library source and modifications in the form each license requires.
- [ ] For LGPL code, demonstrate relinking with a modified library, or a suitable shared library mechanism. Check the materials and instructions a recipient needs.
- [ ] Review whether app terms allow the modification and reverse engineering that LGPL section 6 describes.
- [ ] Test how iPadOS code signing and provisioning affect a recipient's ability to install a modified build. A dynamic framework alone may not be enough.
- [ ] Review current Apple developer and store terms against every included license.
- [ ] Obtain qualified legal review of unresolved questions.
