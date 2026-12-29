// Sofitree's scanner and treemap painter.
#ifndef CSCAN_H
#define CSCAN_H
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

#define SF_NONE UINT32_MAX

enum { SF_FILE = 0, SF_DIR = 1, SF_OTHER = 2 };

enum {
    SF_UNREADABLE = 1,   // folder we were not allowed to open, or chose to skip
    SF_MOUNT      = 2,   // another disk is attached here; not followed
    SF_HARDLINK   = 4,   // extra name for a file already counted elsewhere
    SF_REMOVED    = 8,   // moved to the Trash since the scan
};

typedef struct {
    uint64_t size;       // bytes on disk; for a folder, everything inside it
    uint64_t fileid;
    uint32_t parent;
    uint32_t first;      // children are order[first ..< first + count]
    uint32_t count;
    uint32_t files;      // files in here, all levels down
    uint32_t name;       // offset into the names block
    uint16_t name_len;
    uint8_t  kind;
    uint8_t  flags;
} sf_node;

typedef struct sf_scan sf_scan;

// Scanning. sf_run blocks; call it off the main thread. The progress getters
// and sf_cancel may be called from any thread meanwhile.
sf_scan *sf_create(const char *root, int threads);
void     sf_skip(sf_scan *s, const char *path);
bool     sf_run(sf_scan *s);           // false: root unreadable, or cancelled
void     sf_cancel(sf_scan *s);
void     sf_free(sf_scan *s);
uint64_t sf_progress_items(sf_scan *s);
uint64_t sf_progress_bytes(sf_scan *s);
int      sf_error(sf_scan *s);         // errno for the root, 0 if fine

// Reading the result. Node 0 is the scanned folder.
const sf_node *sf_get(sf_scan *s, uint32_t i);
const char    *sf_name(sf_scan *s, uint32_t i);
uint32_t       sf_child(sf_scan *s, uint32_t dir, uint32_t nth);  // biggest first
uint32_t       sf_node_count(sf_scan *s);
uint32_t       sf_unreadable(sf_scan *s);
size_t         sf_path(sf_scan *s, uint32_t i, char *buf, size_t cap);  // 0: too long
bool           sf_unchanged(sf_scan *s, uint32_t i);  // same item still at that path?
void           sf_remove(sf_scan *s, uint32_t i);
uint32_t       sf_largest(sf_scan *s, uint32_t *out, uint32_t max);  // biggest files first; returns how many

// File type groups, used for colours.
enum { SF_CAT_FOLDER, SF_CAT_VIDEO, SF_CAT_IMAGE, SF_CAT_AUDIO, SF_CAT_ARCHIVE,
       SF_CAT_DOCUMENT, SF_CAT_CODE, SF_CAT_PROGRAM, SF_CAT_DATA, SF_CAT_OTHER,
       SF_CAT_COUNT };
int sf_category(sf_scan *s, uint32_t i);

// Treemap.
typedef struct { uint32_t node; uint16_t depth; uint8_t header; uint8_t pad;
                 float x, y, w, h; } sf_rect;
typedef struct {
    int width, height;          // pixels
    uint32_t *pixels;           // 0xAARRGGBB
    uint32_t *ids;              // node under each pixel
    sf_rect *rects; size_t nrects, caprects;
} sf_map;
// scale: pixels per point. palette: SF_CAT_COUNT entries of 0xRRGGBB.
sf_map *sf_render(sf_scan *s, uint32_t root, int w, int h, float scale,
                  const uint32_t *palette, uint32_t header_rgb, uint32_t line_rgb);
void sf_map_free(sf_map *m);
const sf_rect *sf_map_find(sf_scan *s, sf_map *m, uint32_t node);  // or nearest parent drawn
#endif
