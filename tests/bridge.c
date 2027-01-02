/* C consumer of the guarded interface. Runs in its own scratch directory. */

#include "AtlasCAD.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <pthread.h>
#endif

/* "stage-", c cedilla, dotless i, a CJK character and an emoji. */
#define STAGED "stage-\xC3\xA7\xC4\xB1\xE5\xAD\x97\xF0\x9F\x94\xA9.step"
#define BROKEN "broken.step"
#define FOREIGN "foreign.step"
#define PI 3.14159265358979323846

static int failures = 0;

#define CHECK(condition) check((condition) != 0, #condition, __LINE__)

static void check(int passed, const char *what, int line)
{
    if (!passed) {
        fprintf(stderr, "FAIL line %d: %s\n", line, what);
        ++failures;
    }
}

/* Paths here are UTF-8, which the Windows C runtime does not take directly. */
static FILE *open_utf8(const char *path, const char *mode)
{
#ifdef _WIN32
    wchar_t wide_path[128];
    wchar_t wide_mode[8];
    FILE *file = NULL;
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide_path, 128)
        || !MultiByteToWideChar(CP_UTF8, 0, mode, -1, wide_mode, 8)
        || _wfopen_s(&file, wide_path, wide_mode) != 0) {
        return NULL;
    }
    return file;
#else
    return fopen(path, mode);
#endif
}

static void remove_utf8(const char *path)
{
#ifdef _WIN32
    wchar_t wide[128];
    if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, path, -1, wide, 128)) {
        _wremove(wide);
    }
#else
    remove(path);
#endif
}

static int file_exists(const char *path)
{
    FILE *file = open_utf8(path, "rb");
    if (file != NULL) {
        fclose(file);
    }
    return file != NULL;
}

/* Returns a NUL-terminated copy to free, or NULL. */
static char *read_file(const char *path, size_t *size)
{
    const size_t limit = 1024 * 1024;
    FILE *file = open_utf8(path, "rb");
    char *text;
    if (file == NULL) {
        return NULL;
    }
    text = malloc(limit + 1);
    if (text != NULL) {
        *size = fread(text, 1, limit, file);
        text[*size] = '\0';
    }
    fclose(file);
    return text;
}

static void write_file(const char *path, const char *text, size_t size)
{
    FILE *file = open_utf8(path, "wb");
    CHECK(file != NULL);
    if (file != NULL) {
        CHECK(fwrite(text, 1, size, file) == size);
        CHECK(fclose(file) == 0);
    }
}

typedef struct mesh_copy {
    atlas_model_info info;
    double *positions;
    float *normals;
    uint32_t *indices;
    uint32_t *face_ids;
} mesh_copy;

static void free_mesh(mesh_copy *mesh)
{
    free(mesh->positions);
    free(mesh->normals);
    free(mesh->indices);
    free(mesh->face_ids);
    memset(mesh, 0, sizeof *mesh);
}

/* Copies the whole mesh and checks that short buffers and the element after the
 * end stay untouched. */
static int copy_mesh(const atlas_model *model, mesh_copy *mesh)
{
    size_t n, t;
    memset(mesh, 0, sizeof *mesh);
    CHECK(atlas_model_get_info(model, &mesh->info) == ATLAS_OK);
    n = 3 * (size_t)mesh->info.vertex_count;
    t = (size_t)mesh->info.triangle_count;
    CHECK(n > 0 && t > 0);
    if (n == 0 || t == 0) {
        return 0;
    }
    mesh->positions = malloc((n + 1) * sizeof *mesh->positions);
    mesh->normals = malloc((n + 1) * sizeof *mesh->normals);
    mesh->indices = malloc((3 * t + 1) * sizeof *mesh->indices);
    mesh->face_ids = malloc((t + 1) * sizeof *mesh->face_ids);
    if (!mesh->positions || !mesh->normals || !mesh->indices || !mesh->face_ids) {
        CHECK(!"allocation");
        free_mesh(mesh);
        return 0;
    }

    mesh->positions[0] = mesh->positions[n] = -7.0;
    mesh->normals[0] = mesh->normals[n] = -7.0f;
    mesh->indices[0] = mesh->indices[3 * t] = 0xFFFFFFFFu;
    mesh->face_ids[0] = mesh->face_ids[t] = 0xFFFFFFFFu;
    CHECK(atlas_model_copy_positions(model, mesh->positions, n - 1) == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(atlas_model_copy_normals(model, mesh->normals, n - 1) == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(atlas_model_copy_indices(model, mesh->indices, 3 * t - 1) == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(atlas_model_copy_face_ids(model, mesh->face_ids, 0) == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(mesh->positions[0] == -7.0 && mesh->normals[0] == -7.0f);
    CHECK(mesh->indices[0] == 0xFFFFFFFFu && mesh->face_ids[0] == 0xFFFFFFFFu);

    CHECK(atlas_model_copy_positions(model, mesh->positions, n) == ATLAS_OK);
    CHECK(atlas_model_copy_normals(model, mesh->normals, n + 1) == ATLAS_OK);
    CHECK(atlas_model_copy_indices(model, mesh->indices, 3 * t) == ATLAS_OK);
    CHECK(atlas_model_copy_face_ids(model, mesh->face_ids, t + 1) == ATLAS_OK);
    CHECK(mesh->positions[n] == -7.0 && mesh->normals[n] == -7.0f);
    CHECK(mesh->indices[3 * t] == 0xFFFFFFFFu && mesh->face_ids[t] == 0xFFFFFFFFu);
    return 1;
}

/* Independent analytic checks; uses only copied data. */
static void check_mesh(const mesh_copy *mesh)
{
    const double exact = 24000.0 - 500.0 * PI;
    const uint32_t vertices = mesh->info.vertex_count;
    const uint32_t triangles = mesh->info.triangle_count;
    double low[3] = {1e9, 1e9, 1e9};
    double high[3] = {-1e9, -1e9, -1e9};
    double six_volumes = 0.0;
    uint32_t triangles_of[8] = {0};
    uint32_t bore_vertices = 0;
    int bad = 0;
    uint32_t v, t;
    int k;
    uint32_t *owner = calloc(vertices, sizeof *owner);
    CHECK(owner != NULL);
    if (owner == NULL) {
        return;
    }

    CHECK(fabs(mesh->info.volume_mm3 - exact) <= 1e-6 * exact);
    CHECK(mesh->info.face_count == 7);
    CHECK(mesh->info.reserved == 0);

    for (v = 0; v < vertices; ++v) {
        const double *p = mesh->positions + 3 * (size_t)v;
        const float *n = mesh->normals + 3 * (size_t)v;
        const double length = sqrt((double)n[0] * n[0] + (double)n[1] * n[1] + (double)n[2] * n[2]);
        bad += !(fabs(length - 1.0) <= 1e-6);
        for (k = 0; k < 3; ++k) {
            low[k] = fmin(low[k], p[k]);
            high[k] = fmax(high[k], p[k]);
        }
        /* Side normals inside the box outline belong to the bore wall. */
        if (fabs(n[2]) < 0.5f && p[0] > 1.0 && p[0] < 39.0 && p[1] > 1.0 && p[1] < 29.0) {
            const double x = p[0] - 20.0, y = p[1] - 15.0;
            ++bore_vertices;
            bad += !(fabs(sqrt(x * x + y * y) - 5.0) <= 1e-4);
            bad += !((x * n[0] + y * n[1]) / 5.0 <= -0.999); /* towards the axis */
        }
    }
    CHECK(bad == 0);
    CHECK(bore_vertices >= 16);
    CHECK(fabs(low[0]) <= 1e-4 && fabs(low[1]) <= 1e-4 && fabs(low[2]) <= 1e-4);
    CHECK(fabs(high[0] - 40.0) <= 1e-4 && fabs(high[1] - 30.0) <= 1e-4
          && fabs(high[2] - 20.0) <= 1e-4);

    for (t = 0; t < triangles; ++t) {
        const uint32_t *index = mesh->indices + 3 * (size_t)t;
        const uint32_t face = mesh->face_ids[t];
        const double *a, *b, *c;
        double u[3], w[3], cross[3], area;
        if (index[0] >= vertices || index[1] >= vertices || index[2] >= vertices
            || face < 1 || face > 7) {
            CHECK(!"index or face ID in range");
            free(owner);
            return;
        }
        ++triangles_of[face];
        a = mesh->positions + 3 * (size_t)index[0];
        b = mesh->positions + 3 * (size_t)index[1];
        c = mesh->positions + 3 * (size_t)index[2];
        for (k = 0; k < 3; ++k) {
            u[k] = b[k] - a[k];
            w[k] = c[k] - a[k];
        }
        cross[0] = u[1] * w[2] - u[2] * w[1];
        cross[1] = u[2] * w[0] - u[0] * w[2];
        cross[2] = u[0] * w[1] - u[1] * w[0];
        area = sqrt(cross[0] * cross[0] + cross[1] * cross[1] + cross[2] * cross[2]);
        bad += !(area > 1e-12);
        six_volumes += a[0] * cross[0] + a[1] * cross[1] + a[2] * cross[2];
        for (k = 0; k < 3; ++k) {
            const float *n = mesh->normals + 3 * (size_t)index[k];
            /* Winding agrees with the outward normal at every corner. */
            bad += !(cross[0] * n[0] + cross[1] * n[1] + cross[2] * n[2] > 0.9 * area);
            /* Vertices belong to one face only. */
            bad += owner[index[k]] != 0 && owner[index[k]] != face;
            owner[index[k]] = face;
        }
    }
    CHECK(bad == 0);
    for (v = 0; v < vertices; ++v) {
        bad += owner[v] == 0;
    }
    CHECK(bad == 0);
    for (k = 1; k <= 7; ++k) {
        CHECK(triangles_of[k] >= 2);
    }
    /* A closed, outward mesh; chords make the hole slightly smaller. */
    CHECK(fabs(six_volumes / 6.0 - exact) <= 2e-3 * exact);
    free(owner);
}

static int same_mesh(const mesh_copy *a, const mesh_copy *b)
{
    const size_t n = 3 * (size_t)a->info.vertex_count;
    const size_t t = (size_t)a->info.triangle_count;
    return memcmp(&a->info, &b->info, sizeof a->info) == 0
        && memcmp(a->positions, b->positions, n * sizeof *a->positions) == 0
        && memcmp(a->normals, b->normals, n * sizeof *a->normals) == 0
        && memcmp(a->indices, b->indices, 3 * t * sizeof *a->indices) == 0
        && memcmp(a->face_ids, b->face_ids, t * sizeof *a->face_ids) == 0;
}

/* Opening must fail with the given status and leave the caller's model alone. */
static void rejects_open(const char *path, atlas_status expected, atlas_model *current)
{
    char message[ATLAS_ERROR_MESSAGE_CAPACITY] = "";
    atlas_model *slot = current;
    const atlas_status status = atlas_model_open_step(path, &slot, message, sizeof message);
    printf("open rejected: %d %s\n", (int)status, message);
    CHECK(status == expected);
    CHECK(slot == current);
    CHECK(message[0] != '\0');
}

static void rejects_export(const atlas_model *model, const char *path, atlas_status expected)
{
    char message[ATLAS_ERROR_MESSAGE_CAPACITY] = "";
    const atlas_status status = atlas_model_export_step(model, path, message, sizeof message);
    printf("export rejected: %d %s\n", (int)status, message);
    CHECK(status == expected);
    CHECK(message[0] != '\0');
}

static void test_arguments(atlas_model *model)
{
    atlas_model_info info;
    atlas_model_info before;
    double d = -7.0;
    float f = -7.0f;
    uint32_t u = 77;
    char tiny[5] = {'x', 'x', 'x', 'x', 'x'};
    char message[ATLAS_ERROR_MESSAGE_CAPACITY];

    memset(&info, 0x5A, sizeof info);
    before = info;
    CHECK(atlas_model_get_info(NULL, &info) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(memcmp(&info, &before, sizeof info) == 0);
    CHECK(atlas_model_get_info(model, NULL) == ATLAS_ERROR_INVALID_ARGUMENT);

    CHECK(atlas_model_copy_positions(NULL, &d, 1) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_model_copy_normals(NULL, &f, 1) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_model_copy_indices(NULL, &u, 1) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_model_copy_face_ids(NULL, &u, 1) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(d == -7.0 && f == -7.0f && u == 77);
    CHECK(atlas_model_copy_positions(model, NULL, 1000000) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_model_copy_normals(model, NULL, 1000000) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_model_copy_indices(model, NULL, 1000000) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_model_copy_face_ids(model, NULL, 1000000) == ATLAS_ERROR_INVALID_ARGUMENT);

    /* Messages are truncated, terminated and optional. */
    CHECK(atlas_model_create_drilled_box(NULL, tiny, 4) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(strcmp(tiny, "out") == 0 && tiny[4] == 'x');
    tiny[0] = 'x';
    CHECK(atlas_model_create_drilled_box(NULL, tiny, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(tiny[0] == 'x');
    CHECK(atlas_model_create_drilled_box(NULL, NULL, 100) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_model_open_step(STAGED, NULL, message, sizeof message)
          == ATLAS_ERROR_INVALID_ARGUMENT);

    rejects_open(NULL, ATLAS_ERROR_INVALID_ARGUMENT, model);
    rejects_open("", ATLAS_ERROR_INVALID_ARGUMENT, model);
    rejects_open("bad-\xFF.step", ATLAS_ERROR_INVALID_ARGUMENT, model);
    rejects_open("cut-\xC3", ATLAS_ERROR_INVALID_ARGUMENT, model);
    rejects_open("overlong-\xC0\xAF.step", ATLAS_ERROR_INVALID_ARGUMENT, model);
    rejects_open("surrogate-\xED\xA0\x80.step", ATLAS_ERROR_INVALID_ARGUMENT, model);
    rejects_export(NULL, "never.step", ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(!file_exists("never.step"));
    rejects_export(model, NULL, ATLAS_ERROR_INVALID_ARGUMENT);
    rejects_export(model, "", ATLAS_ERROR_INVALID_ARGUMENT);
    rejects_export(model, "bad-\xFF.step", ATLAS_ERROR_INVALID_ARGUMENT);
    rejects_export(model, "no-such-directory/a.step", ATLAS_ERROR_STEP_WRITE);
    rejects_export(model, ".", ATLAS_ERROR_PATH_EXISTS);

    atlas_model_destroy(NULL);
}

/* Failed exports leave a file that was already there, and its neighbours, alone. */
static void test_foreign_file(const atlas_model *model)
{
    const char content[] = "not written by AtlasCAD";
    size_t size = 0;
    char *kept;

    write_file(FOREIGN, content, sizeof content);
    rejects_export(model, FOREIGN, ATLAS_ERROR_PATH_EXISTS);
    rejects_export(model, FOREIGN "/child.step", ATLAS_ERROR_STEP_WRITE);
    rejects_export(model, "no-such-directory/" FOREIGN, ATLAS_ERROR_STEP_WRITE);
    rejects_export(model, "./" FOREIGN, ATLAS_ERROR_PATH_EXISTS);
    kept = read_file(FOREIGN, &size);
    CHECK(kept != NULL && size == sizeof content && memcmp(kept, content, size) == 0);
    free(kept);
    remove_utf8(FOREIGN);
}

/* Damaged variants of a good file, each refused without losing the model. */
static void test_bad_files(atlas_model *model, char *text, size_t size)
{
    char *at;
    int patched = 0;

    remove_utf8(BROKEN);
    rejects_open(BROKEN, ATLAS_ERROR_STEP_READ, model); /* missing */
    write_file(BROKEN, "", 0);
    rejects_open(BROKEN, ATLAS_ERROR_STEP_READ, model);
    write_file(BROKEN, text, size / 2);
    rejects_open(BROKEN, ATLAS_ERROR_STEP_READ, model);

    /* Well-formed STEP that is no longer the drilled box: move one corner. */
    for (at = text; (at = strstr(at, "(40.,30.,20.)")) != NULL; ++at) {
        at[1] = '3';
        ++patched;
    }
    CHECK(patched > 0);
    write_file(BROKEN, text, size);
    rejects_open(BROKEN, ATLAS_ERROR_GEOMETRY, model);
    remove_utf8(BROKEN);
}

/* Draws, dimensions and builds the reference part the way the app does. */
static void test_drawn_part(void)
{
    /* Rough rectangle and circle; IDs 1 to 5. */
    atlas_sketch_entity sketch[5] = {
        {1, ATLAS_ENTITY_LINE, 0, 0, {1, 1, 35, 2}},   {2, ATLAS_ENTITY_LINE, 0, 0, {35, 2, 36, 25}},
        {3, ATLAS_ENTITY_LINE, 0, 0, {36, 25, 2, 24}}, {4, ATLAS_ENTITY_LINE, 0, 0, {2, 24, 1, 1}},
        {5, ATLAS_ENTITY_CIRCLE, 0, 0, {18, 14, 4, 0}}};
    atlas_sketch_constraint rules[14] = {
        {1, ATLAS_CONSTRAINT_COINCIDENT, 1, ATLAS_POINT_END, 2, ATLAS_POINT_START, 0},
        {2, ATLAS_CONSTRAINT_COINCIDENT, 2, ATLAS_POINT_END, 3, ATLAS_POINT_START, 0},
        {3, ATLAS_CONSTRAINT_COINCIDENT, 3, ATLAS_POINT_END, 4, ATLAS_POINT_START, 0},
        {4, ATLAS_CONSTRAINT_COINCIDENT, 4, ATLAS_POINT_END, 1, ATLAS_POINT_START, 0},
        {5, ATLAS_CONSTRAINT_HORIZONTAL, 1, 0, 1, 0, 0},
        {6, ATLAS_CONSTRAINT_VERTICAL, 2, 0, 2, 0, 0},
        {7, ATLAS_CONSTRAINT_HORIZONTAL, 3, 0, 3, 0, 0},
        {8, ATLAS_CONSTRAINT_VERTICAL, 4, 0, 4, 0, 0},
        {9, ATLAS_CONSTRAINT_COINCIDENT, 1, ATLAS_POINT_START, 0, 0, 0},
        {10, ATLAS_CONSTRAINT_DISTANCE, 1, 0, 1, 0, 40},
        {11, ATLAS_CONSTRAINT_DISTANCE, 2, 0, 2, 0, 30},
        {12, ATLAS_CONSTRAINT_DIAMETER, 5, 0, 5, 0, 10},
        {13, ATLAS_CONSTRAINT_DISTANCE_X, 0, 0, 5, ATLAS_POINT_CENTER, 20},
        {14, ATLAS_CONSTRAINT_DISTANCE, 1, 0, 1, 0, 41}};
    atlas_feature features[2] = {
        {7, ATLAS_OPERATION_ADD, ATLAS_EXTENT_ONE_SIDE, 0, 20, ATLAS_PLANE_XY, 0, 0, 0, 0, 4},
        {9, ATLAS_OPERATION_CUT, ATLAS_EXTENT_THROUGH_ALL, 0, 0, ATLAS_PLANE_FACE, 7, ATLAS_FACE_END, 0, 4, 1}};
    const atlas_sketch_drag drag = {5, ATLAS_POINT_CENTER, 3, 15};
    atlas_sketch_entity before[5];
    atlas_sketch_result result = {-5, 99};
    uint32_t ids[14] = {0};
    char message[ATLAS_ERROR_MESSAGE_CAPACITY];
    atlas_face_info faces[7];
    atlas_frame frame;
    atlas_model *model = NULL;
    uint32_t failed = 0, i;
    int tops = 0;
    mesh_copy mesh;

    /* Contradicting widths are named, and the sketch stays as it was. */
    memcpy(before, sketch, sizeof before);
    CHECK(atlas_sketch_solve(sketch, 5, rules, 14, NULL, sketch, ids, &result, message, sizeof message)
          == ATLAS_ERROR_CONFLICT);
    CHECK(memcmp(before, sketch, sizeof before) == 0);
    CHECK(result.constraint_count > 0 && ids[0] >= 1 && ids[0] <= 14);

    CHECK(atlas_sketch_solve(sketch, 5, rules, 13, NULL, sketch, ids, &result, message, sizeof message)
          == ATLAS_OK);
    CHECK(result.degrees_of_freedom == 1 && result.constraint_count == 0 && message[0] == '\0');
    /* The circle may only move up and down. */
    CHECK(atlas_sketch_solve(sketch, 5, rules, 13, &drag, sketch, ids, &result, NULL, 0) == ATLAS_OK);
    CHECK(fabs(sketch[4].v[0] - 20) < 1e-6 && fabs(sketch[4].v[1] - 15) < 1e-3);
    sketch[4].v[1] = 15;

    CHECK(atlas_model_build(features, 2, sketch, 5, &model, &failed, message, sizeof message) == ATLAS_OK);
    CHECK(model != NULL);
    if (model == NULL) {
        fprintf(stderr, "build failed: feature %u: %s\n", (unsigned)failed, message);
        return;
    }
    if (copy_mesh(model, &mesh)) {
        check_mesh(&mesh);
        free_mesh(&mesh);
    }
    CHECK(atlas_model_copy_faces(model, faces, 6) == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(atlas_model_copy_faces(model, faces, 7) == ATLAS_OK);
    for (i = 0; i < 7; ++i) {
        CHECK(faces[i].feature == 7 || faces[i].feature == 9);
        CHECK((faces[i].planar != 0) == (faces[i].feature == 7));
        if (faces[i].feature == 7 && faces[i].role == ATLAS_FACE_END) {
            ++tops;
            CHECK(fabs(faces[i].frame.origin[2] - 20) < 1e-9 && faces[i].frame.normal[2] > 0.999);
            CHECK(faces[i].frame.x_axis[0] > 0.999 && faces[i].frame.y_axis[1] > 0.999);
        }
    }
    CHECK(tops == 1);

    CHECK(atlas_model_export_step(model, STAGED, message, sizeof message) == ATLAS_OK);
    remove_utf8(STAGED);

    /* The output may overlap the input. */
    {
        atlas_sketch_entity shifted[3] = {{1, ATLAS_ENTITY_LINE, 0, 0, {0, 0, 5, 0}},
                                          {2, ATLAS_ENTITY_CIRCLE, 1, 0, {9, 9, 2, 0}}};
        CHECK(atlas_sketch_solve(shifted, 2, NULL, 0, NULL, shifted + 1, NULL, &result, NULL, 0) == ATLAS_OK);
        CHECK(shifted[1].id == 1 && shifted[2].id == 2);
        CHECK(shifted[2].kind == ATLAS_ENTITY_CIRCLE && shifted[2].construction == 1 && shifted[2].v[2] == 2);
    }

    /* A failure names its feature and leaves the model pointer alone. */
    {
        atlas_model *const kept = model;
        features[1].face_entity = 5;
        CHECK(atlas_model_build(features, 2, sketch, 5, &model, &failed, message, sizeof message)
              == ATLAS_ERROR_GEOMETRY);
        CHECK(model == kept && failed == 9 && message[0] != '\0');
        features[1].entity_count = 2;
        CHECK(atlas_model_build(features, 2, sketch, 5, &model, NULL, NULL, 0)
              == ATLAS_ERROR_INVALID_ARGUMENT);
        CHECK(atlas_model_build(features, 0, sketch, 5, &model, NULL, NULL, 0)
              == ATLAS_ERROR_INVALID_ARGUMENT);
        CHECK(atlas_sketch_solve(NULL, 5, rules, 13, NULL, sketch, ids, &result, NULL, 0)
              == ATLAS_ERROR_INVALID_ARGUMENT);
        CHECK(model == kept);
    }
    /* The sketch frame of the last feature, on the solid before it. */
    features[1].face_entity = 0;
    features[1].entity_count = 0;
    CHECK(atlas_feature_frame(features, 2, sketch, 5, &frame, &failed, message, sizeof message) == ATLAS_OK);
    CHECK(fabs(frame.origin[2] - 20) < 1e-9 && frame.normal[2] > 0.999);
    features[1].face_feature = 8;
    failed = 0;
    CHECK(atlas_feature_frame(features, 2, sketch, 5, &frame, &failed, message, sizeof message)
          == ATLAS_ERROR_GEOMETRY);
    CHECK(failed == 9 && fabs(frame.origin[2] - 20) < 1e-9);
    CHECK(atlas_feature_frame(features, 1, sketch, 5, &frame, NULL, NULL, 0) == ATLAS_OK);
    CHECK(frame.origin[2] == 0);
    atlas_model_destroy(model);

    CHECK(atlas_base_plane(ATLAS_PLANE_XZ, &frame) == ATLAS_OK);
    CHECK(frame.normal[1] == -1 && frame.x_axis[0] == 1 && frame.y_axis[2] == 1);
    CHECK(atlas_base_plane(ATLAS_PLANE_FACE, &frame) == ATLAS_ERROR_INVALID_ARGUMENT);
}

/* Importing must fail and leave the caller's solid alone. */
static void rejects_import(const char *path, atlas_status expected, atlas_solid *current)
{
    char message[ATLAS_ERROR_MESSAGE_CAPACITY] = "";
    atlas_solid *slot = current;
    const atlas_status status = atlas_solid_import_step(path, &slot, message, sizeof message);
    printf("import rejected: %d %s\n", (int)status, message);
    CHECK(status == expected);
    CHECK(slot == current);
    CHECK(message[0] != '\0');
}

/* Imports a STEP file, works on it, and exports and imports the result. */
static void test_imported_part(void)
{
    const double box = 24000.0 - 500.0 * PI;
    const atlas_sketch_entity circle = {1, ATLAS_ENTITY_CIRCLE, 0, 0, {8, 8, 3, 0}};
    atlas_feature features[2];
    char message[ATLAS_ERROR_MESSAGE_CAPACITY] = "";
    atlas_face_info faces[7];
    atlas_model_info info;
    atlas_model *model = NULL;
    atlas_model *kept;
    atlas_solid *solid = NULL;
    atlas_solid *again = NULL;
    uint8_t *data = NULL;
    uint8_t *second = NULL;
    uint64_t size = 0, second_size = 0;
    uint32_t failed = 0, i;
    double volume = 0;

    CHECK(atlas_model_create_drilled_box(&model, NULL, 0) == ATLAS_OK);
    CHECK(atlas_model_export_step(model, STAGED, message, sizeof message) == ATLAS_OK);
    atlas_model_destroy(model);
    model = NULL;
    CHECK(atlas_solid_import_step(STAGED, &solid, message, sizeof message) == ATLAS_OK);
    remove_utf8(STAGED);
    CHECK(solid != NULL && message[0] == '\0');
    if (solid == NULL) {
        return;
    }

    write_file(BROKEN, "", 0);
    rejects_import(BROKEN, ATLAS_ERROR_IMPORT, solid);
    write_file(BROKEN, "plain text", 10);
    rejects_import(BROKEN, ATLAS_ERROR_IMPORT, solid);
    rejects_import(BROKEN, ATLAS_ERROR_IMPORT, NULL);
    remove_utf8(BROKEN);
    rejects_import(BROKEN, ATLAS_ERROR_IMPORT, solid); /* missing */
    rejects_import(NULL, ATLAS_ERROR_INVALID_ARGUMENT, solid);
    CHECK(atlas_solid_import_step(STAGED, NULL, message, sizeof message)
          == ATLAS_ERROR_INVALID_ARGUMENT);

    CHECK(atlas_solid_get_size(NULL, &size) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_solid_get_size(solid, NULL) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_solid_get_size(solid, &size) == ATLAS_OK);
    CHECK(size > 0);
    data = malloc((size_t)size + 1);
    CHECK(data != NULL);
    if (data == NULL || size == 0) {
        free(data);
        atlas_solid_destroy(solid);
        return;
    }
    data[0] = data[size] = 0x5A;
    CHECK(atlas_solid_copy_data(NULL, data, size) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_solid_copy_data(solid, NULL, size) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_solid_copy_data(solid, data, size - 1) == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(data[0] == 0x5A);
    CHECK(atlas_solid_copy_data(solid, data, size) == ATLAS_OK);
    CHECK(data[size] == 0x5A);
    atlas_solid_destroy(solid);
    atlas_solid_destroy(NULL);

    /* The import alone: every face is named by its number in the solid. */
    memset(features, 0, sizeof features);
    features[0].id = 3;
    features[0].operation = ATLAS_OPERATION_IMPORT;
    features[0].solid_data = data;
    features[0].solid_size = size;
    CHECK(atlas_model_build(features, 1, NULL, 0, &model, &failed, message, sizeof message) == ATLAS_OK);
    CHECK(model != NULL);
    if (model == NULL) {
        fprintf(stderr, "build failed: feature %u: %s\n", (unsigned)failed, message);
        free(data);
        return;
    }
    CHECK(atlas_model_get_info(model, &info) == ATLAS_OK);
    CHECK(info.face_count == 7 && fabs(info.volume_mm3 - box) <= 1e-6 * box);
    CHECK(atlas_model_copy_faces(model, faces, 7) == ATLAS_OK);
    for (i = 0; i < 7 && info.face_count == 7; ++i) {
        CHECK(faces[i].feature == 3 && faces[i].role == ATLAS_FACE_IMPORTED);
        CHECK(faces[i].entity >= 1 && faces[i].entity <= 7);
        if (faces[i].planar && faces[i].frame.normal[2] > 0.999) {
            features[1].face_entity = faces[i].entity;
        }
    }
    CHECK(features[1].face_entity != 0);

    /* A boss on its top face, exported and imported again. */
    features[1].id = 4;
    features[1].operation = ATLAS_OPERATION_ADD;
    features[1].extent = ATLAS_EXTENT_ONE_SIDE;
    features[1].distance = 5;
    features[1].plane = ATLAS_PLANE_FACE;
    features[1].face_feature = 3;
    features[1].face_role = ATLAS_FACE_IMPORTED;
    features[1].entity_count = 1;
    kept = model;
    CHECK(atlas_model_build(features, 2, &circle, 1, &model, &failed, message, sizeof message) == ATLAS_OK);
    if (model != kept) {
        atlas_model_destroy(kept);
    }
    CHECK(atlas_model_get_info(model, &info) == ATLAS_OK);
    volume = info.volume_mm3;
    CHECK(fabs(volume - (box + 45 * PI)) <= 1e-6 * box);
    CHECK(atlas_model_export_step(model, STAGED, message, sizeof message) == ATLAS_OK);
    CHECK(atlas_solid_import_step(STAGED, &again, message, sizeof message) == ATLAS_OK);
    remove_utf8(STAGED);
    CHECK(atlas_solid_get_size(again, &second_size) == ATLAS_OK);
    second = malloc((size_t)second_size + 1);
    CHECK(second != NULL);
    if (second != NULL && atlas_solid_copy_data(again, second, second_size) == ATLAS_OK) {
        features[0].solid_data = second;
        features[0].solid_size = second_size;
        kept = model;
        CHECK(atlas_model_build(features, 1, NULL, 0, &model, NULL, message, sizeof message) == ATLAS_OK);
        if (model != kept) {
            atlas_model_destroy(kept);
        }
        CHECK(atlas_model_get_info(model, &info) == ATLAS_OK);
        CHECK(fabs(info.volume_mm3 - volume) <= 1e-6 * volume);
    }
    atlas_solid_destroy(again);

    /* Solid data belongs to an import, and only to an import. */
    kept = model;
    features[0].solid_size = 0;
    CHECK(atlas_model_build(features, 1, NULL, 0, &model, NULL, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    features[0].solid_data = NULL;
    CHECK(atlas_model_build(features, 1, NULL, 0, &model, NULL, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    features[0].solid_data = data;
    features[0].solid_size = size;
    features[1].solid_data = data;
    features[1].solid_size = size;
    CHECK(atlas_model_build(features, 2, &circle, 1, &model, NULL, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(model == kept);
    atlas_model_destroy(model);
    free(data);
    free(second);
}

/* A 40 x 30 rectangle with a corner on the origin and free sizes, so a target
 * for the far corner has one answer. The circle is loose. */
#define DRAG_ENTITIES 5
#define DRAG_RULES 9

static const atlas_sketch_entity drag_sketch[DRAG_ENTITIES] = {
    {11, ATLAS_ENTITY_LINE, 0, 0, {0, 0, 40, 0}},   {7, ATLAS_ENTITY_LINE, 0, 0, {40, 0, 40, 30}},
    {23, ATLAS_ENTITY_LINE, 0, 0, {40, 30, 0, 30}}, {4, ATLAS_ENTITY_LINE, 0, 0, {0, 30, 0, 0}},
    {15, ATLAS_ENTITY_CIRCLE, 1, 0, {90, 80, 6, 0}}};
static const atlas_sketch_constraint drag_rules[DRAG_RULES] = {
    {1, ATLAS_CONSTRAINT_COINCIDENT, 11, ATLAS_POINT_END, 7, ATLAS_POINT_START, 0},
    {2, ATLAS_CONSTRAINT_COINCIDENT, 7, ATLAS_POINT_END, 23, ATLAS_POINT_START, 0},
    {3, ATLAS_CONSTRAINT_COINCIDENT, 23, ATLAS_POINT_END, 4, ATLAS_POINT_START, 0},
    {4, ATLAS_CONSTRAINT_COINCIDENT, 4, ATLAS_POINT_END, 11, ATLAS_POINT_START, 0},
    {5, ATLAS_CONSTRAINT_HORIZONTAL, 11, 0, 11, 0, 0},
    {6, ATLAS_CONSTRAINT_VERTICAL, 7, 0, 7, 0, 0},
    {7, ATLAS_CONSTRAINT_HORIZONTAL, 23, 0, 23, 0, 0},
    {8, ATLAS_CONSTRAINT_VERTICAL, 4, 0, 4, 0, 0},
    {9, ATLAS_CONSTRAINT_COINCIDENT, 11, ATLAS_POINT_START, 0, 0, 0}};

static atlas_sketch_drag_session *begin_drag(void)
{
    atlas_sketch_drag_session *session = NULL;
    CHECK(atlas_sketch_drag_begin(drag_sketch, DRAG_ENTITIES, drag_rules, DRAG_RULES, 7, ATLAS_POINT_END,
                                  &session, NULL, 0) == ATLAS_OK);
    CHECK(session != NULL);
    return session;
}

/* Whether out is drag_sketch with its far corner at x, y. */
static int is_dragged_to(const atlas_sketch_entity *out, double x, double y)
{
    const double expected[DRAG_ENTITIES][4] = {
        {0, 0, x, 0}, {x, 0, x, y}, {x, y, 0, y}, {0, y, 0, 0}, {90, 80, 6, 0}};
    int i, k;
    for (i = 0; i < DRAG_ENTITIES; ++i) {
        if (out[i].id != drag_sketch[i].id || out[i].kind != drag_sketch[i].kind
            || out[i].construction != drag_sketch[i].construction) {
            return 0;
        }
        for (k = 0; k < 4; ++k) {
            if (!(fabs(out[i].v[k] - expected[i][k]) < 1e-3)) {
                return 0;
            }
        }
    }
    return 1;
}

static void test_drag_session(void)
{
    atlas_sketch_entity sketch[DRAG_ENTITIES], out[DRAG_ENTITIES + 1], before[DRAG_ENTITIES + 1];
    atlas_sketch_constraint rules[DRAG_RULES + 2];
    atlas_sketch_drag_session *session = NULL, *kept;
    char message[ATLAS_ERROR_MESSAGE_CAPACITY] = "stale";

    /* The caller's arrays are not needed after begin. */
    memcpy(sketch, drag_sketch, sizeof sketch);
    memcpy(rules, drag_rules, sizeof drag_rules);
    CHECK(atlas_sketch_drag_begin(sketch, DRAG_ENTITIES, rules, DRAG_RULES, 7, ATLAS_POINT_END, &session,
                                  message, sizeof message) == ATLAS_OK);
    CHECK(session != NULL && message[0] == '\0');
    memset(sketch, 0xFF, sizeof sketch);
    memset(rules, 0xFF, sizeof rules);
    memset(out, 0x55, sizeof out);
    memcpy(before, out, sizeof out);
    CHECK(atlas_sketch_drag_move(session, 50, 20, out, DRAG_ENTITIES + 1, message, sizeof message) == ATLAS_OK);
    CHECK(is_dragged_to(out, 50, 20) && message[0] == '\0');
    CHECK(memcmp(out + DRAG_ENTITIES, before + DRAG_ENTITIES, sizeof out[0]) == 0);
    CHECK(atlas_sketch_drag_move(session, 35, 45, out, DRAG_ENTITIES, NULL, 0) == ATLAS_OK);
    CHECK(is_dragged_to(out, 35, 45));

    /* Refused moves write nothing and do not move the sketch. */
    memcpy(before, out, sizeof out);
    CHECK(atlas_sketch_drag_move(NULL, 1, 1, out, DRAG_ENTITIES, message, sizeof message)
          == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(message[0] != '\0');
    CHECK(atlas_sketch_drag_move(session, 1, 1, NULL, DRAG_ENTITIES, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_drag_move(session, NAN, 1, out, DRAG_ENTITIES, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_drag_move(session, 1, INFINITY, out, DRAG_ENTITIES, NULL, 0)
          == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_drag_move(session, 70, 60, out, DRAG_ENTITIES - 1, message, sizeof message)
          == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(atlas_sketch_drag_move(session, 70, 60, out, 0, NULL, 0) == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(memcmp(out, before, sizeof out) == 0);
    /* A target that would squash the rectangle returns the last good geometry,
     * which shows that the refused moves above left no trace. */
    CHECK(atlas_sketch_drag_move(session, 35, 0, out, DRAG_ENTITIES, NULL, 0) == ATLAS_OK);
    CHECK(memcmp(out, before, sizeof out) == 0);

    /* A refused begin leaves the pointer alone. */
    kept = session;
    CHECK(atlas_sketch_drag_begin(drag_sketch, DRAG_ENTITIES, drag_rules, DRAG_RULES, 7, ATLAS_POINT_END,
                                  NULL, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_drag_begin(NULL, DRAG_ENTITIES, drag_rules, DRAG_RULES, 7, ATLAS_POINT_END,
                                  &session, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_drag_begin(drag_sketch, DRAG_ENTITIES, NULL, DRAG_RULES, 7, ATLAS_POINT_END,
                                  &session, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_drag_begin(drag_sketch, DRAG_ENTITIES, drag_rules, DRAG_RULES, 99, ATLAS_POINT_END,
                                  &session, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_drag_begin(drag_sketch, DRAG_ENTITIES, drag_rules, DRAG_RULES, 0, ATLAS_POINT_NONE,
                                  &session, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_drag_begin(drag_sketch, DRAG_ENTITIES, drag_rules, DRAG_RULES, 7, ATLAS_POINT_CENTER,
                                  &session, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    memcpy(rules, drag_rules, sizeof drag_rules);
    rules[DRAG_RULES] = (atlas_sketch_constraint){20, ATLAS_CONSTRAINT_DISTANCE, 11, 0, 11, 0, 40};
    rules[DRAG_RULES + 1] = (atlas_sketch_constraint){21, ATLAS_CONSTRAINT_DISTANCE, 23, 0, 23, 0, 41};
    CHECK(atlas_sketch_drag_begin(drag_sketch, DRAG_ENTITIES, rules, DRAG_RULES + 2, 7, ATLAS_POINT_END,
                                  &session, message, sizeof message) == ATLAS_ERROR_CONFLICT);
    CHECK(session == kept && message[0] != '\0');

    atlas_sketch_drag_destroy(session);
    atlas_sketch_drag_destroy(NULL);
}

#define DRAG_THREADS 5
#define FREE_THREADS 3

typedef struct drag_job {
    atlas_sketch_drag_session *session; /* NULL: ask for free values instead */
    double x, y; /* first target */
    int wrong;   /* only its own thread writes this */
} drag_job;

/* The top right corner is free, and so is the circle, but only the width is given
 * here, twice. */
#define OPEN_RULES (DRAG_RULES + 2)
static const uint32_t open_free[DRAG_ENTITIES] = {
    0, ATLAS_FREE_END, ATLAS_FREE_START | ATLAS_FREE_END, ATLAS_FREE_START,
    ATLAS_FREE_CENTER | ATLAS_FREE_RADIUS};

static void open_rules(atlas_sketch_constraint *rules)
{
    memcpy(rules, drag_rules, sizeof drag_rules);
    rules[DRAG_RULES] = (atlas_sketch_constraint){20, ATLAS_CONSTRAINT_DISTANCE, 11, 0, 11, 0, 45};
    rules[DRAG_RULES + 1] = (atlas_sketch_constraint){21, ATLAS_CONSTRAINT_DISTANCE, 23, 0, 23, 0, 45};
}

static void test_free_values(void)
{
    atlas_sketch_entity solved[DRAG_ENTITIES], out[DRAG_ENTITIES], out_before[DRAG_ENTITIES];
    atlas_sketch_constraint rules[OPEN_RULES];
    atlas_sketch_result expected, result, result_before;
    uint32_t solved_ids[OPEN_RULES], ids[OPEN_RULES], ids_before[OPEN_RULES];
    uint32_t parts[DRAG_ENTITIES + 1], parts_before[DRAG_ENTITIES + 1];
    char message[ATLAS_ERROR_MESSAGE_CAPACITY] = "stale";

    /* The same answer as a plain solve, and the flags besides. */
    open_rules(rules);
    memset(ids, 0x55, sizeof ids);
    memset(solved_ids, 0x55, sizeof solved_ids);
    memset(parts, 0x55, sizeof parts);
    CHECK(atlas_sketch_solve(drag_sketch, DRAG_ENTITIES, rules, OPEN_RULES, NULL, solved, solved_ids, &expected,
                             NULL, 0) == ATLAS_OK);
    CHECK(atlas_sketch_analyze(drag_sketch, DRAG_ENTITIES, rules, OPEN_RULES, out, parts, DRAG_ENTITIES + 1, ids,
                               &result, message, sizeof message) == ATLAS_OK);
    CHECK(message[0] == '\0');
    CHECK(memcmp(out, solved, sizeof out) == 0 && memcmp(ids, solved_ids, sizeof ids) == 0);
    CHECK(fabs(out[1].v[0] - 45) < 1e-6);
    CHECK(result.degrees_of_freedom == 4 && expected.degrees_of_freedom == 4);
    CHECK(result.constraint_count == 1 && expected.constraint_count == 1);
    CHECK(memcmp(parts, open_free, sizeof open_free) == 0);
    CHECK(parts[DRAG_ENTITIES] == 0x55555555u);

    /* Refused calls write nothing. */
    memset(out, 0x55, sizeof out);
    memset(ids, 0x55, sizeof ids);
    memset(parts, 0x55, sizeof parts);
    memset(&result, 0x55, sizeof result);
    memcpy(out_before, out, sizeof out);
    memcpy(ids_before, ids, sizeof ids);
    memcpy(parts_before, parts, sizeof parts);
    memcpy(&result_before, &result, sizeof result);
    CHECK(atlas_sketch_analyze(drag_sketch, DRAG_ENTITIES, rules, OPEN_RULES, out, NULL, DRAG_ENTITIES, ids,
                               &result, message, sizeof message) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(message[0] != '\0');
    CHECK(atlas_sketch_analyze(drag_sketch, DRAG_ENTITIES, rules, OPEN_RULES, out, parts, DRAG_ENTITIES - 1, ids,
                               &result, message, sizeof message) == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(atlas_sketch_analyze(drag_sketch, DRAG_ENTITIES, rules, OPEN_RULES, out, parts, 0, ids, &result, NULL, 0)
          == ATLAS_ERROR_BUFFER_TOO_SMALL);
    CHECK(atlas_sketch_analyze(drag_sketch, DRAG_ENTITIES, rules, OPEN_RULES, NULL, parts, DRAG_ENTITIES, ids,
                               &result, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_analyze(drag_sketch, DRAG_ENTITIES, rules, OPEN_RULES, out, parts, DRAG_ENTITIES, NULL,
                               &result, NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_analyze(drag_sketch, DRAG_ENTITIES, rules, OPEN_RULES, out, parts, DRAG_ENTITIES, ids, NULL,
                               NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(atlas_sketch_analyze(NULL, DRAG_ENTITIES, rules, OPEN_RULES, out, parts, DRAG_ENTITIES, ids, &result,
                               NULL, 0) == ATLAS_ERROR_INVALID_ARGUMENT);
    CHECK(memcmp(&result, &result_before, sizeof result) == 0 && memcmp(ids, ids_before, sizeof ids) == 0);

    /* A contradiction names its constraints, as in a plain solve. */
    rules[DRAG_RULES + 1].value = 46;
    CHECK(atlas_sketch_analyze(drag_sketch, DRAG_ENTITIES, rules, OPEN_RULES, out, parts, DRAG_ENTITIES, ids,
                               &result, NULL, 0) == ATLAS_ERROR_CONFLICT);
    CHECK(result.constraint_count > 0);
    CHECK(memcmp(out, out_before, sizeof out) == 0 && memcmp(parts, parts_before, sizeof parts) == 0);

    CHECK(atlas_sketch_analyze(NULL, 0, NULL, 0, NULL, NULL, 0, NULL, &result, NULL, 0) == ATLAS_OK);
    CHECK(result.degrees_of_freedom == 0 && result.constraint_count == 0);
}

/* Free values of a sketch of its own: this thread's width, and the height too in
 * every second round. */
static void analyze_many(drag_job *job)
{
    atlas_sketch_constraint rules[OPEN_RULES];
    atlas_sketch_entity out[DRAG_ENTITIES];
    atlas_sketch_result result;
    uint32_t ids[OPEN_RULES], parts[DRAG_ENTITIES];
    int i;
    open_rules(rules);
    rules[DRAG_RULES].value = job->x;
    for (i = 0; i < 100; ++i) {
        static const uint32_t fixed_free[DRAG_ENTITIES] = {0, 0, 0, 0, ATLAS_FREE_CENTER | ATLAS_FREE_RADIUS};
        const int fixed = i % 2;
        const double height = fixed ? job->y : 30;
        rules[DRAG_RULES + 1] = (atlas_sketch_constraint){21, ATLAS_CONSTRAINT_DISTANCE, 7, 0, 7, 0, job->y};
        if (atlas_sketch_analyze(drag_sketch, DRAG_ENTITIES, rules, DRAG_RULES + 1 + (uint64_t)fixed, out, parts,
                                 DRAG_ENTITIES, ids, &result, NULL, 0) != ATLAS_OK
            || result.degrees_of_freedom != (fixed ? 3 : 4) || result.constraint_count != 0
            || memcmp(parts, fixed ? fixed_free : open_free, sizeof parts) != 0
            || !is_dragged_to(out, job->x, height)) {
            ++job->wrong;
        }
    }
}

static void drag_many(drag_job *job)
{
    atlas_sketch_entity out[DRAG_ENTITIES];
    int i;
    for (i = 0; i < 200; ++i) {
        const double x = job->x + i % 7, y = job->y + i % 5;
        if (atlas_sketch_drag_move(job->session, x, y, out, DRAG_ENTITIES, NULL, 0) != ATLAS_OK
            || !is_dragged_to(out, x, y)) {
            ++job->wrong;
        }
    }
}

static void run_job(drag_job *job)
{
    if (job->session != NULL) {
        drag_many(job);
    } else {
        analyze_many(job);
    }
}

#ifdef _WIN32
typedef HANDLE thread_handle;
static DWORD WINAPI drag_thread(LPVOID job)
{
    run_job(job);
    return 0;
}
static int start_thread(thread_handle *thread, drag_job *job)
{
    *thread = CreateThread(NULL, 0, drag_thread, job, 0, NULL);
    return *thread != NULL;
}
static void join_thread(thread_handle thread)
{
    WaitForSingleObject(thread, INFINITE);
    CloseHandle(thread);
}
#else
typedef pthread_t thread_handle;
static void *drag_thread(void *job)
{
    run_job(job);
    return NULL;
}
static int start_thread(thread_handle *thread, drag_job *job)
{
    return pthread_create(thread, NULL, drag_thread, job) == 0;
}
static void join_thread(thread_handle thread)
{
    pthread_join(thread, NULL);
}
#endif

/* The first two threads share one session and the next ones have their own. The
 * last ones ask for free values meanwhile. */
static void test_concurrent_calls(void)
{
    drag_job jobs[DRAG_THREADS + FREE_THREADS];
    thread_handle threads[DRAG_THREADS + FREE_THREADS];
    int started[DRAG_THREADS + FREE_THREADS];
    int i;
    for (i = 0; i < DRAG_THREADS + FREE_THREADS; ++i) {
        jobs[i].session = i >= DRAG_THREADS ? NULL : i == 1 ? jobs[0].session : begin_drag();
        jobs[i].x = 20 + 15 * i;
        jobs[i].y = 130 - 15 * i;
        jobs[i].wrong = 0;
    }
    for (i = 0; i < DRAG_THREADS + FREE_THREADS; ++i) {
        started[i] = start_thread(&threads[i], &jobs[i]);
        CHECK(started[i]);
    }
    for (i = 0; i < DRAG_THREADS + FREE_THREADS; ++i) {
        if (started[i]) {
            join_thread(threads[i]);
        }
        CHECK(jobs[i].wrong == 0);
    }
    for (i = 0; i < DRAG_THREADS; ++i) {
        if (i != 1) {
            atlas_sketch_drag_destroy(jobs[i].session);
        }
    }
}

int main(void)
{
    char message[ATLAS_ERROR_MESSAGE_CAPACITY] = "stale";
    atlas_model *model = NULL;
    atlas_model *reopened = NULL;
    mesh_copy first, again, second;
    char *text = NULL;
    char *kept = NULL;
    size_t size = 0, kept_size = 0;

    remove_utf8(STAGED);
    CHECK(atlas_abi_version() == ATLAS_ABI_VERSION);

    CHECK(atlas_model_create_drilled_box(&model, message, sizeof message) == ATLAS_OK);
    CHECK(model != NULL && message[0] == '\0');
    if (model == NULL || !copy_mesh(model, &first)) {
        fprintf(stderr, "cannot continue: %s\n", message);
        return EXIT_FAILURE;
    }
    check_mesh(&first);
    test_arguments(model);
    test_foreign_file(model);

    /* Export to a non-ASCII name; a second export must not touch the file. */
    CHECK(atlas_model_export_step(model, STAGED, message, sizeof message) == ATLAS_OK);
    text = read_file(STAGED, &size);
    CHECK(text != NULL && size > 0);
    rejects_export(model, STAGED, ATLAS_ERROR_PATH_EXISTS);
    kept = read_file(STAGED, &kept_size);
    CHECK(text && kept && size == kept_size && memcmp(text, kept, size) == 0);
    if (text != NULL) {
        test_bad_files(model, text, size);
    }

    /* None of those failures changed the model. */
    if (copy_mesh(model, &again)) {
        CHECK(same_mesh(&first, &again));
        free_mesh(&again);
    }

    /* The reopened model and the copied arrays outlive the original. */
    CHECK(atlas_model_open_step(STAGED, &reopened, NULL, 0) == ATLAS_OK);
    atlas_model_destroy(model);
    remove_utf8(STAGED);
    check_mesh(&first);
    if (reopened != NULL && copy_mesh(reopened, &second)) {
        check_mesh(&second);
        CHECK(second.info.revision > first.info.revision && first.info.revision > 0);
        CHECK(second.info.triangle_count == first.info.triangle_count);
        /* A reopened model is a full model. */
        CHECK(atlas_model_export_step(reopened, STAGED, message, sizeof message) == ATLAS_OK);
        printf("volume=%.6f faces=%u vertices=%u triangles=%u\n", second.info.volume_mm3,
               (unsigned)second.info.face_count, (unsigned)second.info.vertex_count,
               (unsigned)second.info.triangle_count);
        free_mesh(&second);
    }
    atlas_model_destroy(reopened);
    remove_utf8(STAGED);
    test_drawn_part();
    test_imported_part();
    test_drag_session();
    test_free_values();
    test_concurrent_calls();

    free_mesh(&first);
    free(text);
    free(kept);
    if (failures != 0) {
        fprintf(stderr, "%d check(s) failed\n", failures);
        return EXIT_FAILURE;
    }
    puts("bridge: all checks passed");
    return EXIT_SUCCESS;
}
