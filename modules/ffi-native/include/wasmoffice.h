#ifndef WASMOFFICE_H
#define WASMOFFICE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32)
#  if defined(WASMOFFICE_BUILDING_DLL)
#    define WASMOFFICE_API __declspec(dllexport)
#  elif defined(WASMOFFICE_USING_DLL)
#    define WASMOFFICE_API __declspec(dllimport)
#  else
#    define WASMOFFICE_API
#  endif
#elif defined(__GNUC__) || defined(__clang__)
#  define WASMOFFICE_API __attribute__((visibility("default")))
#else
#  define WASMOFFICE_API
#endif

/**
 * Maximum cumulative byte budget for input attachments per `wasmoffice_call`
 * and font payload per `wasmoffice_add_font` (256 MiB).
 *
 * Implementations enforce this budget using overflow-safe subtraction
 * (`len > WASMOFFICE_INPUT_BYTE_BUDGET - total`) before allocating or entering
 * the MoonBit runtime.
 */
#define WASMOFFICE_INPUT_BYTE_BUDGET ((size_t)268435456u)

/**
 * Pointer and length rules:
 * - A zero-length buffer (`len == 0`) permits a `NULL` pointer.
 * - A non-zero length (`len > 0`) with a `NULL` pointer returns
 *   `WASMOFFICE_ERR_INVALID_ARG`.
 * - Input buffers are copied before the call returns; the library never retains
 *   host pointers after returning.
 *
 * Encoding rules:
 * - JSON requests, JSON responses, font identities, and error messages are
 *   UTF-8 encoded byte sequences without a required trailing NUL byte.
 *
 * Allocator and ownership rules:
 * - `wasmoffice_owned_bytes_t` buffers returned with `WASMOFFICE_OK` are
 *   allocated by the library with `malloc` and transferred to the caller.
 * - When `len == 0`, `data` is `NULL`.
 * - Callers must release every returned `wasmoffice_owned_bytes_t` using
 *   `wasmoffice_bytes_free`, which frees `data`, sets `data = NULL`, and sets
 *   `len = 0`. Passing `NULL` or freeing twice is safe.
 *
 * Error ownership and borrow deadline:
 * - `wasmoffice_last_error` returns a borrowed UTF-8 view owned by `ctx`.
 * - The borrowed view remains valid only until the next mutating call on `ctx`
 *   or `wasmoffice_context_free(ctx)`.
 *
 * Threading rules:
 * - Calls operating on the same `wasmoffice_context_t *` must be serialized by
 *   the caller.
 * - Independent contexts may be used concurrently from multiple threads;
 *   internal MoonBit runtime calls are serialized behind a global lock and
 *   runtime initialization runs once via `pthread_once` (POSIX) or
 *   `InitOnceExecuteOnce` (Windows).
 */

typedef enum wasmoffice_format_t {
  WASMOFFICE_FORMAT_INSPECT = 0,
  WASMOFFICE_FORMAT_DOCX = 1,
  WASMOFFICE_FORMAT_XLSX = 2,
  WASMOFFICE_FORMAT_PPTX = 3,
  WASMOFFICE_FORMAT_PDF = 4,
  WASMOFFICE_FORMAT_IMPORTER = 5
} wasmoffice_format_t;

typedef enum wasmoffice_status_t {
  WASMOFFICE_OK = 0,
  WASMOFFICE_ERR_INVALID_ARG = 1,
  WASMOFFICE_ERR_INVALID_UTF8 = 2,
  WASMOFFICE_ERR_BUDGET_EXCEEDED = 3,
  WASMOFFICE_ERR_CLOSED_CONTEXT = 4,
  WASMOFFICE_ERR_NOT_FOUND = 5,
  WASMOFFICE_ERR_INTERNAL = 6,
  WASMOFFICE_ERR_NOT_INITIALIZED = 7
} wasmoffice_status_t;

typedef struct wasmoffice_slice_t {
  const uint8_t *ptr;
  size_t len;
} wasmoffice_slice_t;

typedef struct wasmoffice_owned_bytes_t {
  uint8_t *data;
  size_t len;
} wasmoffice_owned_bytes_t;

typedef struct wasmoffice_context wasmoffice_context_t;

/**
 * Returns the bridge ABI version reported by the MoonBit runtime.
 */
WASMOFFICE_API int32_t wasmoffice_abi_version(void);

/**
 * Returns a static NUL-terminated UTF-8 SDK version string (e.g. "0.0.5").
 * Valid for the lifetime of the process.
 */
WASMOFFICE_API const char *wasmoffice_sdk_version(void);

/**
 * Explicitly initializes the MoonBit native runtime. Thread-safe and
 * idempotent. Other entry points also initialize lazily.
 */
WASMOFFICE_API wasmoffice_status_t wasmoffice_init(void);

/**
 * Creates a new isolated engine context for `format` and stores it in
 * `*out_ctx`. On failure, `*out_ctx` is set to `NULL`.
 */
WASMOFFICE_API wasmoffice_status_t wasmoffice_context_new(
    wasmoffice_format_t format,
    wasmoffice_context_t **out_ctx);

/**
 * Closes `ctx`. Calling this function multiple times on the same context is
 * idempotent and returns `WASMOFFICE_OK`.
 */
WASMOFFICE_API wasmoffice_status_t wasmoffice_context_close(wasmoffice_context_t *ctx);

/**
 * Closes (if still open), destroys the underlying MoonBit handle, and frees
 * all host memory associated with `ctx`. Passing `NULL` is a safe no-op.
 */
WASMOFFICE_API void wasmoffice_context_free(wasmoffice_context_t *ctx);

/**
 * Returns non-zero if `ctx` is `NULL` or already closed, otherwise 0.
 */
WASMOFFICE_API int32_t wasmoffice_context_is_closed(const wasmoffice_context_t *ctx);

/**
 * Registers a font payload with a UTF-8 identity on `ctx`.
 * Inspect contexts return an error JSON envelope (`invalid-operation`).
 * Caller owns `*out_json` and must free it with `wasmoffice_bytes_free`.
 */
WASMOFFICE_API wasmoffice_status_t wasmoffice_add_font(
    wasmoffice_context_t *ctx,
    const uint8_t *font_ptr,
    size_t font_len,
    const uint8_t *id_ptr,
    size_t id_len,
    wasmoffice_owned_bytes_t *out_json);

/**
 * Executes a UTF-8 JSON bridge request on `ctx` with zero or more binary
 * attachments copied into isolated MoonBit buffers.
 * Caller owns `*out_json` and must free it with `wasmoffice_bytes_free`.
 */
WASMOFFICE_API wasmoffice_status_t wasmoffice_call(
    wasmoffice_context_t *ctx,
    const uint8_t *req_ptr,
    size_t req_len,
    const wasmoffice_slice_t *attachments,
    size_t attachment_count,
    wasmoffice_owned_bytes_t *out_json);

/**
 * Consumes output slot `slot` once. When present, `*out_found` is set to 1
 * and `*out_bytes` receives the owned payload (may have `len == 0` and
 * `data == NULL`). When absent, `*out_found` is set to 0 and `*out_bytes` is
 * `{NULL, 0}`.
 */
WASMOFFICE_API wasmoffice_status_t wasmoffice_take_output(
    wasmoffice_context_t *ctx,
    int32_t slot,
    wasmoffice_owned_bytes_t *out_bytes,
    int32_t *out_found);

/**
 * Retrieves the borrowed UTF-8 error message from the last call on `ctx`.
 * Sets `*out_ptr = NULL` and `*out_len = 0` when no error is recorded.
 */
WASMOFFICE_API wasmoffice_status_t wasmoffice_last_error(
    const wasmoffice_context_t *ctx,
    const uint8_t **out_ptr,
    size_t *out_len);

/**
 * Frees a library-owned byte buffer returned via `wasmoffice_owned_bytes_t`
 * and zeroes both fields. Safe on `NULL` or already-freed structs.
 */
WASMOFFICE_API void wasmoffice_bytes_free(wasmoffice_owned_bytes_t *bytes);

#ifdef __cplusplus
}
#endif

#endif /* WASMOFFICE_H */
