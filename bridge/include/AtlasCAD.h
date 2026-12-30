#ifndef ATLASCAD_H
#define ATLASCAD_H

/*
 * AtlasCAD guarded C interface (Phase 2 proof).
 *
 * The only boundary between applications and the C++ geometry core. Pure C99,
 * importable by Swift. No C++ or OCCT type or exception crosses it.
 *
 * Model
 *   An atlas_model is an immutable snapshot that owns the exact B-Rep solid and
 *   the display mesh derived from it. There is no edit call: a new state is a
 *   new model, so a failed call never affects a model you already hold.
 *   Lengths are millimetres.
 *
 * Failure
 *   Calls return ATLAS_OK or an ATLAS_ERROR_* code. On failure no output is
 *   written except the optional error message.
 *
 * Memory
 *   Data is copied into caller buffers. The library never keeps a caller
 *   pointer and never returns a pointer into a model. Capacities are always
 *   element counts, not bytes, except for char buffers.
 *
 * Threads
 *   Calls may come from any thread. Create, open and export run one at a time
 *   behind an internal lock and can be slow: keep them off the main thread.
 *   The caller must ensure that no other call is using a model when it is
 *   destroyed.
 */

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Changes whenever this interface changes incompatibly. */
#define ATLAS_ABI_VERSION 1

typedef int32_t atlas_status;

#define ATLAS_OK 0
#define ATLAS_ERROR_INVALID_ARGUMENT 1 /* null, empty path or malformed UTF-8 */
#define ATLAS_ERROR_BUFFER_TOO_SMALL 2 /* the buffer was left untouched */
#define ATLAS_ERROR_PATH_EXISTS 3      /* export never replaces a file */
#define ATLAS_ERROR_STEP_WRITE 4       /* file not written or failed read-back */
#define ATLAS_ERROR_STEP_READ 5        /* missing, malformed or unsupported file */
#define ATLAS_ERROR_GEOMETRY 6         /* modelling, exact check or meshing failed */
#define ATLAS_ERROR_OUT_OF_MEMORY 7
#define ATLAS_ERROR_INTERNAL 8         /* unexpected failure, contained */

/* Capacity that holds any message without needless truncation. */
#define ATLAS_ERROR_MESSAGE_CAPACITY 512

typedef struct atlas_model atlas_model;

typedef struct atlas_model_info {
    double volume_mm3;       /* measured on the exact solid, not the mesh */
    uint64_t revision;       /* unique per model in this process, never 0 */
    uint32_t face_count;     /* exact faces; face IDs run 1..face_count */
    uint32_t vertex_count;   /* mesh vertices, never shared between faces */
    uint32_t triangle_count;
    uint32_t reserved;       /* 0 */
} atlas_model_info;

/* ABI version of the linked library; compare with ATLAS_ABI_VERSION. */
uint32_t atlas_abi_version(void);

/*
 * The three calls below take an optional error buffer. If error_message is not
 * NULL and error_capacity is not 0, it always receives a NUL-terminated ASCII
 * diagnostic, truncated to fit, or an empty string on success. It is meant for
 * logs; branch on the status instead. It must not overlap other arguments.
 *
 * Paths are NUL-terminated UTF-8.
 */

/*
 * Builds the 40 x 30 x 20 mm box with a centred 10 mm diameter through-hole
 * along Z, runs every exact check and meshes it.
 *
 * On success *out_model receives a new model, to be released with
 * atlas_model_destroy. Its previous value is overwritten, not destroyed. On
 * failure *out_model is unchanged.
 */
atlas_status atlas_model_create_drilled_box(atlas_model **out_model,
                                            char *error_message,
                                            uint64_t error_capacity);

/*
 * Reads a STEP file of that same drilled box, repeats every exact check and
 * meshes it again. Other shapes are rejected with ATLAS_ERROR_GEOMETRY; this is
 * not a general importer. *out_model behaves as above.
 */
atlas_status atlas_model_open_step(const char *path,
                                   atlas_model **out_model,
                                   char *error_message,
                                   uint64_t error_capacity);

/*
 * Writes the exact solid to a new STEP file, then reads it back and repeats
 * every exact check. The path must not exist; the parent directory must. A file
 * that fails is removed.
 *
 * Use a staging path that no one else writes to and move the file to its final
 * place after ATLAS_OK. This call does not itself publish atomically.
 */
atlas_status atlas_model_export_step(const atlas_model *model,
                                     const char *path,
                                     char *error_message,
                                     uint64_t error_capacity);

/* Releases a model. NULL is ignored. Copied data stays valid. */
void atlas_model_destroy(atlas_model *model);

atlas_status atlas_model_get_info(const atlas_model *model,
                                  atlas_model_info *out_info);

/*
 * Mesh copies. Each needs at least the stated number of elements and writes
 * exactly that many. A larger capacity is fine.
 */

/* 3 * vertex_count doubles: x, y, z in millimetres. */
atlas_status atlas_model_copy_positions(const atlas_model *model,
                                        double *out_xyz,
                                        uint64_t capacity);

/* 3 * vertex_count floats: unit normals pointing out of the material. */
atlas_status atlas_model_copy_normals(const atlas_model *model,
                                      float *out_xyz,
                                      uint64_t capacity);

/*
 * 3 * triangle_count zero-based indices into the whole vertex array, counter-
 * clockwise seen from outside the material. Triangles are grouped by face.
 */
atlas_status atlas_model_copy_indices(const atlas_model *model,
                                      uint32_t *out_indices,
                                      uint64_t capacity);

/*
 * triangle_count face IDs, one per triangle in index order. IDs are one-based,
 * so 0 can mean "nothing hit". An ID is only meaningful together with this
 * model's revision and must not be stored in documents.
 */
atlas_status atlas_model_copy_face_ids(const atlas_model *model,
                                       uint32_t *out_face_ids,
                                       uint64_t capacity);

#ifdef __cplusplus
}
#endif

#endif /* ATLASCAD_H */
