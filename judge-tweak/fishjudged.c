// fishjudged — root daemon that patches Phira's judge instruction at runtime.
// mode: 0 = original, 1 = Miss -> PERFECT, 2 = Miss -> GOOD
// Listens to /var/mobile/Library/Preferences/org.flos.phira.judgeswitch.plist
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/proc.h>
#include <mach/mach.h>

/* mach_vm_* are exported by libSystem but not declared by the public iOS SDK */
typedef uint64_t mv_address_t;
typedef uint64_t mv_size_t;
extern kern_return_t mach_vm_region(vm_map_t target, mv_address_t *address, mv_size_t *size,
                                    vm_region_flavor_t flavor, vm_region_info_t info,
                                    mach_msg_type_number_t *info_cnt, mach_port_t *object_name);
extern kern_return_t mach_vm_read_overwrite(vm_map_t target, mv_address_t address, mv_size_t size,
                                            mv_address_t data, mv_size_t *out_size);
extern kern_return_t mach_vm_protect(vm_map_t target, mv_address_t address, mv_size_t size,
                                     boolean_t set_maximum, vm_prot_t new_protection);
extern kern_return_t mach_vm_write(vm_map_t target, mv_address_t address, vm_offset_t data,
                                   mach_msg_type_number_t data_count);

#define MODE_PATH "/var/mobile/Library/Preferences/fishjudge_mode.txt"
#define INSN_MISS 0x52800069u     /* mov w9, #3 */
#define INSN_PERFECT 0x52800009u  /* mov w9, #0 */
#define INSN_GOOD 0x52800029u     /* mov w9, #1 */
#define SIG_STRB 0x39003109u      /* strb w9, [x8, #0xc] */

static int read_mode(void) {
    int mode = 0;
    FILE *f = fopen(MODE_PATH, "r");
    if (f) {
        char buf[16] = {0};
        if (fgets(buf, sizeof(buf), f)) mode = atoi(buf);
        fclose(f);
    }
    return (mode >= 0 && mode <= 2) ? mode : 0;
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
    mv_address_t addr = 0;
    mv_size_t size = 0;
    int patched = 0;
    uint8_t *buf = malloc(1 << 20);
    if (!buf) return 0;

    while (!patched) {
        struct vm_region_submap_info_64 info;
        mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
        mach_port_t object = MACH_PORT_NULL;
        memset(&info, 0, sizeof(info));
        kern_return_t kr = mach_vm_region(task, &addr, &size, VM_REGION_BASIC_INFO_64,
                                          (vm_region_info_t)&info, &count, &object);
        if (kr != KERN_SUCCESS || size == 0) break;
        if ((info.protection & VM_PROT_EXECUTE) && size >= 8) {
            mv_address_t cur = addr, end = addr + size;
            while (cur + 8 <= end && !patched) {
                mv_size_t chunk = end - cur;
                if (chunk > (1 << 20)) chunk = 1 << 20;
                mv_size_t got = 0;
                if (mach_vm_read_overwrite(task, cur, chunk, (mv_address_t)buf, &got) == KERN_SUCCESS) {
                    for (mv_size_t i = 0; i + 8 <= got; i += 4) {
                        uint32_t a, b;
                        memcpy(&a, buf + i, 4);
                        memcpy(&b, buf + i + 4, 4);
                        if (a == INSN_MISS && b == SIG_STRB) {
                            mv_address_t at = cur + i;
                            mv_address_t page = at & ~(mv_address_t)0x3fff;
                            if (mach_vm_protect(task, page, 0x4000, FALSE,
                                                VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) == KERN_SUCCESS) {
                                if (mach_vm_write(task, at, (vm_offset_t)&new_insn, 4) == KERN_SUCCESS) {
                                    mach_vm_protect(task, page, 0x4000, FALSE,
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

static void daemonize(void) {
    pid_t pid = fork();
    if (pid < 0) exit(1);
    if (pid > 0) exit(0);
    setsid();
    pid = fork();
    if (pid < 0) exit(1);
    if (pid > 0) exit(0);
    chdir("/");
    int fd = open("/var/jb/var/log/fishjudged.log", O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) { dup2(fd, 1); dup2(fd, 2); if (fd > 2) close(fd); }
    int nul = open("/dev/null", O_RDONLY);
    if (nul >= 0) { dup2(nul, 0); if (nul > 0) close(nul); }
}

int main(void) {
    signal(SIGCHLD, SIG_IGN);
    daemonize();
    int last_pid = -1, last_mode = -1;
    for (;;) {
        int mode = read_mode();
        int pid = find_pid();
        if (pid > 0 && (pid != last_pid || mode != last_mode)) {
            mach_port_t task = MACH_PORT_NULL;
            kern_return_t tkr = task_for_pid(mach_task_self(), pid, &task);
            if (tkr != KERN_SUCCESS) {
                printf("fishjudged: task_for_pid(%d) failed kr=%d\n", pid, (int)tkr);
                fflush(stdout);
                usleep(2000000);
            }
            if (tkr == KERN_SUCCESS) {
                uint32_t insn = (mode == 1) ? INSN_PERFECT : (mode == 2 ? INSN_GOOD : INSN_MISS);
                int ok = patch_task(task, insn);
                printf("fishjudged: pid=%d mode=%d patched=%d\n", pid, mode, ok);
                fflush(stdout);
                if (ok) {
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
