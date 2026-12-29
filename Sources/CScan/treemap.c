// Squarified treemap with cushion shading (Bruls et al.; van Wijk & van de Wetering).
// Alongside the picture it fills an id per pixel, so finding what is under the
// mouse is a single lookup.
#include "cscan.h"
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

// ---- File type groups ----

typedef struct { uint64_t ext; uint8_t cat; } extcat;
static extcat table[256];
static int ntable;

static uint64_t pack(const char *p, size_t n) {
    uint64_t v = 0;
    for (size_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)p[i];
        if (c >= 'A' && c <= 'Z') c += 32;
        v = v << 8 | c;
    }
    return v;
}
static int by_ext(const void *a, const void *b) {
    uint64_t x = ((const extcat *)a)->ext, y = ((const extcat *)b)->ext;
    return x < y ? -1 : x > y;
}
static void build_table(void *unused) {
    (void)unused;
    static const struct { int cat; const char *list; } groups[] = {
        { SF_CAT_VIDEO, "mp4 mov mkv avi m4v webm wmv flv mpg mpeg m2ts braw r3d prproj" },
        { SF_CAT_IMAGE, "jpg jpeg png gif heic heif tif tiff bmp webp svg raw raf cr2 cr3 nef arw dng psd ai icns ico xcf afphoto car" },
        { SF_CAT_AUDIO, "mp3 m4a aac wav aif aiff flac ogg opus caf mid alac" },
        { SF_CAT_ARCHIVE, "zip rar 7z gz tgz bz2 xz zst tar dmg pkg iso ipa apk jar whl xip sparseimage sparsebundle img cpio asar" },
        { SF_CAT_DOCUMENT, "pdf doc docx xls xlsx ppt pptx pages numbers key txt rtf md epub mobi csv odt html htm tex" },
        { SF_CAT_CODE, "c h cc cpp hpp m mm swift py pyc pyi js mjs cjs ts mts cts jsx tsx css scss json yaml yml toml xml rb go rs java kt php sh map lock ipynb wasm" },
        { SF_CAT_PROGRAM, "app dylib so a o framework bundle exe dll node kext swiftmodule appex dyld nib metallib" },
        { SF_CAT_DATA, "db sqlite sqlite3 log bin dat cache data pack idx db-wal wal ldb parquet npy npz pt pth onnx gguf mlmodel weights bak qcow2 vmdk vdi raw" },
    };
    for (size_t g = 0; g < sizeof groups / sizeof *groups; g++) {
        const char *p = groups[g].list;
        while (*p) {
            size_t n = strcspn(p, " ");
            if (n <= 8 && ntable < 256) table[ntable++] = (extcat){ pack(p, n), (uint8_t)groups[g].cat };
            p += n; while (*p == ' ') p++;
        }
    }
    qsort(table, ntable, sizeof *table, by_ext);
}

static bool ends(sf_scan *s, uint32_t i, const char *tail) {
    size_t n = sf_get(s, i)->name_len, t = strlen(tail);
    return n >= t && !memcmp(sf_name(s, i) + n - t, tail, t);
}
// Mac programs have no extension; go by the folder they sit in.
static bool is_binary(sf_scan *s, uint32_t i) {
    if (memchr(sf_name(s, i), '.', sf_get(s, i)->name_len)) return false;
    uint32_t up = sf_get(s, i)->parent;
    if (up == SF_NONE) return false;
    if (!strcmp(sf_name(s, up), "MacOS") || !strcmp(sf_name(s, up), "bin")) return true;
    for (int k = 0; k < 3 && up != SF_NONE; k++, up = sf_get(s, up)->parent)
        if (ends(s, up, ".framework")) return true;
    return false;
}

int sf_category(sf_scan *s, uint32_t i) {
    static dispatch_once_t once;
    dispatch_once_f(&once, NULL, build_table);
    const sf_node *n = sf_get(s, i);
    if (n->kind == SF_DIR) return SF_CAT_FOLDER;
    if (is_binary(s, i)) return SF_CAT_PROGRAM;
    const char *name = sf_name(s, i);
    for (int k = n->name_len - 1; k > 0 && n->name_len - k <= 9; k--) {
        if (name[k] != '.') continue;
        extcat key = { pack(name + k + 1, n->name_len - k - 1), 0 };
        const extcat *hit = bsearch(&key, table, ntable, sizeof *table, by_ext);
        return hit ? hit->cat : SF_CAT_OTHER;
    }
    return SF_CAT_OTHER;
}

// ---- Layout and painting ----

typedef struct {
    sf_scan *s;
    sf_map *m;
    float scale;
    const uint32_t *palette;
    uint32_t header_rgb, line_rgb;
} painter;

typedef struct { double x1, x2, y1, y2; } surface;   // slope terms of the cushion

static inline int px(double v, int max) {
    int i = (int)floor(v + 0.5);
    return i < 0 ? 0 : i > max ? max : i;
}

static void flat(painter *p, uint32_t id, double x, double y, double w, double h, uint32_t rgb) {
    int x0 = px(x, p->m->width), x1 = px(x + w, p->m->width);
    int y0 = px(y, p->m->height), y1 = px(y + h, p->m->height);
    for (int r = y0; r < y1; r++) {
        uint32_t *out = p->m->pixels + (size_t)r * p->m->width;
        uint32_t *ids = p->m->ids + (size_t)r * p->m->width;
        for (int c = x0; c < x1; c++) { out[c] = 0xFF000000u | rgb; ids[c] = id; }
    }
}

static void cushion(painter *p, uint32_t id, int cat, double x, double y, double w, double h, surface f) {
    int x0 = px(x, p->m->width), x1 = px(x + w, p->m->width);
    int y0 = px(y, p->m->height), y1 = px(y + h, p->m->height);
    uint32_t rgb = p->palette[cat];
    float R = (rgb >> 16) & 255, G = (rgb >> 8) & 255, B = rgb & 255;
    for (int r = y0; r < y1; r++) {
        uint32_t *out = p->m->pixels + (size_t)r * p->m->width;
        uint32_t *ids = p->m->ids + (size_t)r * p->m->width;
        float ny = -(float)(2 * f.y2 * (r + 0.5) + f.y1);
        for (int c = x0; c < x1; c++) {
            float nx = -(float)(2 * f.x2 * (c + 0.5) + f.x1);
            float cosa = (nx * 0.09759f + ny * 0.19518f + 0.9759f) / sqrtf(nx * nx + ny * ny + 1);
            float k = 0.42f + 0.62f * (cosa > 0 ? cosa : 0);
            float rr = R * k, gg = G * k, bb = B * k;
            out[c] = 0xFF000000u | (uint32_t)(rr > 255 ? 255 : rr) << 16 |
                     (uint32_t)(gg > 255 ? 255 : gg) << 8 | (uint32_t)(bb > 255 ? 255 : bb);
            ids[c] = id;
        }
    }
}

static surface ridge(surface f, double x, double y, double w, double h, double height) {
    if (w > 0) { f.x1 += 4 * height * (2 * x + w) / w; f.x2 -= 4 * height / w; }
    if (h > 0) { f.y1 += 4 * height * (2 * y + h) / h; f.y2 -= 4 * height / h; }
    return f;
}

static void add_rect(painter *p, uint32_t node, int depth, bool header,
                     double x, double y, double w, double h) {
    sf_map *m = p->m;
    if (m->nrects == m->caprects) {
        m->caprects = m->caprects ? m->caprects * 2 : 8192;
        m->rects = realloc(m->rects, m->caprects * sizeof *m->rects);
        if (!m->rects) abort();
    }
    m->rects[m->nrects++] = (sf_rect){ node, (uint16_t)depth, header, 0,
                                       (float)x, (float)y, (float)w, (float)h };
}

// The type of the biggest file inside, for folders too small to open up.
static int main_category(sf_scan *s, uint32_t i) {
    while (sf_get(s, i)->kind == SF_DIR && sf_get(s, i)->count) i = sf_child(s, i, 0);
    return sf_category(s, i);
}

static void lay(painter *p, uint32_t i, double x, double y, double w, double h,
                surface f, double height, int depth) {
    if (px(x, p->m->width) == px(x + w, p->m->width) ||
        px(y, p->m->height) == px(y + h, p->m->height)) return;
    const sf_node *n = sf_get(p->s, i);
    bool big = w >= 2 && h >= 2;

    if (n->kind != SF_DIR || !n->count || !big || w * h < 12 || depth > 200) {
        if (big) add_rect(p, i, depth, false, x, y, w, h);
        cushion(p, i, main_category(p->s, i), x, y, w, h, f);
        return;
    }

    float k = p->scale;
    bool header = depth > 0 && depth <= 6 && w > 64 * k && h > 40 * k;
    // A folder that is nearly all of its parent (App ▸ Contents) needs no strip of its own.
    if (header && depth > 1 && n->size >= sf_get(p->s, n->parent)->size / 100 * 97) header = false;
    add_rect(p, i, depth, header, x, y, w, h);
    if (header) {
        double top = 16 * k;
        flat(p, i, x, y, w, h, p->line_rgb);
        flat(p, i, x + k, y + k, w - 2 * k, top - k, p->header_rgb);
        x += k; y += top; w -= 2 * k; h -= top + k;
        f = (surface){ 0 };             // shading starts afresh inside a frame
        height = 0.36;
    }

    double left = (double)n->size;
    uint32_t c = 0;
    while (c < n->count && left > 0 && w > 0 && h > 0) {
        double per = w * h / left;      // pixels per byte in what remains
        double first = (double)sf_get(p->s, sf_child(p->s, i, c))->size;
        if (first <= 0) break;
        if (first * per < 0.25) {       // all the rest is dust: one tile for the folder
            cushion(p, i, main_category(p->s, sf_child(p->s, i, c)), x, y, w, h,
                    ridge(f, x, y, w, h, height));
            return;
        }
        double side = w < h ? w : h, sum = 0, worst = INFINITY;
        uint32_t end = c;
        while (end < n->count) {
            double a = (double)sf_get(p->s, sf_child(p->s, i, end))->size * per;
            if (a <= 0) break;
            double t = sum + a, mx = first * per, sq = side * side;
            double ratio = fmax(sq * mx / (t * t), t * t / (sq * a));
            if (ratio > worst) break;
            worst = ratio; sum = t; end++;
        }
        double thick = sum / side, at = 0;
        for (uint32_t q = c; q < end; q++) {
            uint32_t kid = sf_child(p->s, i, q);
            double size = (double)sf_get(p->s, kid)->size, len = size * per / thick;
            double rx = w < h ? x + at : x, ry = w < h ? y : y + at;
            double rw = w < h ? len : thick, rh = w < h ? thick : len;
            lay(p, kid, rx, ry, rw, rh, ridge(f, rx, ry, rw, rh, height), height * 0.75, depth + 1);
            at += len;
            left -= size;
        }
        if (w < h) { y += thick; h -= thick; } else { x += thick; w -= thick; }
        c = end;
    }
}

sf_map *sf_render(sf_scan *s, uint32_t root, int w, int h, float scale,
                  const uint32_t *palette, uint32_t header_rgb, uint32_t line_rgb) {
    sf_map *m = calloc(1, sizeof *m);
    m->width = w; m->height = h;
    size_t n = (size_t)w * h;
    m->pixels = malloc(n * 4);
    m->ids = malloc(n * 4);
    if (!m->pixels || !m->ids) abort();
    painter p = { s, m, scale, palette, header_rgb, line_rgb };
    flat(&p, root, 0, 0, w, h, line_rgb);
    if (sf_get(s, root)->size) lay(&p, root, 0, 0, w, h, (surface){ 0 }, 0.36, 0);
    return m;
}

void sf_map_free(sf_map *m) {
    if (!m) return;
    free(m->pixels); free(m->ids); free(m->rects); free(m);
}

const sf_rect *sf_map_find(sf_scan *s, sf_map *m, uint32_t node) {
    for (uint32_t n = node; n != SF_NONE; n = sf_get(s, n)->parent)
        for (size_t i = 0; i < m->nrects; i++)
            if (m->rects[i].node == n) return &m->rects[i];
    return NULL;
}
