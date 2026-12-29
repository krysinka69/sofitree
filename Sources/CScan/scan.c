// Parallel folder scanner built on getattrlistbulk(2), which returns names and
// sizes for many entries per call, so files never need a stat() of their own.
#include "cscan.h"
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <dispatch/dispatch.h>
#include <sys/attr.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/vnode.h>

#define MAX_NODES   (1u << 27)          // address space only; memory is used as filled
#define MAX_NAMES   (UINT32_MAX - 4096ull)
#define BULK_BUF    (256 * 1024)
#define PATH_CAP    (64 * 1024)
#define MAX_SKIPS   64

typedef struct { uint64_t fileid; uint32_t dev, node; } hardlink;

struct sf_scan {
    char *root;
    int threads;
    sf_node *nodes;
    uint32_t *order;
    char *names;
    _Atomic uint32_t nnodes;
    _Atomic uint64_t nnames;
    _Atomic uint64_t bytes;
    _Atomic uint32_t unreadable;
    _Atomic bool cancel, full;
    int error;

    pthread_mutex_t lock;
    pthread_cond_t wake;
    uint32_t *stack; size_t nstack, capstack;
    size_t pending;                     // folders queued or being read

    pthread_mutex_t link_lock;
    hardlink *links; size_t nlinks, caplinks;

    char *skips[MAX_SKIPS]; int nskips;
};

sf_scan *sf_create(const char *root, int threads) {
    sf_scan *s = calloc(1, sizeof *s);
    s->root = strdup(root);
    size_t n = strlen(s->root);
    while (n > 1 && s->root[n - 1] == '/') s->root[--n] = 0;
    s->threads = threads > 0 ? threads : (int)sysconf(_SC_NPROCESSORS_ONLN);
    int prot = PROT_READ | PROT_WRITE, fl = MAP_PRIVATE | MAP_ANON | MAP_NORESERVE;
    s->nodes = mmap(NULL, (size_t)MAX_NODES * sizeof(sf_node), prot, fl, -1, 0);
    s->order = mmap(NULL, (size_t)MAX_NODES * sizeof(uint32_t), prot, fl, -1, 0);
    s->names = mmap(NULL, MAX_NAMES, prot, fl, -1, 0);
    if (s->nodes == MAP_FAILED || s->order == MAP_FAILED || s->names == MAP_FAILED) abort();
    pthread_mutex_init(&s->lock, NULL);
    pthread_mutex_init(&s->link_lock, NULL);
    pthread_cond_init(&s->wake, NULL);
    return s;
}

void sf_free(sf_scan *s) {
    if (!s) return;
    munmap(s->nodes, (size_t)MAX_NODES * sizeof(sf_node));
    munmap(s->order, (size_t)MAX_NODES * sizeof(uint32_t));
    munmap(s->names, MAX_NAMES);
    for (int i = 0; i < s->nskips; i++) free(s->skips[i]);
    free(s->stack); free(s->links); free(s->root);
    pthread_mutex_destroy(&s->lock);
    pthread_mutex_destroy(&s->link_lock);
    pthread_cond_destroy(&s->wake);
    free(s);
}

void sf_skip(sf_scan *s, const char *path) {
    if (s->nskips < MAX_SKIPS) s->skips[s->nskips++] = strdup(path);
}

void sf_cancel(sf_scan *s) {
    atomic_store(&s->cancel, true);
    pthread_mutex_lock(&s->lock);
    pthread_cond_broadcast(&s->wake);
    pthread_mutex_unlock(&s->lock);
}

uint64_t sf_progress_items(sf_scan *s) { return atomic_load(&s->nnodes); }
uint64_t sf_progress_bytes(sf_scan *s) { return atomic_load(&s->bytes); }
int sf_error(sf_scan *s) { return s->error; }
const sf_node *sf_get(sf_scan *s, uint32_t i) { return &s->nodes[i]; }
const char *sf_name(sf_scan *s, uint32_t i) { return s->names + s->nodes[i].name; }
uint32_t sf_child(sf_scan *s, uint32_t d, uint32_t n) { return s->order[s->nodes[d].first + n]; }
uint32_t sf_node_count(sf_scan *s) { return atomic_load(&s->nnodes); }
uint32_t sf_unreadable(sf_scan *s) { return atomic_load(&s->unreadable); }

size_t sf_path(sf_scan *s, uint32_t i, char *buf, size_t cap) {
    size_t len = strlen(s->root);
    if (len == 1) len = 0;              // "/" adds its own separator below
    size_t rootlen = len;
    for (uint32_t n = i; n != 0; n = s->nodes[n].parent) len += 1 + s->nodes[n].name_len;
    if (len + 2 > cap) return 0;
    size_t at = len;
    buf[at] = 0;
    for (uint32_t n = i; n != 0; n = s->nodes[n].parent) {
        at -= s->nodes[n].name_len;
        memcpy(buf + at, s->names + s->nodes[n].name, s->nodes[n].name_len);
        buf[--at] = '/';
    }
    memcpy(buf, s->root, rootlen);
    if (len == 0) { buf[0] = '/'; buf[1] = 0; len = 1; }
    return len;
}

// open() refuses paths over PATH_MAX, so walk very deep ones in pieces.
static int open_dir(char *path, size_t len) {
    const int flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC;
    if (len < PATH_MAX) return open(path, flags);
    int at = AT_FDCWD;
    char *p = path, *end = path + len;
    while ((size_t)(end - p) >= PATH_MAX) {
        char *cut = p + PATH_MAX - 1;
        while (cut > p && *cut != '/') cut--;
        if (cut == p) { if (at >= 0) close(at); errno = ENAMETOOLONG; return -1; }
        *cut = 0;
        int next = openat(at, p, flags);
        *cut = '/';
        int e = errno;
        if (at >= 0) close(at);
        if (next < 0) { errno = e; return -1; }
        at = next;
        p = cut + 1;
    }
    int fd = openat(at, p, flags), e = errno;
    if (at >= 0) close(at);
    errno = e;
    return fd;
}

typedef struct {
    sf_node *kids; size_t nkids, capkids;
    char *names; size_t nnames, capnames;
    hardlink *links; size_t nlinks, caplinks;    // node = index into kids until placed
    uint32_t *dirs; size_t capdirs;
    char *buf, *path;
} worker;

#define GROW(ptr, n, cap, need) do { if ((n) + (need) > (cap)) { \
    (cap) = ((n) + (need)) * 2; (ptr) = realloc((ptr), (cap) * sizeof *(ptr)); \
    if (!(ptr)) abort(); } } while (0)

#define TAKE(var) do { memcpy(&(var), f, sizeof(var)); f += sizeof(var); } while (0)

static void read_dir(sf_scan *s, worker *w, uint32_t dir) {
    size_t len = sf_path(s, dir, w->path, PATH_CAP);
    bool skipped = false;
    for (int i = 0; i < s->nskips && !skipped; i++) skipped = !strcmp(s->skips[i], w->path);
    int fd = (len && !skipped) ? open_dir(w->path, len) : -1;
    if (fd < 0) {
        if (dir == 0) s->error = errno ? errno : EIO;
        s->nodes[dir].flags |= SF_UNREADABLE;
        atomic_fetch_add_explicit(&s->unreadable, 1, memory_order_relaxed);
        return;
    }

    struct attrlist al = {
        .bitmapcount = ATTR_BIT_MAP_COUNT,
        .commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_ERROR | ATTR_CMN_NAME |
                      ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_FILEID,
        .dirattr = ATTR_DIR_MOUNTSTATUS,
        .fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE,
    };
    w->nkids = w->nnames = w->nlinks = 0;
    uint64_t bytes = 0;

    while (!atomic_load_explicit(&s->cancel, memory_order_relaxed)) {
        int n = getattrlistbulk(fd, &al, w->buf, BULK_BUF, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) {                      // keep whatever we already read
            s->nodes[dir].flags |= SF_UNREADABLE;
            atomic_fetch_add_explicit(&s->unreadable, 1, memory_order_relaxed);
        }
        if (n <= 0) break;
        char *entry = w->buf;
        for (int i = 0; i < n; i++) {
            char *f = entry;
            uint32_t elen, err = 0, dev = 0, type = 0, mnt = 0, nlink = 1;
            uint64_t fileid = 0; int64_t alloc = 0;
            attribute_set_t got;
            const char *name = NULL; uint32_t name_len = 0;
            TAKE(elen); TAKE(got);
            if (got.commonattr & ATTR_CMN_ERROR) TAKE(err);
            if (got.commonattr & ATTR_CMN_NAME) {
                attrreference_t r; char *base = f;
                TAKE(r);
                name = base + r.attr_dataoffset;
                name_len = r.attr_length ? r.attr_length - 1 : 0;
            }
            if (got.commonattr & ATTR_CMN_DEVID) TAKE(dev);
            if (got.commonattr & ATTR_CMN_OBJTYPE) TAKE(type);
            if (got.commonattr & ATTR_CMN_FILEID) TAKE(fileid);
            if (got.dirattr & ATTR_DIR_MOUNTSTATUS) TAKE(mnt);
            if (got.fileattr & ATTR_FILE_LINKCOUNT) TAKE(nlink);
            if (got.fileattr & ATTR_FILE_ALLOCSIZE) TAKE(alloc);
            entry += elen;
            if (!name || !name_len) continue;

            sf_node k = { .fileid = fileid, .parent = dir, .name_len = (uint16_t)name_len };
            if (type == VDIR) {
                k.kind = SF_DIR;
                if (mnt & (DIR_MNTSTATUS_MNTPOINT | DIR_MNTSTATUS_TRIGGER)) k.flags = SF_MOUNT;
            } else {
                k.kind = type == VREG ? SF_FILE : SF_OTHER;
                k.size = alloc > 0 ? (uint64_t)alloc : 0;
                k.files = 1;
                bytes += k.size;
                if (nlink > 1 && type == VREG) {
                    GROW(w->links, w->nlinks, w->caplinks, 1);
                    w->links[w->nlinks++] = (hardlink){ fileid, dev, (uint32_t)w->nkids };
                }
            }
            GROW(w->names, w->nnames, w->capnames, name_len + 1);
            k.name = (uint32_t)w->nnames;
            memcpy(w->names + w->nnames, name, name_len);
            w->names[w->nnames + name_len] = 0;
            w->nnames += name_len + 1;
            GROW(w->kids, w->nkids, w->capkids, 1);
            w->kids[w->nkids++] = k;
        }
    }
    close(fd);
    if (!w->nkids) return;

    // Claim one run of nodes, so a folder's children always sit together and
    // always come after the folder itself.
    uint64_t name0 = atomic_fetch_add(&s->nnames, w->nnames);
    uint32_t node0 = atomic_load(&s->nnodes);
    do {
        if ((uint64_t)node0 + w->nkids > MAX_NODES || name0 + w->nnames > MAX_NAMES) {
            atomic_store(&s->full, true);
            sf_cancel(s);
            return;
        }
    } while (!atomic_compare_exchange_weak(&s->nnodes, &node0, node0 + (uint32_t)w->nkids));
    memcpy(s->names + name0, w->names, w->nnames);
    GROW(w->dirs, 0, w->capdirs, w->nkids);
    size_t nd = 0;
    for (size_t i = 0; i < w->nkids; i++) {
        w->kids[i].name += (uint32_t)name0;
        if (w->kids[i].kind == SF_DIR && !w->kids[i].flags) w->dirs[nd++] = node0 + (uint32_t)i;
    }
    memcpy(s->nodes + node0, w->kids, w->nkids * sizeof(sf_node));
    s->nodes[dir].first = node0;
    s->nodes[dir].count = (uint32_t)w->nkids;
    atomic_fetch_add_explicit(&s->bytes, bytes, memory_order_relaxed);

    if (w->nlinks) {
        pthread_mutex_lock(&s->link_lock);
        GROW(s->links, s->nlinks, s->caplinks, w->nlinks);
        for (size_t i = 0; i < w->nlinks; i++) {
            w->links[i].node += node0;
            s->links[s->nlinks++] = w->links[i];
        }
        pthread_mutex_unlock(&s->link_lock);
    }
    if (nd) {
        pthread_mutex_lock(&s->lock);
        GROW(s->stack, s->nstack, s->capstack, nd);
        memcpy(s->stack + s->nstack, w->dirs, nd * sizeof(uint32_t));
        s->nstack += nd;
        s->pending += nd;
        if (nd == 1) pthread_cond_signal(&s->wake); else pthread_cond_broadcast(&s->wake);
        pthread_mutex_unlock(&s->lock);
    }
}

static void *work(void *arg) {
    sf_scan *s = arg;
    // Never pull iCloud-only files or folders down just by looking at them.
    setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                   IOPOL_MATERIALIZE_DATALESS_FILES_OFF);
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, 0);
    worker w = { .buf = malloc(BULK_BUF), .path = malloc(PATH_CAP) };
    pthread_mutex_lock(&s->lock);
    for (;;) {
        while (!s->nstack && s->pending && !atomic_load(&s->cancel))
            pthread_cond_wait(&s->wake, &s->lock);
        if (!s->pending || atomic_load(&s->cancel)) break;
        uint32_t dir = s->stack[--s->nstack];
        pthread_mutex_unlock(&s->lock);
        read_dir(s, &w, dir);
        pthread_mutex_lock(&s->lock);
        if (--s->pending == 0) pthread_cond_broadcast(&s->wake);
    }
    pthread_mutex_unlock(&s->lock);
    free(w.kids); free(w.names); free(w.links); free(w.dirs); free(w.buf); free(w.path);
    return NULL;
}

static int by_file(const void *a, const void *b) {
    const hardlink *x = a, *y = b;
    if (x->dev != y->dev) return x->dev < y->dev ? -1 : 1;
    if (x->fileid != y->fileid) return x->fileid < y->fileid ? -1 : 1;
    return x->node < y->node ? -1 : x->node > y->node;
}

typedef struct { uint64_t size; uint32_t node; } sortkey;
static int by_size(const void *a, const void *b) {
    const sortkey *x = a, *y = b;
    if (x->size != y->size) return x->size > y->size ? -1 : 1;
    return x->node < y->node ? -1 : x->node > y->node;
}

static void sort_children(sf_scan *s, uint32_t dir) {
    sf_node *d = &s->nodes[dir];
    uint32_t n = d->count;
    if (!n) return;
    uint32_t *o = s->order + d->first;
    sortkey small[64], *k = n <= 64 ? small : malloc(n * sizeof *k);
    for (uint32_t i = 0; i < n; i++) k[i] = (sortkey){ s->nodes[o[i]].size, o[i] };
    if (n > 1) qsort(k, n, sizeof *k, by_size);
    for (uint32_t i = 0; i < n; i++) o[i] = k[i].node;
    if (k != small) free(k);
}

bool sf_run(sf_scan *s) {
    struct stat st;
    if (lstat(s->root, &st) != 0) { s->error = errno; return false; }
    if (!S_ISDIR(st.st_mode)) { s->error = ENOTDIR; return false; }

    const char *slash = strrchr(s->root, '/');
    const char *name = slash && slash[1] ? slash + 1 : s->root;
    size_t nl = strlen(name);
    memcpy(s->names, name, nl + 1);
    s->nnames = nl + 1;
    s->nodes[0] = (sf_node){ .fileid = st.st_ino, .parent = SF_NONE,
                             .name_len = (uint16_t)nl, .kind = SF_DIR };
    s->nnodes = 1;
    s->capstack = 4096;
    s->stack = malloc(s->capstack * sizeof(uint32_t));
    s->stack[0] = 0;
    s->nstack = s->pending = 1;

    pthread_t *t = malloc(s->threads * sizeof *t);
    for (int i = 0; i < s->threads; i++) pthread_create(&t[i], NULL, work, s);
    for (int i = 0; i < s->threads; i++) pthread_join(t[i], NULL);
    free(t);
    if (atomic_load(&s->cancel)) { if (atomic_load(&s->full)) s->error = ENOMEM; return false; }
    if (s->error) return false;

    // A file with several names takes its space once.
    qsort(s->links, s->nlinks, sizeof *s->links, by_file);
    for (size_t i = 1; i < s->nlinks; i++)
        if (s->links[i].dev == s->links[i-1].dev && s->links[i].fileid == s->links[i-1].fileid) {
            s->nodes[s->links[i].node].size = 0;
            s->nodes[s->links[i].node].flags |= SF_HARDLINK;
        }

    // Children always come after their folder, so one backwards pass totals it all.
    uint32_t n = s->nnodes;
    for (uint32_t i = n - 1; i > 0; i--) {
        sf_node *p = &s->nodes[s->nodes[i].parent];
        p->size += s->nodes[i].size;
        p->files += s->nodes[i].files;
    }
    size_t chunk = 16384;
    dispatch_apply((n + chunk - 1) / chunk, DISPATCH_APPLY_AUTO, ^(size_t c) {
        uint32_t end = (uint32_t)((c + 1) * chunk < n ? (c + 1) * chunk : n);
        for (uint32_t i = (uint32_t)(c * chunk); i < end; i++) s->order[i] = i;
    });
    dispatch_apply((n + chunk - 1) / chunk, DISPATCH_APPLY_AUTO, ^(size_t c) {
        uint32_t end = (uint32_t)((c + 1) * chunk < n ? (c + 1) * chunk : n);
        for (uint32_t i = (uint32_t)(c * chunk); i < end; i++)
            if (s->nodes[i].count) sort_children(s, i);
    });
    return true;
}

bool sf_unchanged(sf_scan *s, uint32_t i) {
    char *p = malloc(PATH_CAP);
    struct stat st;
    bool ok = sf_path(s, i, p, PATH_CAP) && lstat(p, &st) == 0 &&
              st.st_ino == s->nodes[i].fileid &&
              (S_ISDIR(st.st_mode) != 0) == (s->nodes[i].kind == SF_DIR);
    free(p);
    return ok;
}

void sf_remove(sf_scan *s, uint32_t i) {
    sf_node *n = &s->nodes[i];
    if (i == 0 || (n->flags & SF_REMOVED)) return;
    n->flags |= SF_REMOVED;
    uint64_t size = n->size; uint32_t files = n->files, up = n->parent;
    // Drop it from its folder's list, keeping the rest in order.
    sf_node *d = &s->nodes[up];
    uint32_t *o = s->order + d->first, at = 0;
    while (at < d->count && o[at] != i) at++;
    if (at < d->count) {
        memmove(o + at, o + at + 1, (d->count - at - 1) * sizeof *o);
        o[--d->count] = i;
    }
    for (uint32_t p = up; p != SF_NONE; p = s->nodes[p].parent) {
        s->nodes[p].size -= size;
        s->nodes[p].files -= files;
        if (s->nodes[p].parent != SF_NONE) sort_children(s, s->nodes[p].parent);
    }
}

static bool is_removed(sf_scan *s, uint32_t i) {
    for (; i != SF_NONE; i = s->nodes[i].parent)
        if (s->nodes[i].flags & SF_REMOVED) return true;
    return false;
}

// Keeps the best `max` in a heap whose top is the weakest, so one pass is enough.
uint32_t sf_largest(sf_scan *s, uint32_t *out, uint32_t max) {
    if (!max) return 0;
    sortkey *h = malloc(max * sizeof *h);
    if (!h) abort();
    uint32_t n = 0, total = s->nnodes;
    for (uint32_t i = 1; i < total; i++) {
        const sf_node *f = &s->nodes[i];
        if (f->kind != SF_FILE || !f->size) continue;
        sortkey k = { f->size, i };
        if (n == max && by_size(&k, &h[0]) > 0) continue;
        if (is_removed(s, i)) continue;
        uint32_t at;
        if (n < max) {
            for (at = n++; at && by_size(&k, &h[(at - 1) / 2]) > 0; at = (at - 1) / 2)
                h[at] = h[(at - 1) / 2];
        } else {
            at = 0;
            for (uint32_t c; (c = 2 * at + 1) < n; at = c) {
                if (c + 1 < n && by_size(&h[c + 1], &h[c]) > 0) c++;
                if (by_size(&h[c], &k) <= 0) break;
                h[at] = h[c];
            }
        }
        h[at] = k;
    }
    qsort(h, n, sizeof *h, by_size);
    for (uint32_t i = 0; i < n; i++) out[i] = h[i].node;
    free(h);
    return n;
}
