// The runtime of every Mote program. Generated C includes this file, so everything here is static.
//
// A value of all zero bytes is always valid and owns nothing. Moving a value leaves zeros behind, so
// a variable that was moved on only one branch can still be dropped safely.
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct { // text is always valid UTF-8; cap 0 means that p is not ours to free
    char *p;
    int32_t len, cap;
} mote_string;
typedef struct {
    void *p;
    int32_t len, cap;
} mote_list;
typedef struct { // NULL means that the bytes are enough, or that there is nothing to free
    size_t size;
    void (*copy)(void *to, const void *from);
    void (*drop)(void *value);
} mote_type;
typedef union {
    int64_t n;
    mote_string s;
} mote_key;
typedef struct {
    mote_key key;
    uint64_t hash;
    bool live;
} mote_entry;
typedef struct { // entries keep the order in which keys were added
    mote_entry *entries;
    char *values;
    int32_t *table;
    int32_t used, cap, len, table_size;
} mote_map;

#define MOTE_LIT(text, n) ((mote_string){(char *)(text), (n), 0})

// ---- Stopping ----

static bool mote_json;

static void mote_put_quoted(const char *p, int64_t n) {
    fputc('"', stderr);
    for (int64_t i = 0; i < n; i++) {
        unsigned char c = (unsigned char)p[i];
        if (c == '"' || c == '\\') fprintf(stderr, "\\%c", c);
        else if (c < 0x20 || c == 0x7F) fprintf(stderr, "\\u%04x", c);
        else fputc(c, stderr);
    }
    fputc('"', stderr);
}

// `quoted` is text from the program, and is kept apart from the runtime's own message.
static _Noreturn void mote_stop_with(int line, const char *code, const char *message,
                                     const char *quoted, int64_t n) {
    fflush(stdout);
    if (mote_json) {
        fprintf(stderr, "{\"stopped\": true, \"line\": %d, \"code\": \"%s\", \"message\": \"%s\"",
                line, code, message);
        if (quoted) fprintf(stderr, ", \"quoted\": "), mote_put_quoted(quoted, n);
        fprintf(stderr, "}\n");
    } else {
        fprintf(stderr, "stopped");
        if (line) fprintf(stderr, " at line %d", line);
        fprintf(stderr, " [%s]: %s\n", code, message);
        if (quoted) fprintf(stderr, "  program says: "), mote_put_quoted(quoted, n), fputc('\n', stderr);
    }
    fflush(stderr);
    _exit(2);
}
static _Noreturn void mote_stop(int line, const char *code, const char *message) {
    mote_stop_with(line, code, message, NULL, 0);
}
static _Noreturn void mote_stop_text(int line, const mote_string *s) {
    mote_stop_with(line, "stop", "The program stopped itself.", s->p ? s->p : "", s->len);
}
static _Noreturn void mote_stop_index(int line, int64_t index, int64_t length) {
    char text[120];
    snprintf(text, sizeof text, "The position is %lld, but the length is %lld.", (long long)index,
             (long long)length);
    mote_stop(line, "bad-index", text);
}

static char *mote_stack_end;
static inline void mote_enter(int line) {
    char here;
    if ((uintptr_t)&here < (uintptr_t)mote_stack_end)
        mote_stop(line, "too-deep", "Functions called each other too many times.");
}

// ---- Memory ----

static size_t mote_memory_used, mote_memory_limit = SIZE_MAX;

static void *mote_resize(void *old, size_t old_size, size_t size) {
    if (size > old_size && size - old_size > mote_memory_limit - mote_memory_used)
        mote_stop(0, "out-of-memory", "The program used more memory than it may.");
    void *p = realloc(old, size ? size : 1);
    if (!p) mote_stop(0, "out-of-memory", "There is no more memory.");
    mote_memory_used += size - old_size;
    return p;
}
static void *mote_alloc(size_t size) { return mote_resize(NULL, 0, size); }
static void mote_free(void *p, size_t size) {
    if (!p) return;
    mote_memory_used -= size;
    free(p);
}
static int32_t mote_grow(int64_t cap, int64_t needed) {
    if (needed > INT32_MAX) mote_stop(0, "too-large", "A text or a list grew too large.");
    int64_t wanted = cap * 2 > 8 ? cap * 2 : 8;
    if (wanted < needed) wanted = needed;
    return (int32_t)(wanted > INT32_MAX ? INT32_MAX : wanted);
}

// Freed blocks wait here while a drop is running, so that deeply nested data needs no deep calls.
typedef struct {
    void *p;
    int64_t count;
    size_t bytes;
    const mote_type *type;
} mote_pending;
static mote_pending *mote_queue;
static size_t mote_queue_len, mote_queue_cap;
static bool mote_dropping;

static void mote_drop_block(void *p, int64_t count, size_t bytes, const mote_type *type) {
    if (!p) return;
    if (!type->drop) {
        mote_free(p, bytes);
        return;
    }
    if (mote_queue_len == mote_queue_cap) {
        mote_queue_cap = mote_queue_cap ? mote_queue_cap * 2 : 64;
        mote_queue = realloc(mote_queue, mote_queue_cap * sizeof *mote_queue);
        if (!mote_queue) mote_stop(0, "out-of-memory", "There is no more memory.");
    }
    mote_queue[mote_queue_len++] = (mote_pending){p, count, bytes, type};
    if (mote_dropping) return;
    mote_dropping = true;
    while (mote_queue_len) {
        mote_pending next = mote_queue[--mote_queue_len];
        for (int64_t i = 0; i < next.count; i++) next.type->drop((char *)next.p + (size_t)i * next.type->size);
        mote_free(next.p, next.bytes);
    }
    mote_dropping = false;
}

// ---- Numbers ----

static _Noreturn void mote_overflow(int line) {
    mote_stop(line, "overflow", "The result does not fit in its number type.");
}
static _Noreturn void mote_zero(int line) { mote_stop(line, "divide-by-zero", "A whole number was divided by zero."); }

#define MOTE_CHECKED(name, type)                                                                   \
    static inline type mote_add_##name(type a, type b, int line) {                                 \
        type r;                                                                                    \
        if (__builtin_add_overflow(a, b, &r)) mote_overflow(line);                                 \
        return r;                                                                                  \
    }                                                                                              \
    static inline type mote_sub_##name(type a, type b, int line) {                                 \
        type r;                                                                                    \
        if (__builtin_sub_overflow(a, b, &r)) mote_overflow(line);                                 \
        return r;                                                                                  \
    }                                                                                              \
    static inline type mote_mul_##name(type a, type b, int line) {                                 \
        type r;                                                                                    \
        if (__builtin_mul_overflow(a, b, &r)) mote_overflow(line);                                 \
        return r;                                                                                  \
    }                                                                                              \
    static inline type mote_div_##name(type a, type b, int line) {                                 \
        type r;                                                                                    \
        if (b == 0) mote_zero(line);                                                               \
        if ((type)-1 < 0 && b == (type)-1) {                                                       \
            if (__builtin_sub_overflow((type)0, a, &r)) mote_overflow(line);                       \
            return r;                                                                              \
        }                                                                                          \
        return (type)(a / b);                                                                      \
    }                                                                                              \
    static inline type mote_rem_##name(type a, type b, int line) {                                 \
        if (b == 0) mote_zero(line);                                                               \
        return (type)-1 < 0 && b == (type)-1 ? 0 : (type)(a % b);                                  \
    }
MOTE_CHECKED(byte, uint8_t)
MOTE_CHECKED(int, int32_t)
MOTE_CHECKED(long, int64_t)

static inline double mote_add_double(double a, double b, int line) { return (void)line, a + b; }
static inline double mote_sub_double(double a, double b, int line) { return (void)line, a - b; }
static inline double mote_mul_double(double a, double b, int line) { return (void)line, a * b; }
static inline double mote_div_double(double a, double b, int line) { return (void)line, a / b; }
static inline double mote_rem_double(double a, double b, int line) { return (void)line, fmod(a, b); }

static inline int64_t mote_fit(int64_t x, int64_t least, int64_t most, int line) {
    if (x < least || x > most) mote_overflow(line);
    return x;
}
static int64_t mote_whole(double x, int64_t least, int64_t most, int line) {
    // 2^63 is exact as a double, and every double below it fits in an int64_t.
    if (!(x > -9223372036854775809.0 && x < 9223372036854775808.0)) mote_overflow(line);
    return mote_fit((int64_t)x, least, most, line);
}

static inline int32_t mote_index(int32_t i, int32_t length, int line) {
    if (i < 0 || i >= length) mote_stop_index(line, i, length);
    return i;
}

// ---- Text ----

static mote_string mote_text(const char *p, int64_t n) {
    if (n <= 0) return (mote_string){0};
    int32_t cap = mote_grow(n - 1, n) > n ? (int32_t)n : mote_grow(0, n);
    mote_string s = {mote_alloc((size_t)cap), (int32_t)n, cap};
    memcpy(s.p, p, (size_t)n);
    return s;
}
static mote_string mote_message(const char *text) { return mote_text(text, (int64_t)strlen(text)); }
static void mote_string_drop(void *value) {
    mote_string *s = value;
    if (s->cap) mote_free(s->p, (size_t)s->cap);
}
static mote_string mote_string_copy(const mote_string *s) {
    return s->cap ? mote_text(s->p, s->len) : *s;
}
static void mote_string_copy_to(void *to, const void *from) { *(mote_string *)to = mote_string_copy(from); }
static const mote_type mote_string_type = {sizeof(mote_string), mote_string_copy_to, mote_string_drop};

static void mote_append_bytes(mote_string *s, const char *p, int64_t n) {
    if (n == 0) return;
    int64_t needed = (int64_t)s->len + n;
    if (needed > s->cap) {
        bool inside = s->len && p >= s->p && p < s->p + s->len; // `s += s`
        int64_t offset = inside ? p - s->p : 0;
        int32_t cap = mote_grow(s->cap > s->len ? s->cap : s->len, needed);
        if (s->cap) {
            s->p = mote_resize(s->p, (size_t)s->cap, (size_t)cap);
        } else {
            char *mine = mote_alloc((size_t)cap);
            if (s->len) memcpy(mine, s->p, (size_t)s->len);
            s->p = mine;
        }
        s->cap = cap;
        if (inside) p = s->p + offset;
    }
    memmove(s->p + s->len, p, (size_t)n);
    s->len = (int32_t)needed;
}
static void mote_append(mote_string *s, const mote_string *more) { mote_append_bytes(s, more->p, more->len); }
static mote_string mote_concat(const mote_string *a, const mote_string *b) {
    int64_t n = (int64_t)a->len + b->len;
    if (n == 0) return (mote_string){0};
    int32_t cap = mote_grow(0, n);
    mote_string s = {mote_alloc((size_t)cap), a->len, cap};
    if (a->len) memcpy(s.p, a->p, (size_t)a->len);
    mote_append(&s, b);
    return s;
}
static inline bool mote_equal(const mote_string *a, const mote_string *b) {
    return a->len == b->len && (a->len == 0 || memcmp(a->p, b->p, (size_t)a->len) == 0);
}
static int mote_compare(const mote_string *a, const mote_string *b) { // UTF-8 keeps code point order
    int32_t n = a->len < b->len ? a->len : b->len;
    int r = n ? memcmp(a->p, b->p, (size_t)n) : 0;
    return r ? r : a->len < b->len ? -1 : a->len > b->len;
}

static bool mote_is_start(char c) { return ((unsigned char)c & 0xC0) != 0x80; }
static int mote_char_size(const unsigned char *p, int64_t left) { // 0 if it is not valid UTF-8
    int n = p[0] < 0x80 ? 1 : p[0] >= 0xC2 && p[0] < 0xE0 ? 2 : (p[0] & 0xF0) == 0xE0 ? 3
          : p[0] >= 0xF0 && p[0] < 0xF5 ? 4 : 0;
    if (n == 0 || n > left) return 0;
    for (int i = 1; i < n; i++)
        if ((p[i] & 0xC0) != 0x80) return 0;
    if ((p[0] == 0xE0 && p[1] < 0xA0) || (p[0] == 0xED && p[1] >= 0xA0) ||
        (p[0] == 0xF0 && p[1] < 0x90) || (p[0] == 0xF4 && p[1] >= 0x90))
        return 0;
    return n;
}
static bool mote_is_utf8(const char *p, int64_t n) {
    for (int64_t i = 0; i < n;) {
        int size = mote_char_size((const unsigned char *)p + i, n - i);
        if (!size) return false;
        i += size;
    }
    return true;
}
static int32_t mote_count_chars(const mote_string *s) {
    int32_t n = 0;
    for (int32_t i = 0; i < s->len; i++) n += mote_is_start(s->p[i]);
    return n;
}
static mote_string mote_slice(const mote_string *s, int32_t start, int32_t end, int line) {
    if (start < 0 || end < start) mote_stop_index(line, start < 0 ? start : end, mote_count_chars(s));
    int32_t at = 0, from = -1, i = 0;
    for (;; i++) {
        while (i < s->len && !mote_is_start(s->p[i])) i++;
        if (at == start && from < 0) from = i;
        if (at == end) return mote_text(s->p ? s->p + from : "", i - from);
        if (i >= s->len) mote_stop_index(line, end, at);
        at++;
    }
}
static int64_t mote_find_bytes(const mote_string *s, const mote_string *part, int64_t from) {
    if (part->len == 0) return from;
    for (int64_t i = from; i + part->len <= s->len; i++) {
        const char *hit = memchr(s->p + i, part->p[0], (size_t)(s->len - part->len - i + 1));
        if (!hit) return -1;
        i = hit - s->p;
        if (memcmp(hit, part->p, (size_t)part->len) == 0) return i;
    }
    return -1;
}
static int32_t mote_find(const mote_string *s, const mote_string *part) { // in characters, or -1
    int64_t at = mote_find_bytes(s, part, 0);
    if (at < 0) return -1;
    mote_string before = {s->p, (int32_t)at, 0};
    return mote_count_chars(&before);
}
static mote_string mote_trim(const mote_string *s) {
    int32_t a = 0, b = s->len;
    while (a < b && strchr(" \t\r\n", s->p[a]) && s->p[a]) a++;
    while (b > a && strchr(" \t\r\n", s->p[b - 1]) && s->p[b - 1]) b--;
    return mote_text(s->p + a, b - a);
}

// ---- Lists ----

static void *mote_list_add(mote_list *l, size_t size) {
    if (l->len == l->cap) {
        int32_t cap = mote_grow(l->cap, (int64_t)l->len + 1);
        l->p = mote_resize(l->p, (size_t)l->cap * size, (size_t)cap * size);
        l->cap = cap;
    }
    return (char *)l->p + (size_t)l->len++ * size;
}
static mote_list mote_list_sized(int32_t n, size_t size) {
    return n ? (mote_list){mote_alloc((size_t)n * size), n, n} : (mote_list){0};
}
static void *mote_list_insert(mote_list *l, int32_t i, size_t size, int line) {
    if (i < 0 || i > l->len) mote_stop_index(line, i, l->len);
    mote_list_add(l, size);
    char *at = (char *)l->p + (size_t)i * size;
    memmove(at + size, at, (size_t)(l->len - 1 - i) * size);
    return at;
}
static void mote_list_remove(mote_list *l, int32_t i, size_t size, void *out, int line) {
    mote_index(i, l->len, line);
    char *at = (char *)l->p + (size_t)i * size;
    memcpy(out, at, size);
    memmove(at, at + size, (size_t)(l->len - 1 - i) * size);
    l->len--;
}
static void mote_list_swap(mote_list *l, int32_t i, int32_t j, size_t size, int line) {
    char *a = (char *)l->p + (size_t)mote_index(i, l->len, line) * size;
    char *b = (char *)l->p + (size_t)mote_index(j, l->len, line) * size;
    for (size_t k = 0; k < size; k++) {
        char c = a[k];
        a[k] = b[k];
        b[k] = c;
    }
}
// Sorting moves only whole items. The order is total, so every computer gives the same result:
// -0.0 comes before 0.0, and NaN comes last.
static int mote_order_int(const void *a, const void *b) {
    int32_t x = *(const int32_t *)a, y = *(const int32_t *)b;
    return (x > y) - (x < y);
}
static int mote_order_long(const void *a, const void *b) {
    int64_t x = *(const int64_t *)a, y = *(const int64_t *)b;
    return (x > y) - (x < y);
}
static int mote_order_byte(const void *a, const void *b) {
    return (int)*(const uint8_t *)a - (int)*(const uint8_t *)b;
}
static int mote_order_double(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    if (isnan(x) || isnan(y)) return (isnan(x) != 0) - (isnan(y) != 0);
    if (x == y) return (signbit(y) != 0) - (signbit(x) != 0);
    return x > y ? 1 : -1;
}
static int mote_order_text(const void *a, const void *b) { return mote_compare(a, b); }
static void mote_list_sort(mote_list *l, size_t size, int (*order)(const void *, const void *)) {
    if (l->len > 1) qsort(l->p, (size_t)l->len, size, order);
}
static mote_list mote_list_copy(const mote_list *l, const mote_type *t) {
    mote_enter(0);
    mote_list r = mote_list_sized(l->len, t->size);
    if (!t->copy) {
        if (l->len) memcpy(r.p, l->p, (size_t)l->len * t->size);
    } else {
        for (int32_t i = 0; i < l->len; i++)
            t->copy((char *)r.p + (size_t)i * t->size, (const char *)l->p + (size_t)i * t->size);
    }
    return r;
}
static void mote_list_drop(mote_list *l, const mote_type *t) {
    mote_drop_block(l->p, l->len, (size_t)l->cap * t->size, t);
}

static mote_list mote_split(const mote_string *s, const mote_string *separator, int line) {
    if (!separator->len) mote_stop(line, "empty-separator", "A text cannot be split at an empty text.");
    mote_list parts = {0};
    for (int64_t from = 0;;) {
        int64_t at = mote_find_bytes(s, separator, from);
        mote_string part = mote_text(s->p ? s->p + from : "", (at < 0 ? s->len : at) - from);
        *(mote_string *)mote_list_add(&parts, sizeof part) = part;
        if (at < 0) return parts;
        from = at + separator->len;
    }
}
static mote_string mote_join(const mote_list *parts, const mote_string *separator) {
    mote_string s = {0};
    for (int32_t i = 0; i < parts->len; i++) {
        if (i) mote_append(&s, separator);
        mote_append(&s, (mote_string *)parts->p + i);
    }
    return s;
}
static char mote_ascii[128];
static mote_list mote_chars(const mote_string *s) {
    mote_list r = mote_list_sized(mote_count_chars(s), sizeof(mote_string));
    for (int32_t i = 0, n = 0; i < s->len; n++) {
        int size = mote_char_size((const unsigned char *)s->p + i, s->len - i);
        // Most characters are ASCII, so those share one table instead of owning memory.
        ((mote_string *)r.p)[n] = size == 1 ? MOTE_LIT(&mote_ascii[(int)s->p[i]], 1)
                                            : mote_text(s->p + i, size);
        i += size;
    }
    return r;
}
static mote_list mote_to_bytes(const mote_string *s) {
    mote_list r = mote_list_sized(s->len, 1);
    if (s->len) memcpy(r.p, s->p, (size_t)s->len);
    return r;
}
static bool mote_from_bytes(const mote_list *bytes, mote_string *out, mote_string *error) {
    if (!mote_is_utf8(bytes->p, bytes->len)) {
        *error = mote_message("the bytes are not valid UTF-8");
        return false;
    }
    *out = mote_text(bytes->p, bytes->len);
    return true;
}

// ---- Maps ----

static uint64_t mote_hash(const mote_key *k, bool text) {
    uint64_t h = 14695981039346656037u;
    if (text) {
        for (int32_t i = 0; i < k->s.len; i++) h = (h ^ (unsigned char)k->s.p[i]) * 1099511628211u;
    } else {
        h = (uint64_t)k->n * 0x9E3779B97F4A7C15u;
    }
    return h ^ (h >> 32);
}
static int32_t mote_map_at(const mote_map *m, const mote_key *key, bool text, uint64_t hash) {
    if (!m->len) return -1;
    uint32_t mask = (uint32_t)m->table_size - 1;
    for (uint32_t i = (uint32_t)hash & mask;; i = (i + 1) & mask) {
        int32_t at = m->table[i];
        if (at < 0) return -1;
        mote_entry *e = &m->entries[at];
        if (e->live && e->hash == hash && (text ? mote_equal(&e->key.s, &key->s) : e->key.n == key->n))
            return at;
    }
}
static void *mote_map_find(const mote_map *m, mote_key key, bool text, size_t size) {
    int32_t at = mote_map_at(m, &key, text, mote_hash(&key, text));
    return at < 0 ? NULL : m->values + (size_t)at * size;
}
static void mote_map_index(mote_map *m, int32_t at) {
    uint32_t mask = (uint32_t)m->table_size - 1, i = (uint32_t)m->entries[at].hash & mask;
    while (m->table[i] >= 0) i = (i + 1) & mask;
    m->table[i] = at;
}
static void mote_map_free(mote_map *m, size_t size) {
    mote_free(m->entries, (size_t)m->cap * sizeof(mote_entry));
    mote_free(m->values, (size_t)m->cap * size);
    mote_free(m->table, (size_t)m->table_size * sizeof(int32_t));
}
static mote_map mote_map_sized(int32_t least, size_t size) { // least > 0
    int64_t cap = 8;
    while (cap < least) cap *= 2;
    if (cap > INT32_MAX / 4) mote_stop(0, "too-large", "A map grew too large.");
    mote_map m = {.cap = (int32_t)cap, .table_size = (int32_t)cap * 2};
    m.entries = mote_alloc((size_t)cap * sizeof(mote_entry));
    m.values = mote_alloc((size_t)cap * size);
    m.table = mote_alloc((size_t)m.table_size * sizeof(int32_t));
    for (int32_t i = 0; i < m.table_size; i++) m.table[i] = -1;
    return m;
}
static void mote_map_put(mote_map *m, mote_key key, bool text, void *value, const mote_type *t) {
    uint64_t hash = mote_hash(&key, text);
    int32_t at = mote_map_at(m, &key, text, hash);
    if (at >= 0) {
        char *old = m->values + (size_t)at * t->size;
        if (t->drop) t->drop(old);
        if (text) mote_string_drop(&key.s);
        memcpy(old, value, t->size);
        return;
    }
    if (m->used == m->cap) { // make room, and leave removed entries behind
        mote_map bigger = mote_map_sized((m->len + 1) * 2, t->size);
        for (int32_t i = 0; i < m->used; i++) {
            if (!m->entries[i].live) continue;
            bigger.entries[bigger.used] = m->entries[i];
            memcpy(bigger.values + (size_t)bigger.used * t->size, m->values + (size_t)i * t->size, t->size);
            mote_map_index(&bigger, bigger.used++);
        }
        bigger.len = m->len;
        mote_map_free(m, t->size);
        *m = bigger;
    }
    m->entries[m->used] = (mote_entry){key, hash, true};
    memcpy(m->values + (size_t)m->used * t->size, value, t->size);
    mote_map_index(m, m->used++);
    m->len++;
}
static bool mote_map_remove(mote_map *m, mote_key key, bool text, void *out, size_t size) {
    int32_t at = mote_map_at(m, &key, text, mote_hash(&key, text));
    if (at < 0) return false;
    if (text) mote_string_drop(&m->entries[at].key.s);
    m->entries[at].key = (mote_key){0};
    m->entries[at].live = false;
    memcpy(out, m->values + (size_t)at * size, size);
    memset(m->values + (size_t)at * size, 0, size);
    m->len--;
    return true;
}
static mote_map mote_map_copy(const mote_map *m, bool text, const mote_type *t) {
    mote_enter(0);
    if (!m->len) return (mote_map){0};
    mote_map r = mote_map_sized(m->len, t->size);
    for (int32_t i = 0; i < m->used; i++) {
        mote_entry e = m->entries[i];
        if (!e.live) continue;
        if (text) e.key.s = mote_string_copy(&e.key.s);
        r.entries[r.used] = e;
        char *to = r.values + (size_t)r.used * t->size, *from = m->values + (size_t)i * t->size;
        if (t->copy) t->copy(to, from);
        else memcpy(to, from, t->size);
        mote_map_index(&r, r.used++);
        r.len++;
    }
    return r;
}
static void mote_map_drop(mote_map *m, bool text, const mote_type *t) {
    if (!m->cap) return;
    if (text)
        for (int32_t i = 0; i < m->used; i++) mote_string_drop(&m->entries[i].key.s);
    void *values = m->values; // removed values were set to zero, so all of them can be dropped
    m->values = NULL;
    mote_drop_block(values, m->used, (size_t)m->cap * t->size, t);
    mote_map_free(m, t->size);
}

// ---- Numbers and text ----

static mote_string mote_from_long(int64_t x) {
    char text[32];
    return mote_text(text, snprintf(text, sizeof text, "%lld", (long long)x));
}
static mote_string mote_from_bool(bool x) { return x ? MOTE_LIT("true", 4) : MOTE_LIT("false", 5); }

// The shortest digits that read back as the same number, written without an exponent.
static mote_string mote_from_double(double x) {
    if (isnan(x)) return MOTE_LIT("NaN", 3);
    if (isinf(x)) return x > 0 ? MOTE_LIT("Infinity", 8) : MOTE_LIT("-Infinity", 9);
    char text[40];
    for (int digits = 0; digits < 17; digits++) {
        snprintf(text, sizeof text, "%.*e", digits, x);
        if (strtod(text, NULL) == x) break;
    }
    mote_string s = {0};
    char *p = text;
    if (*p == '-') mote_append_bytes(&s, p++, 1);
    char digits[24];
    int n = 0;
    for (; *p != 'e'; p++)
        if (*p != '.') digits[n++] = *p;
    int point = atoi(p + 1) + 1; // how many digits come before the decimal point
    while (n > 1 && digits[n - 1] == '0') n--;
    if (point <= 0) mote_append_bytes(&s, "0", 1);
    for (int i = 0; i < point; i++) mote_append_bytes(&s, i < n ? &digits[i] : "0", 1);
    mote_append_bytes(&s, ".", 1);
    for (int i = point; i < 0; i++) mote_append_bytes(&s, "0", 1);
    if (point >= n) mote_append_bytes(&s, "0", 1);
    else mote_append_bytes(&s, digits + (point > 0 ? point : 0), n - (point > 0 ? point : 0));
    return s;
}

static bool mote_parse_whole(const mote_string *s, int64_t least, int64_t most, int64_t *out,
                             mote_string *error) {
    int32_t i = s->len && s->p[0] == '-' ? 1 : 0;
    bool negative = i == 1, fits = true;
    int64_t value = 0; // built as a negative number, which has the larger range
    if (i == s->len) goto bad;
    for (; i < s->len; i++) {
        if (s->p[i] < '0' || s->p[i] > '9') goto bad;
        if (__builtin_mul_overflow(value, 10, &value) ||
            __builtin_sub_overflow(value, s->p[i] - '0', &value))
            fits = false, value = 0;
    }
    if (!negative && fits && __builtin_sub_overflow((int64_t)0, value, &value)) fits = false;
    if (!fits || value < least || value > most) {
        *error = mote_message("the number is out of range");
        return false;
    }
    *out = value;
    return true;
bad:
    *error = mote_message("not a whole number");
    return false;
}
static bool mote_parse_double(const mote_string *s, double *out, mote_string *error) {
    int32_t i = s->len && s->p[0] == '-' ? 1 : 0, before = 0, after = 0;
    for (; i < s->len && s->p[i] >= '0' && s->p[i] <= '9'; i++) before++;
    if (i < s->len && s->p[i] == '.')
        for (i++; i < s->len && s->p[i] >= '0' && s->p[i] <= '9'; i++) after++;
    if (i != s->len || !before || (s->p[i - 1] == '.')) {
        *error = mote_message("not a number");
        return false;
    }
    char *text = mote_alloc((size_t)s->len + 1);
    memcpy(text, s->p, (size_t)s->len);
    text[s->len] = 0;
    *out = strtod(text, NULL);
    mote_free(text, (size_t)s->len + 1);
    return true;
}

// ---- Input and output ----

static void mote_print(const mote_string *s) {
    if (s->len) fwrite(s->p, 1, (size_t)s->len, stdout);
    fputc('\n', stdout);
}
static void mote_write(const mote_list *bytes) {
    if (bytes->len) fwrite(bytes->p, 1, (size_t)bytes->len, stdout);
}
static void mote_print_long(int64_t x) { printf("%lld\n", (long long)x); }
static void mote_print_bool(bool x) { puts(x ? "true" : "false"); }
static void mote_print_double(double x) {
    mote_string s = mote_from_double(x);
    mote_print(&s);
    mote_string_drop(&s);
}
static bool mote_read_all(mote_string *out, mote_string *error) {
    mote_string s = {0};
    char part[65536];
    size_t n;
    while ((n = fread(part, 1, sizeof part, stdin)) > 0) mote_append_bytes(&s, part, (int64_t)n);
    *out = s;
    if (!ferror(stdin)) return true;
    mote_string_drop(&s);
    *error = mote_message("the input could not be read");
    return false;
}
static bool mote_read_input(mote_string *out, mote_string *error) {
    if (!mote_read_all(out, error)) return false;
    if (mote_is_utf8(out->p, out->len)) return true;
    mote_string_drop(out);
    *error = mote_message("the input is not valid UTF-8");
    return false;
}
static bool mote_read_bytes(mote_list *out, mote_string *error) {
    mote_string s;
    if (!mote_read_all(&s, error)) return false;
    *out = (mote_list){s.p, s.len, s.cap}; // one byte for each item, so the block can be reused
    return true;
}

// ---- Starting ----

static void mote_time_up(int signal_number) { // only calls that are allowed in a signal handler
    (void)signal_number;
    static const char text[] = "stopped [out-of-time]: The program ran longer than it may.\n";
    static const char json[] = "{\"stopped\": true, \"line\": 0, \"code\": \"out-of-time\", \"message\": "
                               "\"The program ran longer than it may.\"}\n";
    ssize_t ignored = mote_json ? write(2, json, sizeof json - 1) : write(2, text, sizeof text - 1);
    (void)ignored;
    _exit(2);
}
static long mote_setting(const char *name) {
    const char *text = getenv(name);
    long value = text ? strtol(text, NULL, 10) : 0;
    return value > 0 ? value : 0;
}
static void mote_start(void) {
    for (int i = 0; i < 128; i++) mote_ascii[i] = (char)i;
    mote_json = mote_setting("MOTE_JSON") != 0;
    long seconds = mote_setting("MOTE_SECONDS"), megabytes = mote_setting("MOTE_MEGABYTES");
    if (megabytes) mote_memory_limit = (size_t)megabytes << 20;
    if (seconds) {
        signal(SIGALRM, mote_time_up);
        alarm((unsigned)seconds);
    }
}
static int mote_finish(void) {
    // For tests of the compiler: everything should have been freed by now.
    if (mote_setting("MOTE_CHECK_MEMORY") && mote_memory_used)
        return fflush(stdout), fprintf(stderr, "memory was not freed: %zu bytes\n", mote_memory_used), 3;
    if (fflush(stdout) != 0) return fprintf(stderr, "stopped [output]: The output could not be written.\n"), 2;
    return 0;
}
static int mote_failed(const mote_string *message) {
    fflush(stdout);
    if (mote_json) {
        fprintf(stderr, "{\"failed\": true, \"quoted\": ");
        mote_put_quoted(message->p, message->len);
        fprintf(stderr, "}\n");
    } else {
        fprintf(stderr, "failed: ");
        fwrite(message->p, 1, (size_t)message->len, stderr);
        fputc('\n', stderr);
    }
    return 1;
}

// The program runs in a thread of its own, because only there can we choose the size of the stack.
#define MOTE_STACK ((size_t)64 << 20)
static int (*mote_program)(void);
static int mote_exit_code;
static void *mote_thread(void *unused) {
    char here;
    mote_stack_end = (char *)((uintptr_t)&here - MOTE_STACK + MOTE_STACK / 8); // room for one last call
    mote_exit_code = mote_program();
    if (!mote_exit_code) mote_exit_code = mote_finish();
    return unused;
}
static int mote_run(int (*program)(void)) {
    pthread_attr_t attributes;
    pthread_t thread;
    mote_start();
    mote_program = program;
    if (pthread_attr_init(&attributes) || pthread_attr_setstacksize(&attributes, MOTE_STACK) ||
        pthread_create(&thread, &attributes, mote_thread, NULL))
        mote_stop(0, "out-of-memory", "The program could not be started.");
    pthread_join(thread, NULL);
    return mote_exit_code;
}
