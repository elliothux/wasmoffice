#include "../../include/wasmoffice.h"

#include "moonbit.h"

#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#  ifndef WIN32_LEAN_AND_MEAN
#    define WIN32_LEAN_AND_MEAN
#  endif
#  include <windows.h>
#else
#  include <pthread.h>
#endif

/* MoonBit-exported entry points from capi.mbt.
 * RC contract on the MoonBit native backend:
 * - moonbit_bytes_t arguments are BORROWED by the callee; C must call
 *   moonbit_decref() on each argument after the call returns.
 * - moonbit_bytes_t return values are OWNED by C; C must call
 *   moonbit_decref() after copying out the bytes.
 */
extern int32_t wo_mbt_abi_version(void);
extern int32_t wo_mbt_ctx_new(int32_t format_code);
extern int32_t wo_mbt_ctx_close(int32_t id);
extern int32_t wo_mbt_ctx_destroy(int32_t id);
extern moonbit_bytes_t wo_mbt_ctx_call(
    int32_t id,
    moonbit_bytes_t req_utf8,
    moonbit_bytes_t input_bytes,
    int32_t has_input);
extern moonbit_bytes_t wo_mbt_ctx_take_latest_output(int32_t id);
extern int32_t wo_mbt_cancel_new(void);
extern int32_t wo_mbt_cancel_trigger(
    int32_t cancel_id,
    moonbit_bytes_t reason_utf8);
extern int32_t wo_mbt_cancel_free(int32_t cancel_id);

enum {
  WO_TAG_OK = 0,
  WO_TAG_INVALID_UTF8 = 1,
  WO_TAG_CLOSED = 2,
  WO_TAG_NOT_FOUND = 3
};

struct wo_ctx {
  int32_t handle_id;
  int32_t format_code;
  int32_t closed;
};

#ifdef _WIN32
static INIT_ONCE g_init_once = INIT_ONCE_STATIC_INIT;
static CRITICAL_SECTION g_mbt_lock;
#  define WO_LOCK() EnterCriticalSection(&g_mbt_lock)
#  define WO_UNLOCK() LeaveCriticalSection(&g_mbt_lock)
#else
static pthread_once_t g_init_once = PTHREAD_ONCE_INIT;
static pthread_mutex_t g_mbt_lock = PTHREAD_MUTEX_INITIALIZER;
#  define WO_LOCK() pthread_mutex_lock(&g_mbt_lock)
#  define WO_UNLOCK() pthread_mutex_unlock(&g_mbt_lock)
#endif

static int g_initialized = 0;

static void init_runtime(void) {
#ifdef _WIN32
  InitializeCriticalSection(&g_mbt_lock);
#endif
  moonbit_init();
  g_initialized = 1;
}

#ifdef _WIN32
static BOOL CALLBACK init_runtime_win32(
    PINIT_ONCE init_once,
    PVOID param,
    PVOID *context) {
  (void)init_once;
  (void)param;
  (void)context;
  init_runtime();
  return TRUE;
}

static void ensure_init(void) {
  (void)InitOnceExecuteOnce(&g_init_once, init_runtime_win32, NULL, NULL);
}
#else
static void ensure_init(void) {
  (void)pthread_once(&g_init_once, init_runtime);
}
#endif

static moonbit_bytes_t make_mbt_bytes(const uint8_t *ptr, size_t len) {
  if (len > (size_t)INT32_MAX) {
    return NULL;
  }
  moonbit_bytes_t b = moonbit_make_bytes_raw((int32_t)len);
  if (b == NULL) {
    return NULL;
  }
  if (len > 0 && ptr != NULL) {
    memcpy(b, ptr, len);
  }
  return b;
}

static wo_status_t copy_to_owned(
    const uint8_t *ptr,
    size_t len,
    uint8_t **out_ptr,
    size_t *out_len) {
  *out_ptr = NULL;
  *out_len = 0;
  if (len == 0) {
    return WO_OK;
  }
  uint8_t *buf = (uint8_t *)malloc(len);
  if (buf == NULL) {
    return WO_ERR_INTERNAL;
  }
  memcpy(buf, ptr, len);
  *out_ptr = buf;
  *out_len = len;
  return WO_OK;
}

WO_API int32_t wo_abi_version(void) {
  ensure_init();
  if (!g_initialized) {
    return -1;
  }
  WO_LOCK();
  int32_t version = wo_mbt_abi_version();
  WO_UNLOCK();
  return version;
}

WO_API wo_ctx_t *wo_ctx_new(int32_t format_code) {
  if (format_code < WO_FORMAT_DOCX || format_code > WO_FORMAT_PDF) {
    return NULL;
  }
  ensure_init();
  if (!g_initialized) {
    return NULL;
  }
  wo_ctx_t *ctx = (wo_ctx_t *)calloc(1, sizeof(*ctx));
  if (ctx == NULL) {
    return NULL;
  }
  WO_LOCK();
  int32_t id = wo_mbt_ctx_new(format_code);
  WO_UNLOCK();
  if (id <= 0) {
    free(ctx);
    return NULL;
  }
  ctx->handle_id = id;
  ctx->format_code = format_code;
  ctx->closed = 0;
  return ctx;
}

WO_API wo_status_t wo_ctx_call_json(
    wo_ctx_t *ctx,
    const uint8_t *req_ptr,
    size_t req_len,
    const uint8_t *input_ptr,
    size_t input_len,
    uint8_t **out_json_ptr,
    size_t *out_json_len,
    uint8_t **out_bin_ptr,
    size_t *out_bin_len) {
  if (out_json_ptr != NULL) {
    *out_json_ptr = NULL;
  }
  if (out_json_len != NULL) {
    *out_json_len = 0;
  }
  if (out_bin_ptr != NULL) {
    *out_bin_ptr = NULL;
  }
  if (out_bin_len != NULL) {
    *out_bin_len = 0;
  }
  if (ctx == NULL || out_json_ptr == NULL || out_json_len == NULL) {
    return WO_ERR_INVALID_ARG;
  }
  if (req_len > 0 && req_ptr == NULL) {
    return WO_ERR_INVALID_ARG;
  }
  if (input_len > 0 && input_ptr == NULL) {
    return WO_ERR_INVALID_ARG;
  }
  if (req_len > WO_INPUT_BYTE_BUDGET || input_len > WO_INPUT_BYTE_BUDGET) {
    return WO_ERR_BUDGET_EXCEEDED;
  }

  ensure_init();
  if (!g_initialized) {
    return WO_ERR_NOT_INITIALIZED;
  }

  int32_t has_input = (input_ptr != NULL || input_len > 0) ? 1 : 0;

  WO_LOCK();
  if (ctx->closed || ctx->handle_id <= 0) {
    WO_UNLOCK();
    return WO_ERR_CLOSED_CONTEXT;
  }
  moonbit_bytes_t req_b = make_mbt_bytes(req_ptr, req_len);
  if (req_b == NULL) {
    WO_UNLOCK();
    return WO_ERR_INTERNAL;
  }
  moonbit_bytes_t in_b = make_mbt_bytes(input_ptr, input_len);
  if (in_b == NULL) {
    moonbit_decref(req_b);
    WO_UNLOCK();
    return WO_ERR_INTERNAL;
  }
  moonbit_bytes_t res = wo_mbt_ctx_call(ctx->handle_id, req_b, in_b, has_input);
  moonbit_decref(req_b);
  moonbit_decref(in_b);

  if (res == NULL) {
    WO_UNLOCK();
    return WO_ERR_INTERNAL;
  }
  int32_t total_len = Moonbit_array_length(res);
  if (total_len < 1) {
    moonbit_decref(res);
    WO_UNLOCK();
    return WO_ERR_INTERNAL;
  }
  uint8_t tag = res[0];
  const uint8_t *payload = res + 1;
  size_t payload_len = (size_t)(total_len - 1);

  wo_status_t status = WO_OK;
  if (tag == WO_TAG_OK) {
    status = copy_to_owned(payload, payload_len, out_json_ptr, out_json_len);
  } else if (tag == WO_TAG_INVALID_UTF8) {
    status = WO_ERR_INVALID_UTF8;
  } else if (tag == WO_TAG_CLOSED) {
    ctx->closed = 1;
    status = WO_ERR_CLOSED_CONTEXT;
  } else if (tag == WO_TAG_NOT_FOUND) {
    status = WO_ERR_NOT_FOUND;
  } else {
    status = WO_ERR_INTERNAL;
  }
  moonbit_decref(res);

  if (status == WO_OK) {
    moonbit_bytes_t bin_res = wo_mbt_ctx_take_latest_output(ctx->handle_id);
    if (bin_res != NULL) {
      if (out_bin_ptr != NULL && out_bin_len != NULL) {
        int32_t bin_total = Moonbit_array_length(bin_res);
        if (bin_total >= 1 && bin_res[0] == 1) {
          wo_status_t bin_st = copy_to_owned(
              bin_res + 1,
              (size_t)(bin_total - 1),
              out_bin_ptr,
              out_bin_len);
          if (bin_st != WO_OK) {
            free(*out_json_ptr);
            *out_json_ptr = NULL;
            *out_json_len = 0;
            status = bin_st;
          }
        }
      }
      moonbit_decref(bin_res);
    }
  }
  WO_UNLOCK();
  return status;
}

WO_API int32_t wo_cancel_new(void) {
  ensure_init();
  if (!g_initialized) {
    return -1;
  }
  WO_LOCK();
  int32_t id = wo_mbt_cancel_new();
  WO_UNLOCK();
  return id;
}

WO_API int32_t wo_cancel_trigger(
    int32_t cancel_id,
    const uint8_t *reason_ptr,
    size_t reason_len) {
  if (reason_len > 0 && reason_ptr == NULL) {
    return -1;
  }
  if (reason_len > WO_INPUT_BYTE_BUDGET) {
    return -1;
  }
  ensure_init();
  if (!g_initialized) {
    return -1;
  }
  WO_LOCK();
  moonbit_bytes_t reason_b = make_mbt_bytes(reason_ptr, reason_len);
  if (reason_b == NULL) {
    WO_UNLOCK();
    return -1;
  }
  int32_t rc = wo_mbt_cancel_trigger(cancel_id, reason_b);
  moonbit_decref(reason_b);
  WO_UNLOCK();
  return rc;
}

WO_API int32_t wo_cancel_free(int32_t cancel_id) {
  ensure_init();
  if (!g_initialized) {
    return 0;
  }
  WO_LOCK();
  int32_t rc = wo_mbt_cancel_free(cancel_id);
  WO_UNLOCK();
  return rc;
}

WO_API wo_status_t wo_ctx_close(wo_ctx_t *ctx) {
  if (ctx == NULL) {
    return WO_ERR_INVALID_ARG;
  }
  ensure_init();
  if (!g_initialized) {
    return WO_ERR_NOT_INITIALIZED;
  }
  WO_LOCK();
  if (ctx->closed) {
    WO_UNLOCK();
    return WO_OK;
  }
  int32_t rc = wo_mbt_ctx_close(ctx->handle_id);
  ctx->closed = 1;
  WO_UNLOCK();
  return rc == 0 ? WO_OK : WO_ERR_NOT_FOUND;
}

WO_API void wo_ctx_destroy(wo_ctx_t *ctx) {
  if (ctx == NULL) {
    return;
  }
  if (g_initialized) {
    WO_LOCK();
    if (ctx->handle_id > 0) {
      (void)wo_mbt_ctx_destroy(ctx->handle_id);
      ctx->handle_id = 0;
    }
    ctx->closed = 1;
    WO_UNLOCK();
  }
  free(ctx);
}

WO_API int32_t wo_ctx_is_closed(const wo_ctx_t *ctx) {
  if (ctx == NULL) {
    return 1;
  }
  if (!g_initialized) {
    return ctx->closed;
  }
  WO_LOCK();
  int32_t closed = ctx->closed;
  WO_UNLOCK();
  return closed;
}

WO_API void wo_bytes_free(uint8_t *ptr, size_t len) {
  (void)len;
  free(ptr);
}
