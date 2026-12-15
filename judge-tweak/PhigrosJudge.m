// PhigrosJudge.dylib — native persistent hook for Phigros (iOS)
// Loaded by ellekit libinjector into games.Pigeon.Phigros.
// Reads mode from /var/mobile/Library/Preferences/fishjudge_mode.txt:
//   0 = original
//   1 = Miss -> PERFECT (with hit position projected onto judge line)
//   2 = Miss -> GOOD    (same)
//   3 = Good -> PERFECT
//   4 = Miss -> PERFECT + Good -> PERFECT
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <unistd.h>
#include <dlfcn.h>
#include <pthread.h>
#include <mach/mach.h>
#include <mach/vm_page_size.h>
#include <mach-o/dyld.h>
#include <sys/mman.h>

#define MODE_PATH "/var/mobile/Library/Preferences/fishjudge_mode.txt"

typedef struct { float x, y, z; } Vec3;

typedef void* (*fn_domain_get)(void);
typedef void* (*fn_get_assemblies)(void*, size_t*);
typedef void* (*fn_assembly_get_image)(void*);
typedef void* (*fn_class_from_name)(void*, const char*, const char*);
typedef void* (*fn_class_get_method)(void*, const char*, int);
typedef void* (*fn_get_transform)(void*, void*);
typedef Vec3  (*fn_get_vec)(void*, void*);
typedef void  (*fn_miss_t)(void*, void*, float);
typedef void  (*fn_judge_t)(void*, int, float, float, float, float, float, void*);

static void *g_miss, *g_good, *g_perfect;
static fn_get_transform g_get_transform;
static fn_get_vec g_get_position;
static fn_get_vec g_get_right;
static fn_miss_t g_trampoline;
static unsigned char g_orig[16];
static unsigned char g_good_orig[16];
static unsigned char g_hold_orig[4];
static void *g_hold_site;
static volatile int g_hook_ok = 0;
static volatile int g_patched = 0;
static volatile int g_good_patched = 0;
static volatile int g_hold_patched = 0;

extern void sys_icache_invalidate(void*, size_t);

static int read_mode(void) {
    FILE *f = fopen(MODE_PATH, "r");
    if (!f) return 0;
    int c = fgetc(f);
    fclose(f);
    if (c < '0' || c > '4') return 0;
    return c - '0';
}

static void *find_control(void *self, float noteCode, void **out_judge) {
    *out_judge = NULL;
    if (!self) return NULL;
    void *prog = *(void **)((char *)self + 0x90);
    if (!prog) return NULL;
    void *judge = *(void **)((char *)prog + 0x30);
    if (!judge) return NULL;
    void *num = *(void **)((char *)judge + 0x90);
    if (!num) return NULL;
    struct { size_t list_off, note_off, judge_off; } lists[4] = {
        {0x38, 0x40, 0x38}, // click
        {0x40, 0x38, 0x40}, // drag
        {0x48, 0x38, 0x40}, // hold
        {0x50, 0x38, 0x40}  // flick
    };
    for (int li = 0; li < 4; li++) {
        void *list = *(void **)((char *)num + lists[li].list_off);
        if (!list) continue;
        void *items = *(void **)((char *)list + 0x10);
        int size = *(int *)((char *)list + 0x18);
        if (!items || size <= 0 || size > 100000) continue;
        for (int j = 0; j < size; j++) {
            void *ctrl = *(void **)((char *)items + 0x20 + (size_t)j * 8);
            if (!ctrl) continue;
            void *note = *(void **)((char *)ctrl + lists[li].note_off);
            if (!note) continue;
            float code = *(float *)((char *)note + 0x38);
            if (fabsf(code - noteCode) < 0.001f) {
                *out_judge = *(void **)((char *)ctrl + lists[li].judge_off);
                return ctrl;
            }
        }
    }
    return NULL;
}

static void miss_hook(void *self, float noteCode) {
    int mode = read_mode();
    if (mode != 1 && mode != 2 && mode != 4) {
        /* Patch is normally restored to original code while mode==0.
           In the tiny switch-off race, do nothing rather than crash. */
        return;
    }
    void *judge = NULL;
    void *ctrl = find_control(self, noteCode, &judge);
    float px = 0.0f, py = 0.0f, pz = 0.0f;
    if (ctrl) {
        void *tr = g_get_transform(ctrl, NULL);
        if (tr) {
            Vec3 p = g_get_position(tr, NULL);
            px = p.x; py = p.y; pz = p.z;
        }
        if (judge) {
            void *jtr = g_get_transform(judge, NULL);
            if (jtr) {
                Vec3 lp = g_get_position(jtr, NULL);
                Vec3 lr = g_get_right ? g_get_right(jtr, NULL) : (Vec3){1.0f, 0.0f, 0.0f};
                float vx = px - lp.x, vy = py - lp.y, vz = pz - lp.z;
                float den = lr.x * lr.x + lr.y * lr.y + lr.z * lr.z;
                if (den > 1e-9f) {
                    float t = (vx * lr.x + vy * lr.y + vz * lr.z) / den;
                    px = lp.x + lr.x * t;
                    py = lp.y + lr.y * t;
                    pz = lp.z + lr.z * t;
                }
            }
        }
    }
    if (mode == 1 || mode == 4) {
        ((fn_judge_t)g_perfect)(self, 0, noteCode, 0.0f, px, py, pz, NULL);
    } else {
        ((fn_judge_t)g_good)(self, 0, noteCode, 0.0f, px, py, pz, NULL);
    }
}

static void good_hook(void *self, int isHold, float noteCode, float judgeTime,
                       float x, float y, float z, void *mi) {
    ((fn_judge_t)g_perfect)(self, isHold, noteCode, judgeTime, x, y, z, mi);
}

static void *resolve_symbol(void *h, const char *name) {
    void *p = dlsym(h, name);
    if (!p) {
        fprintf(stderr, "[PhigrosJudge] missing symbol %s\n", name);
    }
    return p;
}

static int resolve_and_hook(void) {
    void *unity_handle = NULL;
    uintptr_t unity_base = 0;
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && strstr(name, "UnityFramework")) {
            unity_base = (uintptr_t)_dyld_get_image_header(i);
            unity_handle = dlopen(name, RTLD_LAZY | RTLD_NOLOAD);
            if (!unity_handle) unity_handle = dlopen(name, RTLD_LAZY);
            break;
        }
    }
    if (!unity_handle || !unity_base) {
        fprintf(stderr, "[PhigrosJudge] UnityFramework image not found\n");
        return 0;
    }
    fn_domain_get domain_get = (fn_domain_get)resolve_symbol(unity_handle, "il2cpp_domain_get");
    fn_get_assemblies get_assemblies = (fn_get_assemblies)resolve_symbol(unity_handle, "il2cpp_domain_get_assemblies");
    fn_assembly_get_image assembly_get_image = (fn_assembly_get_image)resolve_symbol(unity_handle, "il2cpp_assembly_get_image");
    fn_class_from_name class_from_name = (fn_class_from_name)resolve_symbol(unity_handle, "il2cpp_class_from_name");
    fn_class_get_method class_get_method = (fn_class_get_method)resolve_symbol(unity_handle, "il2cpp_class_get_method_from_name");
    if (!domain_get || !get_assemblies || !assembly_get_image || !class_from_name || !class_get_method) return 0;

    void *dom = domain_get();
    size_t n = 0;
    if (!dom) return 0;
    void **arr = (void **)get_assemblies(dom, &n);
    if (!arr || n == 0) return 0;
    void *score_cls = NULL;
    void *transform_cls = NULL;
    void *hold_cls = NULL;
    for (size_t i = 0; i < n; i++) {
        void *img = assembly_get_image(arr[i]);
        if (!score_cls) {
            void *k = class_from_name(img, "", "ScoreControl");
            if (k) score_cls = k;
        }
        if (!hold_cls) {
            void *k = class_from_name(img, "", "HoldControl");
            if (k) hold_cls = k;
        }
        if (!transform_cls) {
            void *k = class_from_name(img, "UnityEngine", "Transform");
            if (k) transform_cls = k;
        }
    }
    if (!score_cls) {
        fprintf(stderr, "[PhigrosJudge] ScoreControl not found\n");
        return 0;
    }
    void *mi = class_get_method(score_cls, "Miss", 1);
    if (mi) g_miss = *(void **)mi;
    mi = class_get_method(score_cls, "Good", 4);
    if (mi) g_good = *(void **)mi;
    mi = class_get_method(score_cls, "Perfect", 4);
    if (mi) g_perfect = *(void **)mi;
    if (!g_miss || !g_good || !g_perfect) {
        fprintf(stderr, "[PhigrosJudge] ScoreControl methods missing\n");
        return 0;
    }
    if (hold_cls) {
        void *hmi = class_get_method(hold_cls, "Judge", 0);
        if (hmi) {
            void *hold_fn = *(void **)hmi;
            void *site = (void *)((char *)hold_fn + 0x1a4);
            if (*(uint32_t *)site == 0x52800028u) {
                g_hold_site = site;
                memcpy(g_hold_orig, site, 4);
                fprintf(stderr, "[PhigrosJudge] hold judge=%p site=%p\\n", hold_fn, site);
            } else {
                fprintf(stderr, "[PhigrosJudge] hold site unexpected %08x\\n", *(uint32_t *)site);
            }
        }
    }
    if (transform_cls) {
        void *ti = class_get_method(transform_cls, "get_right", 0);
        if (ti) g_get_right = (fn_get_vec)(*(void **)ti);
        ti = class_get_method(transform_cls, "get_position", 0);
        if (ti) g_get_position = (fn_get_vec)(*(void **)ti);
    }
    g_get_transform = (fn_get_transform)(unity_base + 0x3975238);
    if (!g_get_position) g_get_position = (fn_get_vec)(unity_base + 0x3987de8);
    if (!g_get_transform || !g_get_position) {
        fprintf(stderr, "[PhigrosJudge] transform getters missing\n");
        return 0;
    }

    memcpy(g_orig, g_miss, 16);
    memcpy(g_good_orig, g_good, 16);
    g_hook_ok = 1;
    fprintf(stderr, "[PhigrosJudge] resolved miss=%p good=%p perfect=%p\n", g_miss, g_good, g_perfect);
    return 1;
}

static void write_code_bytes(void *addr, const void *src, size_t len) {
    uintptr_t page = ((uintptr_t)addr) & ~(uintptr_t)(vm_page_size - 1);
    uintptr_t end = ((uintptr_t)addr + len + vm_page_size - 1) & ~(uintptr_t)(vm_page_size - 1);
    size_t pagesize = (size_t)(end - page);
    kern_return_t kr = vm_protect(mach_task_self(), (vm_address_t)page, pagesize,
                                  FALSE, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        fprintf(stderr, "[PhigrosJudge] vm_protect RW failed %d\n", kr);
        return;
    }
    memcpy(addr, src, len);
    sys_icache_invalidate(addr, len);
    vm_protect(mach_task_self(), (vm_address_t)page, pagesize,
               FALSE, VM_PROT_READ | VM_PROT_EXECUTE);
}

static void write_jump_patch(void *addr, const unsigned char *orig, void *target,
                            volatile int *state, int on, const char *name) {
    if (!g_hook_ok || on == *state) return;
    unsigned char code[16];
    uint32_t patch[2] = {0x58000050u, 0xD61F0200u}; // ldr x16,#8; br x16
    memcpy(code, patch, 8);
    *(uint64_t *)(code + 8) = (uint64_t)(uintptr_t)target;
    write_code_bytes(addr, on ? code : orig, 16);
    *state = on;
    fprintf(stderr, "[PhigrosJudge] %s patch=%d\n", name, on);
}

static void write_hold_patch(int on) {
    if (!g_hook_ok || !g_hold_site) return;
    if (on == g_hold_patched) return;
    const unsigned char br[4] = {0xcb, 0xff, 0xff, 0x17}; // b 0x15911c4 (from +0x1a4)
    write_code_bytes(g_hold_site, on ? br : g_hold_orig, 4);
    g_hold_patched = on;
    fprintf(stderr, "[PhigrosJudge] hold patch=%d\n", on);
}

static void *phigros_judge_thread(void *arg) {
    (void)arg;
    /* Give il2cpp time to finish initializing before touching its APIs. */
    sleep(5);
    for (int i = 0; i < 120; i++) {
        if (resolve_and_hook()) break;
        usleep(500000);
    }
    if (!g_hook_ok) {
        fprintf(stderr, "[PhigrosJudge] giving up after retries\n");
        return NULL;
    }
    /* Poll mode; keep original code untouched while mode==0 so switching off
       is exactly the unmodified game (no trampoline call at all). */
    for (;;) {
        int m = read_mode();
        int miss_on = (m == 1 || m == 2 || m == 4);
        int good_on = (m == 3 || m == 4);
        if (!miss_on) write_jump_patch(g_miss, g_orig, (void *)miss_hook, &g_patched, 0, "miss");
        if (!good_on) write_jump_patch(g_good, g_good_orig, (void *)good_hook, &g_good_patched, 0, "good");
        if (!good_on) write_hold_patch(0);
        if (miss_on) write_jump_patch(g_miss, g_orig, (void *)miss_hook, &g_patched, 1, "miss");
        if (good_on) write_jump_patch(g_good, g_good_orig, (void *)good_hook, &g_good_patched, 1, "good");
        if (good_on) write_hold_patch(1);
        usleep(200000);
    }
    return NULL;
}

__attribute__((constructor))
static void phigros_judge_init(void) {
    pthread_t th;
    if (pthread_create(&th, NULL, phigros_judge_thread, NULL) == 0)
        pthread_detach(th);
}
