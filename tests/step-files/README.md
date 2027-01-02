# STEP files from other CAD programs

Real exports for the import tests in [tests/import.cpp](../import.cpp). The files are unmodified, and `.gitattributes` keeps Git from changing their line endings. Both hold one solid, and each header names the program that wrote it.

| | `827-9999-905.stp` | `innerBearingLimiter.STEP` |
| --- | --- | --- |
| Program | Siemens NX 8.5 | SolidWorks 2025 |
| Unit in the file | inch | millimetre |
| Origin | [NIST D2MI models](https://www.nist.gov/document/nist-d2mi-modelszip) | [tolgaozuygur/holographic-display](https://github.com/tolgaozuygur/holographic-display), commit `b2fe82c0202b0bf31a2ad12e945635305152c1cc`, path `3d/innerBearingLimiter.STEP` |
| License | Public domain under 17 U.S.C. 105, according to the README in NIST's archive | MIT, Copyright (c) 2025 Tolga Ozuygur, see [the license text](innerBearingLimiter-LICENSE.txt) |
| Size | 12,723 bytes | 63,032 bytes |
| SHA-256 | `a0619330351df8a333376a3b69838c0fe02ee41307e924d36b77c26ec1f71254` | `8e7e7412a9181c9f6c12418b33b7c075524f0544cec0bcd09987977ca48aee6d` |

We thank the National Institute of Standards and Technology (NIST) for the first file. Its use here does not mean that NIST endorses AtlasCAD.

The NX file holds the line `SECURITY_CLASSIFICATION_LEVEL('confidential')`. That is the exporter's default text, and the names around it are blank. NIST publishes the file.

## Expected sizes and volumes

Worked out from the radii and heights written in the files, without OCCT or the importer.

### 827-9999-905.stp

A body of revolution about Z with 9 faces. Dimensions in inches, as in the file:

| Part of the volume | Dimensions | Volume in in³ |
| --- | --- | --- |
| Outer cylinder | radius 0.1095, z from -0.91 to 0 | π · 0.1095² · 0.91 = 0.0342783180 |
| Neck | radius 0.08275, z from 0.005 to 0.085 | π · 0.08275² · 0.08 = 0.0017209802 |
| Fillet under the neck | z from 0 to f, with f = 0.005 and R = 0.08775, radius R − √(f² − (f − z)²) | π · (R²f − πRf²/2 + 2f³/3) = 0.0001103884 |
| Lower bore, removed | radius 0.0805, z from -0.91 to -0.075 | π · 0.0805² · 0.835 = 0.0169991853 |
| Cone, removed | radius 0.0805 to 0.07025, height h = 0.0061588213 | π · h/3 · (0.0805² + 0.0805 · 0.07025 + 0.07025²) = 0.0001100958 |
| Upper bore, removed | radius 0.07025, z from -0.0688411787 to 0.085 | π · 0.07025² · 0.1538411787 = 0.0023851469 |

- **Volume.** 0.0166152585 in³ · 25.4³ = **272.2753042 mm³**
- **Extents.** 2 · 0.1095 in = 5.5626 mm in X and Y. From -0.91 to 0.085 in = 25.273 mm in Z.

### innerBearingLimiter.STEP

A stepped disc along Y with 25 faces. Dimensions in millimetres:

- outer radius 42.5 for y from 0.6 to 4.6, and 40 for y from 0 to 0.6
- bore of radius 22.5 through the full height of 4.6
- 8 holes of radius 1.2 through the full height, with their centres 35 from the axis

**Volume.** π · (42.5² · 4 + 40² · 0.6 − 22.5² · 4.6 − 8 · 1.2² · 4.6) = **18231.4726997 mm³**

**Extents.** 85 x 4.6 x 85 mm.
