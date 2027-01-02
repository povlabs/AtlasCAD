# Candidate Licensing Register

Phase 1 local proof for a native, offline iPadOS CAD app. This engineering review leaves legal conclusions to qualified counsel.

The portable proof uses Open CASCADE Technology (OCCT) under LGPL 2.1 with the Open CASCADE exception. No AtlasCAD project license has been selected. This register authorizes no paid services and no distribution.

## Proof inventory

- Upstream [commit 83f9abe](https://github.com/Open-Cascade-SAS/OCCT/commit/83f9abe9477af36e4ca218e1468068aed052779f), unmodified. Codeload tar.gz SHA-256 `bfa7135a86b3c88db174637e5aa5eda72a32a21951b14ae82c79df6d7ffd4d8b`. [Build script](../tools/build-occt.ps1) records origin, flags and digest. Source, license texts and generated binaries stay in the local build cache.
- MSVC shared build. The generated OCCT configuration resolves 26 toolkits from seven requested targets. They are TKPrim, TKBRep, TKernel, TKMath, TKG2d, TKGeomBase, TKG3d, TKTopAlgo, TKGeomAlgo, TKBO, TKBool, TKFillet, TKOffset, TKShHealing, TKMesh, TKDESTEP, TKDE, TKXSBase, TKCAF, TKCDF, TKLCAF, TKXCAF, TKService, TKV3d, TKVCAF and TKHLR.
- Windows SDK and Microsoft C++ runtimes are host dependencies. No FreeType, TBB, FreeImage, FFmpeg or Tcl package is needed in this configuration. No Swift wrapper is linked. Inspect bundled source notices and runtime redistribution rights before any packaging.

- Since release 0.1, PlaneGCS from FreeCAD 26.3, commit `bdfd04f951df2520c80ef7229a83e37b1d89d4a2`, unmodified, LGPL-2.1-or-later, compiled into the core and the app. Files and license text are in [third_party](../third_party/README.md). Boost is not used; small headers written for AtlasCAD replace what PlaneGCS includes from it.
- Eigen 3.4.0 headers, MPL-2.0, archive SHA-256 `8586084f71f9bde545ee7fa6d00288b264a2b7ac3607b974e54d13e7162c1c72`, fetched by [the build](../cmake/solver.cmake).
- Two STEP files for the import tests, not part of the app: one from NIST, in the public domain, and one under the MIT License, Copyright (c) 2025 Tolga Ozuygur. Origins, checksums and the license text are in [tests/step-files](../tests/step-files/README.md).

## Candidates

For components that could replace our own work in coming releases, see the [component research](research/components.md). It adopts nothing.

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
