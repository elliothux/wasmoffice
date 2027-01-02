#ifndef WASMOFFICE_H
#define WASMOFFICE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#  if defined(WASMOFFICE_BUILDING_DLL)
#    define WO_API __declspec(dllexport)
#  elif defined(WASMOFFICE_USING_DLL)
#    define WO_API __declspec(dllimport)
#  else
#    define WO_API
#  endif
#elif defined(__GNUC__) || defined(__clang__)
#  define WO_API __attribute__((visibility("default")))
#else
#  define WO_API
#endif

/* Maximum input byte budget per call (256 MiB). */
#define WO_INPUT_BYTE_BUDGET ((size_t)268435456u)

typedef enum wo_format_t {
  WO_FORMAT_DOCX = 1,
  WO_FORMAT_XLSX = 2,
  WO_FORMAT_PPTX = 3,
  WO_FORMAT_PDF = 4
} wo_format_t;

typedef enum wo_status_t {
  WO_OK = 0,
  WO_ERR_INVALID_ARG = 1,
  WO_ERR_INVALID_UTF8 = 2,
  WO_ERR_BUDGET_EXCEEDED = 3,
  WO_ERR_CLOSED_CONTEXT = 4,
  WO_ERR_NOT_FOUND = 5,
  WO_ERR_INTERNAL = 6,
  WO_ERR_NOT_INITIALIZED = 7
} wo_status_t;

typedef struct wo_ctx wo_ctx_t;

/*
 * Threading & ownership contract:
 * - All calls into the single MoonBit native runtime are serialized behind a
 *   process-global mutex (pthread_mutex_t on POSIX, CRITICAL_SECTION on Win32).
 * - Runtime initialization runs once via pthread_once / InitOnceExecuteOnce.
 * - Independent contexts may be used concurrently from multiple OS threads.
 * - Non-NULL output buffers returned in *out_json_ptr or *out_bin_ptr are
 *   allocated with malloc and must be freed via wo_bytes_free(ptr, len).
 * - Passing NULL (or len == 0 with NULL ptr) to wo_bytes_free is a safe no-op.
 * - Engine errors (PermissionDenied, Cancelled, VersionMismatch, etc.) are
 *   returned as WO_OK with {"ok":false,"error":{"code":...,"message":...}}.
 * - Transport/ABI errors return non-zero wo_status_t.
 */

WO_API int32_t wo_abi_version(void);

WO_API wo_ctx_t *wo_ctx_new(int32_t format_code);

WO_API wo_status_t wo_ctx_call_json(
    wo_ctx_t *ctx,
    const uint8_t *req_ptr,
    size_t req_len,
    const uint8_t *input_ptr,
    size_t input_len,
    uint8_t **out_json_ptr,
    size_t *out_json_len,
    uint8_t **out_bin_ptr,
    size_t *out_bin_len);

WO_API int32_t wo_cancel_new(void);

WO_API int32_t wo_cancel_trigger(
    int32_t cancel_id,
    const uint8_t *reason_ptr,
    size_t reason_len);

WO_API int32_t wo_cancel_free(int32_t cancel_id);

WO_API wo_status_t wo_ctx_close(wo_ctx_t *ctx);

WO_API void wo_ctx_destroy(wo_ctx_t *ctx);

WO_API int32_t wo_ctx_is_closed(const wo_ctx_t *ctx);

WO_API void wo_bytes_free(uint8_t *ptr, size_t len);

#ifdef __cplusplus
}
#endif

#endif /* WASMOFFICE_H */
