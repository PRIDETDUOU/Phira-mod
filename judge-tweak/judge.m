// PhiraJudge.dylib — judge override tweak for Phira (v0.8.3, phira-main)
// Modes (pref key "mode" in domain org.flos.phira.judgeswitch):
//   0 = off (original: miss stays miss)   1 = miss -> PERFECT   2 = miss -> GOOD
#import <Foundation/Foundation.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <sys/mman.h>
#import <libkern/OSCacheControl.h>
#include <string.h>
#include <unistd.h>
#include <stdlib.h>

static const uint64_t JUDGE_OFF = 0x9424c8;
static const uint32_t INSN_MISS = 0x52800069;    // mov w9, #3
static const uint32_t INSN_PERFECT = 0x52800009; // mov w9, #0
static const uint32_t INSN_GOOD = 0x52800029;    // mov w9, #1

static int read_mode(void) {
    int m = 0;
    CFStringRef domain = CFSTR("org.flos.phira.judgeswitch");
    CFPreferencesAppSynchronize(domain);
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("mode"), domain);
    if (v) {
        if (CFGetTypeID(v) == CFNumberGetTypeID()) {
            int x = 0;
            CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &x);
            m = x;
        } else if (CFGetTypeID(v) == CFStringGetTypeID()) {
            m = atoi([(NSString *)v UTF8String]);
        }
        CFRelease(v);
    }
    if (m < 0 || m > 2) m = 0;
    return m;
}

static void apply_mode(uintptr_t base, int mode) {
    uint32_t insn = INSN_MISS;
    if (mode == 1) insn = INSN_PERFECT;
    else if (mode == 2) insn = INSN_GOOD;

    uintptr_t addr = base + JUDGE_OFF;
    uintptr_t page = addr & ~(uintptr_t)0x3fff;
    kern_return_t kr = vm_protect(mach_task_self(), (vm_address_t)page, 0x4000, 0,
                                 VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) return;
    *(volatile uint32_t *)addr = insn;
    sys_icache_invalidate((void *)addr, 8);
    vm_protect(mach_task_self(), (vm_address_t)page, 0x4000, 0, VM_PROT_READ | VM_PROT_EXECUTE);
}

__attribute__((constructor)) static void phira_judge_init(void) {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        uintptr_t base = (uintptr_t)_dyld_get_image_header(0);
        int last = -1;
        for (;;) {
            int m = read_mode();
            if (m != last) {
                apply_mode(base, m);
                last = m;
            }
            usleep(400000);
        }
    });
}
