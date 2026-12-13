// fishjudged — root daemon that patches Phira's judge instruction at runtime.
// Reads mode from /var/mobile/Library/Preferences/org.flos.phira.judgeswitch.plist
//   0 = off (original)   1 = Miss -> PERFECT   2 = Miss -> GOOD
// Scans the running phira-main for the 8-byte signature of
//   mov w9,#3 ; strb w9,[x8,#0xc]   (the "judge writes Miss" site)
// and rewrites the immediate.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <sys/sysctl.h>
#include <sys/proc.h>
#include <mach/mach.h>
#include <mach/vm_region.h>
#include <CoreFoundation/CoreFoundation.h>

/* not declared in the public iOS SDK headers, but exported by libSystem */
extern kern_return_t vm_region(vm_map_t target, vm_address_t *address,
                               vm_size_t *size, vm_region_flavor_t flavor,
                               vm_region_info_t info, mach_msg_type_number_t *count,
                               mach_port_t *object_name);
extern kern_return_t vm_read_overwrite(vm_map_t target, vm_address_t address,
                                       vm_size_t size, vm_address_t data,
                                       vm_size_t *out_size);
extern kern_return_t vm_protect(vm_map_t target, vm_address_t address,
                                vm_size_t size, boolean_t set_maximum, vm_prot_t new_protection);
extern kern_return_t vm_write(vm_map_t target, vm_address_t address,
                              vm_offset_t data, mach_msg_type_number_t data_count);

#define JUDGE_PLIST "/var/mobile/Library/Preferences/org.flos.phira.judgeswitch.plist"
static const uint32_t SIG_MOV_MISS = 0x52800069;  /* mov w9, #3 */
static const uint32_t SIG_STRB = 0x39003109;      /* strb w9, [x8, #0xc] */

static int read_mode(void) {
    int mode = 0;
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(
        NULL, (const UInt8 *)JUDGE_PLIST, strlen(JUDGE_PLIST), false);
    if (url) {
        CFReadStreamRef st = CFReadStreamCreateWithFile(NULL, url);
        if (st) {
            if (CFReadStreamOpen(st)) {
                CFPropertyListRef pl = CFPropertyListCreateWithStream(
                    NULL, st, 0, kCFPropertyListImmutable, NULL, NULL);
                if (pl) {
                    if (CFGetTypeID(pl) == CFDictionaryGetTypeID()) {
                        CFTypeRef v = CFDictionaryGetValue((CFDictionaryRef)pl, CFSTR("mode"));
                        if (v && CFGetTypeID(v) == CFNumberGetTypeID()) {
                            int x = 0;
                            CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &x);
                            mode = x;
                        }
                    }
                    CFRelease(pl);
                }
                CFReadStreamClose(st);
            }
            CFRelease(st);
        }
        CFRelease(url);
    }
    if (mode < 0 || mode > 2) mode = 0;
    return mode;
}

static int find_pid(void) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t sz = 0;
    if (sysctl(mib, 4, NULL, &sz, NULL, 0) != 0 || sz == 0) return -1;
    struct kinfo_proc *procs = malloc(sz);
    if (!procs) return -1;
    if (sysctl(mib, 4, procs, &sz, NULL, 0) != 0) { free(procs); return -1; }
    int n = (int)(sz / sizeof(struct kinfo_proc)), pid = -1;
    for (int i = 0; i < n; i++) {
        if (strcmp(procs[i].kp_proc.p_comm, "phira-main") == 0) {
            pid = procs[i].kp_proc.p_pid;
            break;
        }
    }
    free(procs);
    return pid;
}

static int patch_task(mach_port_t task, uint32_t new_insn) {
    vm_address_t addr = 0;
    vm_size_t size = 0;
    int patched = 0;
    uint8_t *buf = malloc(1 << 20);
    if (!buf) return 0;

    while (!patched) {
        struct vm_region_submap_info_64 info;
        mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
        vm_region_submap_info_data_64_t info64;
        mach_port_t object = MACH_PORT_NULL;
        count = VM_REGION_SUBMAP_INFO_COUNT_64;
        kern_return_t kr = vm_region(task, &addr, &size, VM_REGION_BASIC_INFO_64,
                                     (vm_region_info_t)&info64, &count, &object);
        if (kr != KERN_SUCCESS || size == 0) break;
        if ((info64.protection & VM_PROT_EXECUTE) && size >= 8) {
            vm_address_t cur = addr;
            vm_address_t end = addr + size;
            while (cur + 8 <= end && !patched) {
                vm_size_t chunk = end - cur;
                if (chunk > (1 << 20)) chunk = 1 << 20;
                vm_size_t got = 0;
                if (vm_read_overwrite(task, cur, chunk, (vm_address_t)buf, &got) == KERN_SUCCESS) {
                    for (vm_size_t i = 0; i + 8 <= got; i += 4) {
                        uint32_t a, b;
                        memcpy(&a, buf + i, 4);
                        memcpy(&b, buf + i + 4, 4);
                        if (a == SIG_MOV_MISS && b == SIG_STRB) {
                            vm_address_t at = cur + i;
                            vm_address_t page = at & ~(vm_address_t)0x3fff;
                            if (vm_protect(task, page, 0x4000, FALSE,
                                           VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) == KERN_SUCCESS) {
                                if (vm_write(task, at, (vm_offset_t)&new_insn, 4) == KERN_SUCCESS) {
                                    vm_protect(task, page, 0x4000, FALSE,
                                               VM_PROT_READ | VM_PROT_EXECUTE);
                                    patched = 1;
                                }
                            }
                            break;
                        }
                    }
                }
                cur += chunk;
            }
        }
        addr += size;
    }
    free(buf);
    return patched;
}

int main(void) {
    signal(SIGCHLD, SIG_IGN);
    int last_pid = -1, last_mode = -1;
    for (;;) {
        int mode = read_mode();
        int pid = find_pid();
        if (pid > 0 && (pid != last_pid || mode != last_mode)) {
            mach_port_t task = MACH_PORT_NULL;
            if (task_for_pid(mach_task_self(), pid, &task) == KERN_SUCCESS) {
                uint32_t insn = SIG_MOV_MISS;
                if (mode == 1) insn = 0x52800009;      /* mov w9, #0 -> PERFECT */
                else if (mode == 2) insn = 0x52800029; /* mov w9, #1 -> GOOD */
                if (patch_task(task, insn)) {
                    last_pid = pid;
                    last_mode = mode;
                }
                mach_port_deallocate(mach_task_self(), task);
            }
        }
        if (pid <= 0) last_pid = -1;
        usleep(500000);
    }
    return 0;
}
