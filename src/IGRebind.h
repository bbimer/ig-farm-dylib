//
//  IGRebind.h
//  IGFarm / IGIsolator
//
//  Lightweight Mach-O GOT / lazy-pointer rebinding with iOS 17+ TPRO,
//  VM_PROT_COPY, and PAC (__auth_got) support.
//  Adapted from LiveContainer/litehook (MIT License).
//

#ifndef IGRebind_h
#define IGRebind_h

#include <stdbool.h>
#include <stdint.h>
#include <mach-o/loader.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef bool (*IGRebindImageFilter)(const struct mach_header_64 *header, const char *imagePath);

// Globally rebinds `replacee` -> `replacement` across all currently loaded and
// future dynamically loaded Mach-O images accepted by `filter`.
// The image containing `replacement` is always excluded to prevent recursion.
void IGRebindSymbolGlobal(void *replacee, void *replacement, IGRebindImageFilter filter);

// Returns total number of GOT/lazy pointer slots patched so far.
uint32_t IGRebindGetPatchedSlotCount(void);

#ifdef __cplusplus
}
#endif

#endif /* IGRebind_h */
