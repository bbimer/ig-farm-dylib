//
//  IGRebind.c
//  IGFarm / IGIsolator
//
//  Self-contained Mach-O symbol rebinding for jailed iOS 14-26 (arm64/arm64e).
//  Handles __DATA_CONST/__got, __DATA/__la_symbol_ptr, __AUTH_CONST/__auth_got,
//  TPRO (A17+/M3+), VM_PROT_COPY, and dynamic image loading.
//  Based on LiveContainer/litehook (MIT License).
//

#include "IGRebind.h"

#include <dlfcn.h>
#include <mach/mach.h>
#include <mach/vm_prot.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <ptrauth.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#if defined(__arm64__) || defined(__aarch64__)

#define IG_COMM_PAGE_START_ADDRESS       (0x0000000FFFFFC000ULL)
#define IG_COMM_PAGE_TPRO_WRITE_ENABLE   (IG_COMM_PAGE_START_ADDRESS + 0x0D0)
#define IG_COMM_PAGE_TPRO_WRITE_DISABLE  (IG_COMM_PAGE_START_ADDRESS + 0x0D8)

static bool ig_tpro_is_supported(void) {
    return (*(volatile uint64_t *)IG_COMM_PAGE_TPRO_WRITE_ENABLE) != 0;
}

__attribute__((naked))
static bool ig_thread_self_tpro_is_writeable(void) {
    __asm__ __volatile__ (
        "mrs x0, s3_6_c15_c1_5\n"
        "ubfx x0, x0, #0x24, #1\n"
        "ret\n"
    );
}

static void ig_thread_self_restrict_tpro_to_rw(void) {
    __asm__ __volatile__ (
        "mov x0, %0\n"
        "ldr x0, [x0]\n"
        "msr s3_6_c15_c1_5, x0\n"
        "isb sy\n"
        :: "r" (IG_COMM_PAGE_TPRO_WRITE_ENABLE)
        : "memory", "x0"
    );
}

static void ig_thread_self_restrict_tpro_to_ro(void) {
    __asm__ __volatile__ (
        "mov x0, %0\n"
        "ldr x0, [x0]\n"
        "msr s3_6_c15_c1_5, x0\n"
        "isb sy\n"
        :: "r" (IG_COMM_PAGE_TPRO_WRITE_DISABLE)
        : "memory", "x0"
    );
}

__attribute__((noinline, naked))
static volatile kern_return_t ig_raw_vm_protect(mach_port_name_t target,
                                                vm_address_t address,
                                                vm_size_t size,
                                                boolean_t set_maximum,
                                                vm_prot_t new_protection) {
    __asm__ __volatile__ (
        "mov x16, #-14\n"
        "svc 0x80\n"
        "ret\n"
    );
}

#else

static bool ig_tpro_is_supported(void) { return false; }
static bool ig_thread_self_tpro_is_writeable(void) { return false; }
static void ig_thread_self_restrict_tpro_to_rw(void) {}
static void ig_thread_self_restrict_tpro_to_ro(void) {}
static kern_return_t ig_raw_vm_protect(mach_port_name_t target,
                                       vm_address_t address,
                                       vm_size_t size,
                                       boolean_t set_maximum,
                                       vm_prot_t new_protection) {
    return vm_protect(target, address, size, set_maximum, new_protection);
}

#endif

static kern_return_t ig_unprotect_page(vm_address_t addr, vm_size_t size) {
    vm_address_t pageStart = addr & ~(vm_address_t)(vm_page_size - 1);
    vm_size_t pageSize = ((addr + size - pageStart) + vm_page_size - 1) & ~(vm_size_t)(vm_page_size - 1);
    kern_return_t kr = ig_raw_vm_protect(mach_task_self(), pageStart, pageSize, false,
                                         VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (kr != KERN_SUCCESS) {
        kr = vm_protect(mach_task_self(), pageStart, pageSize, false,
                        VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    }
    return kr;
}

typedef struct {
    const struct mach_header_64 *sourceHeader;
    void *replacee;
    void *replacement;
    IGRebindImageFilter filter;
} IGGlobalRebindEntry;

static pthread_mutex_t gRebindLock = PTHREAD_MUTEX_INITIALIZER;
static IGGlobalRebindEntry *gRebinds = NULL;
static uint32_t gRebindCount = 0;
static bool gDyldCallbackRegistered = false;
static volatile uint32_t gPatchedSlotCount = 0;

static void ig_rebind_in_section(const struct mach_header_64 *targetHeader,
                                 const struct section_64 *section,
                                 void *replacee,
                                 void *replacement) {
    char segname[17];
    char sectname[17];
    memcpy(segname, section->segname, 16);
    segname[16] = '\0';
    memcpy(sectname, section->sectname, 16);
    sectname[16] = '\0';

    unsigned long sectionSize = 0;
    uint8_t *sectionStart = getsectiondata(targetHeader, segname, sectname, &sectionSize);
    if (!sectionStart || sectionSize < sizeof(void *)) {
        return;
    }

    bool isAuth = (strcmp(sectname, "__auth_got") == 0);
    void **symbolPointers = (void **)sectionStart;
    void *strippedReplacee = ptrauth_strip(ptrauth_auth_function(replacee, ptrauth_key_function_pointer, 0),
                                           ptrauth_key_function_pointer);

    uint32_t ptrCount = (uint32_t)(sectionSize / sizeof(void *));
    for (uint32_t i = 0; i < ptrCount; i++) {
        void *slotPtr = symbolPointers[i];
        if (!slotPtr) continue;

        void *candidate = slotPtr;
        if (isAuth) {
            candidate = ptrauth_strip(ptrauth_auth_function(slotPtr, ptrauth_key_function_pointer, &symbolPointers[i]),
                                      ptrauth_key_function_pointer);
        }

        if (candidate == strippedReplacee) {
            bool tproWritable = false;
            bool needsTPRORevert = false;
            if (ig_tpro_is_supported()) {
                if (!ig_thread_self_tpro_is_writeable()) {
                    ig_thread_self_restrict_tpro_to_rw();
                    needsTPRORevert = true;
                }
                tproWritable = true;
            }

            kern_return_t kr = ig_unprotect_page((vm_address_t)&symbolPointers[i], sizeof(void *));
            if (kr == KERN_SUCCESS || tproWritable) {
                if (isAuth) {
                    symbolPointers[i] = ptrauth_auth_and_resign(replacement,
                                                                ptrauth_key_function_pointer, 0,
                                                                ptrauth_key_process_independent_code,
                                                                &symbolPointers[i]);
                } else {
                    symbolPointers[i] = ptrauth_strip(replacement, ptrauth_key_function_pointer);
                }
                __sync_fetch_and_add(&gPatchedSlotCount, 1);
            }

            if (needsTPRORevert) {
                ig_thread_self_restrict_tpro_to_ro();
            }
        }
    }
}

static void ig_rebind_in_image(const struct mach_header_64 *header,
                               void *replacee,
                               void *replacement) {
    if (!header || header->magic != MH_MAGIC_64) return;

    const struct load_command *lcp = (const struct load_command *)((uintptr_t)header + sizeof(struct mach_header_64));
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (lcp->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lcp;
            if (strncmp(seg->segname, "__AUTH_CONST", 16) == 0 ||
                strncmp(seg->segname, "__DATA_CONST", 16) == 0 ||
                strncmp(seg->segname, "__DATA", 16) == 0) {
                const struct section_64 *sections = (const struct section_64 *)((uintptr_t)seg + sizeof(struct segment_command_64));
                for (uint32_t j = 0; j < seg->nsects; j++) {
                    uint32_t secType = sections[j].flags & SECTION_TYPE;
                    if (secType == S_LAZY_SYMBOL_POINTERS || secType == S_NON_LAZY_SYMBOL_POINTERS) {
                        ig_rebind_in_section(header, &sections[j], replacee, replacement);
                    }
                }
            }
        }
        if (lcp->cmdsize == 0) break;
        lcp = (const struct load_command *)((uintptr_t)lcp + lcp->cmdsize);
    }
}

static const char *ig_resolve_image_path(const struct mach_header_64 *header) {
    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (dladdr((const void *)header, &info) != 0 && info.dli_fname != NULL) {
        return info.dli_fname;
    }
    return NULL;
}

static void ig_apply_rebind_to_image(const struct mach_header_64 *mh,
                                     const char *imagePath,
                                     const IGGlobalRebindEntry *entry) {
    if (!mh || mh == entry->sourceHeader) return;
    if (entry->filter && !entry->filter(mh, imagePath)) return;
    ig_rebind_in_image(mh, entry->replacee, entry->replacement);
}

static void ig_dyld_image_added_callback(const struct mach_header *mh, intptr_t vmaddr_slide) {
    (void)vmaddr_slide;
    if (!mh || mh->magic != MH_MAGIC_64) return;
    const struct mach_header_64 *mh64 = (const struct mach_header_64 *)mh;
    const char *imagePath = ig_resolve_image_path(mh64);

    pthread_mutex_lock(&gRebindLock);
    uint32_t count = gRebindCount;
    IGGlobalRebindEntry *snapshot = NULL;
    if (count > 0 && gRebinds) {
        snapshot = (IGGlobalRebindEntry *)malloc(sizeof(IGGlobalRebindEntry) * count);
        if (snapshot) {
            memcpy(snapshot, gRebinds, sizeof(IGGlobalRebindEntry) * count);
        }
    }
    pthread_mutex_unlock(&gRebindLock);

    if (snapshot) {
        for (uint32_t i = 0; i < count; i++) {
            ig_apply_rebind_to_image(mh64, imagePath, &snapshot[i]);
        }
        free(snapshot);
    }
}

void IGRebindSymbolGlobal(void *replacee, void *replacement, IGRebindImageFilter filter) {
    if (!replacee || !replacement) return;

    Dl_info repInfo;
    memset(&repInfo, 0, sizeof(repInfo));
    if (dladdr(replacement, &repInfo) == 0 || repInfo.dli_fbase == NULL) {
        return;
    }
    const struct mach_header_64 *sourceHeader = (const struct mach_header_64 *)repInfo.dli_fbase;

    pthread_mutex_lock(&gRebindLock);

    IGGlobalRebindEntry *grown = (IGGlobalRebindEntry *)realloc(gRebinds, sizeof(IGGlobalRebindEntry) * (gRebindCount + 1));
    if (!grown) {
        pthread_mutex_unlock(&gRebindLock);
        return;
    }
    gRebinds = grown;
    IGGlobalRebindEntry entry;
    entry.sourceHeader = sourceHeader;
    entry.replacee = replacee;
    entry.replacement = replacement;
    entry.filter = filter;
    gRebinds[gRebindCount++] = entry;

    bool shouldRegisterDyld = !gDyldCallbackRegistered;
    gDyldCallbackRegistered = true;

    pthread_mutex_unlock(&gRebindLock);

    if (shouldRegisterDyld) {
        _dyld_register_func_for_add_image(ig_dyld_image_added_callback);
    }

    uint32_t imgCount = _dyld_image_count();
    for (uint32_t i = 0; i < imgCount; i++) {
        const struct mach_header *mh = _dyld_get_image_header(i);
        const char *name = _dyld_get_image_name(i);
        if (mh && mh->magic == MH_MAGIC_64) {
            ig_apply_rebind_to_image((const struct mach_header_64 *)mh, name, &entry);
        }
    }
}

uint32_t IGRebindGetPatchedSlotCount(void) {
    return gPatchedSlotCount;
}
