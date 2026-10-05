#pragma once
#ifdef __cplusplus
extern "C" {
#endif
typedef struct { double x; double y; } CCPoint;
typedef void* CCPaths;
CCPaths cc_create(void);
void cc_free(CCPaths p);
void cc_add(CCPaths p, const CCPoint* points, int count);
int cc_count(CCPaths p);
int cc_size(CCPaths p, int index);
CCPoint cc_point(CCPaths p, int index, int vertex);
CCPaths cc_boolean(CCPaths subject, CCPaths clip, int operation);
CCPaths cc_offset(CCPaths paths, double delta, int open);
double cc_area(CCPaths paths);
int cc_ok(CCPaths paths);
#ifdef __cplusplus
}
#endif
