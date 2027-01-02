#ifndef ATLASCAD_H
#define ATLASCAD_H

/*
 * AtlasCAD guarded C interface.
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
 *   written except the optional error message and outputs documented as failure
 *   details.
 *
 * Memory
 *   Data is copied into caller buffers. The library never keeps a caller
 *   pointer and never returns a pointer into a model. Capacities are always
 *   element counts, not bytes, except for char buffers.
 *
 * Threads
 *   Calls may come from any thread. Create, open, import and export run one at a time
 *   behind an internal lock and can be slow: keep them off the main thread.
 *   Sketch solving, free values and drag sessions share a second lock, so they
 *   never wait for a rebuild.
 *   The caller must ensure that no other call is using a model, a solid or a drag
 *   session when it is destroyed.
 */

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Changes whenever this interface changes incompatibly. */
#define ATLAS_ABI_VERSION 4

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
#define ATLAS_ERROR_CONFLICT 9         /* sketch constraints contradict */
#define ATLAS_ERROR_UNSOLVED 10        /* no usable sketch geometry found */
#define ATLAS_ERROR_IMPORT 11          /* file refused; the message is one fixed sentence */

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
 * Some calls below take an optional error buffer. If error_message is not
 * NULL and error_capacity is not 0, it always receives a NUL-terminated ASCII
 * diagnostic, truncated to fit, or an empty string on success. It is meant for
 * logs; branch on the status instead. It must not overlap other arguments.
 *
 * Paths are NUL-terminated UTF-8.
 */

/* --- Sketches ------------------------------------------------------------- */

/* Values are stored in documents: never renumber them. */
#define ATLAS_ENTITY_LINE 1   /* v = x1 y1 x2 y2 */
#define ATLAS_ENTITY_CIRCLE 2 /* v = cx cy radius 0 */

typedef struct atlas_sketch_entity {
    uint32_t id;          /* unique in the sketch; 0 means the sketch origin */
    int32_t kind;
    int32_t construction; /* not 0: a guide that is never part of a profile */
    uint32_t reserved;    /* 0 */
    double v[4];          /* millimetres in the sketch plane */
} atlas_sketch_entity;

#define ATLAS_POINT_NONE 0 /* the whole curve; ignored for the origin */
#define ATLAS_POINT_START 1
#define ATLAS_POINT_END 2
#define ATLAS_POINT_CENTER 3

#define ATLAS_CONSTRAINT_COINCIDENT 1    /* points a, b */
#define ATLAS_CONSTRAINT_HORIZONTAL 2    /* line a (b repeats a), or points a, b */
#define ATLAS_CONSTRAINT_VERTICAL 3      /* as above */
#define ATLAS_CONSTRAINT_PARALLEL 4      /* lines a, b */
#define ATLAS_CONSTRAINT_PERPENDICULAR 5 /* lines a, b */
#define ATLAS_CONSTRAINT_EQUAL 6         /* two lines or two circles */
#define ATLAS_CONSTRAINT_POINT_ON 7      /* point a, curve b */
#define ATLAS_CONSTRAINT_TANGENT 8       /* line a, circle b */
#define ATLAS_CONSTRAINT_DISTANCE 9      /* line a (b repeats a), points a, b, or point a, line b */
#define ATLAS_CONSTRAINT_DISTANCE_X 10   /* points: b.x - a.x, signed */
#define ATLAS_CONSTRAINT_DISTANCE_Y 11   /* points: b.y - a.y, signed */
#define ATLAS_CONSTRAINT_DIAMETER 12     /* circle a (b repeats a) */

typedef struct atlas_sketch_constraint {
    uint32_t id;
    int32_t kind;
    uint32_t entity_a;
    int32_t point_a;
    uint32_t entity_b;
    int32_t point_b;
    double value; /* DISTANCE*, DIAMETER */
} atlas_sketch_constraint;

/* Pulls a point towards x, y as far as the constraints allow. */
typedef struct atlas_sketch_drag {
    uint32_t entity;
    int32_t point;
    double x;
    double y;
} atlas_sketch_drag;

typedef struct atlas_sketch_result {
    int32_t degrees_of_freedom; /* 0: fully defined, -1: not counted (drags) */
    uint32_t constraint_count;  /* IDs written to out_constraint_ids */
} atlas_sketch_result;

/*
 * Moves the entities so that every constraint holds within 1e-7 mm. drag may be
 * NULL. out_entities receives entity_count entities in input order and may
 * overlap entities. Constraint IDs must be unique and not 0. out_constraint_ids needs constraint_count
 * elements. On success it lists constraints that others already imply, newest
 * first. Entities that no constraint connects never affect each other. With a
 * drag, freedom and implied constraints are not worked out, so that dragging
 * stays quick; they do not change while only positions do.
 *
 * ATLAS_ERROR_CONFLICT leaves out_entities alone, sets out_result and lists the
 * contradicting constraints instead.
 */
atlas_status atlas_sketch_solve(const atlas_sketch_entity *entities,
                                uint64_t entity_count,
                                const atlas_sketch_constraint *constraints,
                                uint64_t constraint_count,
                                const atlas_sketch_drag *drag,
                                atlas_sketch_entity *out_entities,
                                uint32_t *out_constraint_ids,
                                atlas_sketch_result *out_result,
                                char *error_message,
                                uint64_t error_capacity);

/* What can still move on an entity, as bits. */
#define ATLAS_FREE_START 1  /* line */
#define ATLAS_FREE_END 2    /* line */
#define ATLAS_FREE_CENTER 4 /* circle */
#define ATLAS_FREE_RADIUS 8 /* circle */

/*
 * As atlas_sketch_solve without a drag, and also fills out_free with
 * ATLAS_FREE_* bits for each entity, in input order. 0 means that nothing on the
 * entity can move. A point is free if it can move in any direction. Some bit is
 * set exactly when degrees_of_freedom is above 0.
 *
 * Freedom is judged from very small movements, so a point at the end of its
 * travel can count as fixed.
 *
 * Ownership  The caller owns every buffer. Nothing is kept after the call.
 *            out_free must not overlap another buffer. free_capacity counts
 *            elements and must be at least entity_count; further elements are
 *            left alone.
 * Lifetime   The bits describe the constraints, not one position. They stay
 *            valid while atlas_sketch_drag_move moves the sketch. Any other
 *            change to the sketch needs a new call.
 * Threads    Calls may come from any thread, also during a drag.
 *
 * On failure out_free is unchanged, also for ATLAS_ERROR_CONFLICT, which reports
 * the contradicting constraints as atlas_sketch_solve does.
 */
atlas_status atlas_sketch_analyze(const atlas_sketch_entity *entities,
                                  uint64_t entity_count,
                                  const atlas_sketch_constraint *constraints,
                                  uint64_t constraint_count,
                                  atlas_sketch_entity *out_entities,
                                  uint32_t *out_free,
                                  uint64_t free_capacity,
                                  uint32_t *out_constraint_ids,
                                  atlas_sketch_result *out_result,
                                  char *error_message,
                                  uint64_t error_capacity);

/*
 * A drag session pulls one point of one sketch through many targets. It builds
 * the solver once, so a move costs far less than atlas_sketch_solve with a drag
 * and gives the same geometry.
 *
 * Ownership  begin copies the sketch; the arrays may be changed or freed right
 *            after it. The caller owns the session and releases it with
 *            atlas_sketch_drag_destroy.
 * Lifetime   A session lasts until it is destroyed and depends on no other
 *            object. Later edits to the sketch need a new session.
 * Threads    Calls may come from any thread, also on the same session. They run
 *            one at a time, in no particular order, and every move returns the
 *            geometry for its own target. Nothing may use a session while it is
 *            being destroyed or afterwards.
 */
typedef struct atlas_sketch_drag_session atlas_sketch_drag_session;

/*
 * Starts pulling a point of an entity. Nothing moves yet. The sketch follows the
 * rules of atlas_sketch_solve, and the origin cannot be dragged.
 *
 * On success *out_session receives a new session. Its previous value is
 * overwritten, not destroyed. On failure *out_session is unchanged.
 * ATLAS_ERROR_CONFLICT means that the constraints contradict each other; use
 * atlas_sketch_solve to learn which.
 */
atlas_status atlas_sketch_drag_begin(const atlas_sketch_entity *entities,
                                     uint64_t entity_count,
                                     const atlas_sketch_constraint *constraints,
                                     uint64_t constraint_count,
                                     uint32_t entity,
                                     int32_t point,
                                     atlas_sketch_drag_session **out_session,
                                     char *error_message,
                                     uint64_t error_capacity);

/*
 * Pulls the point towards x, y from the last good geometry, as far as the
 * constraints allow. out_entities receives every entity in input order, with its
 * original ID, kind and construction mark. capacity is the number of entities it
 * can hold; a larger one is fine. On failure out_entities is unchanged and the
 * session stays at the last good geometry, ready for the next move.
 */
atlas_status atlas_sketch_drag_move(atlas_sketch_drag_session *session,
                                    double x,
                                    double y,
                                    atlas_sketch_entity *out_entities,
                                    uint64_t capacity,
                                    char *error_message,
                                    uint64_t error_capacity);

/* Releases a session. NULL is ignored. Copied geometry stays valid. */
void atlas_sketch_drag_destroy(atlas_sketch_drag_session *session);

/* --- Parts ---------------------------------------------------------------- */

#define ATLAS_PLANE_XY 1
#define ATLAS_PLANE_XZ 2 /* seen from the front, normal -Y */
#define ATLAS_PLANE_YZ 3
#define ATLAS_PLANE_FACE 4

#define ATLAS_FACE_NONE 0
#define ATLAS_FACE_START 1 /* cap at the start of an extrusion */
#define ATLAS_FACE_END 2
#define ATLAS_FACE_SIDE 3 /* swept by one sketch entity */
#define ATLAS_FACE_IMPORTED 4 /* entity is the face's number in the imported solid */

#define ATLAS_OPERATION_ADD 1
#define ATLAS_OPERATION_CUT 2
#define ATLAS_OPERATION_IMPORT 3 /* first feature only */

#define ATLAS_EXTENT_ONE_SIDE 1
#define ATLAS_EXTENT_SYMMETRIC 2
#define ATLAS_EXTENT_THROUGH_ALL 3 /* cuts only; distance is ignored */

/*
 * One extruded sketch. Adding goes along the plane normal and cutting against
 * it, unless reversed. A face is named by the feature and sketch entity that
 * made it, so the name survives edits to earlier features.
 *
 * An import uses only id and the solid data, which must be the exact bytes that
 * atlas_solid_copy_data gave. It has no entities, and its other fields are
 * ignored. Check stored data for damage before passing it on: OCCT can crash on
 * altered bytes.
 */
typedef struct atlas_feature {
    uint32_t id; /* unique, not 0 */
    int32_t operation;
    int32_t extent;
    int32_t reversed;
    double distance; /* millimetres */
    int32_t plane;
    uint32_t face_feature; /* for ATLAS_PLANE_FACE */
    int32_t face_role;
    uint32_t face_entity;
    uint32_t entity_start; /* range in the shared entity array */
    uint32_t entity_count;
    const uint8_t *solid_data; /* import only, else NULL */
    uint64_t solid_size;       /* bytes; import only, else 0 */
} atlas_feature;

/*
 * Rebuilds a part from its features in order and meshes it. The sketches must
 * be solved already. *out_model behaves as in atlas_model_create_drilled_box.
 * On ATLAS_ERROR_GEOMETRY *out_failed_feature, if not NULL, receives the ID of
 * the feature that failed, or 0.
 */
atlas_status atlas_model_build(const atlas_feature *features,
                               uint64_t feature_count,
                               const atlas_sketch_entity *entities,
                               uint64_t entity_count,
                               atlas_model **out_model,
                               uint32_t *out_failed_feature,
                               char *error_message,
                               uint64_t error_capacity);

/* Right-handed sketch frame. For a face the normal points out of the material. */
typedef struct atlas_frame {
    double origin[3];
    double x_axis[3];
    double y_axis[3];
    double normal[3];
} atlas_frame;

/*
 * The sketch frame of the last feature given, found the same way as in a
 * rebuild: on the solid that the features before it make. Its own sketch is not
 * used. Fails like atlas_model_build.
 */
atlas_status atlas_feature_frame(const atlas_feature *features,
                                 uint64_t feature_count,
                                 const atlas_sketch_entity *entities,
                                 uint64_t entity_count,
                                 atlas_frame *out_frame,
                                 uint32_t *out_failed_feature,
                                 char *error_message,
                                 uint64_t error_capacity);

/* The frame of ATLAS_PLANE_XY, _XZ or _YZ. */
atlas_status atlas_base_plane(int32_t plane, atlas_frame *out_frame);

typedef struct atlas_face_info {
    int32_t planar;   /* not 0: a sketch can be placed here, and frame is set */
    uint32_t feature; /* name of the face; 0 for models not made from features */
    int32_t role;
    uint32_t entity;
    atlas_frame frame;
} atlas_face_info;

/* face_count elements; element i describes face ID i + 1. */
atlas_status atlas_model_copy_faces(const atlas_model *model,
                                    atlas_face_info *out_faces,
                                    uint64_t capacity);

/* --- Imported solids ------------------------------------------------------ */

/* The exact data of one solid read from a STEP file. Immutable. */
typedef struct atlas_solid atlas_solid;

/*
 * Reads the one exact solid of a STEP file from any CAD program, in millimetres
 * whatever the unit of the file, up to 32 MiB. On success *out_solid receives a
 * new solid, to be released with atlas_solid_destroy. A refused file gives
 * ATLAS_ERROR_IMPORT, and *out_solid is unchanged.
 */
atlas_status atlas_solid_import_step(const char *path,
                                     atlas_solid **out_solid,
                                     char *error_message,
                                     uint64_t error_capacity);

/* Size in bytes of the data for atlas_feature. */
atlas_status atlas_solid_get_size(const atlas_solid *solid, uint64_t *out_size);
atlas_status atlas_solid_copy_data(const atlas_solid *solid,
                                   uint8_t *out_data,
                                   uint64_t capacity);

/* Releases a solid. NULL is ignored. Copied data stays valid. */
void atlas_solid_destroy(atlas_solid *solid);

/* --- Models --------------------------------------------------------------- */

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
 * Writes the exact solid to a new STEP file, then reads it back and checks that
 * it is the same valid solid. The path must not exist; the parent directory must. A file
 * that fails, or is larger than 64 MiB, is removed.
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
