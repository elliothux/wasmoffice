// Package wasmoffice provides thin cgo bindings over modules/ffi-native/include/wasmoffice.h (ABI 19).
package wasmoffice

/*
#cgo CFLAGS: -I${SRCDIR}/../../modules/ffi-native/include
#cgo linux LDFLAGS: -L${SRCDIR}/../../modules/ffi-native/_build/native/release -lwasmoffice_native -lpthread -ldl -lm
#cgo darwin LDFLAGS: -L${SRCDIR}/../../modules/ffi-native/_build/native/release -lwasmoffice_native -lpthread -lm
#include "wasmoffice.h"
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"errors"
	"fmt"
	"sync"
	"unsafe"
)

const (
	// ExpectedABIVersion is the contracted C ABI version exported by wasmoffice.
	ExpectedABIVersion int32 = 19
	// ExpectedSDKVersion is the contracted SDK version string exported by wasmoffice.
	ExpectedSDKVersion = "0.0.3"
	// InputByteBudget is the cumulative attachment and font byte cap (256 MiB).
	InputByteBudget = 268435456
)

// Format identifies a native engine context format.
type Format int32

const (
	FormatInspect  Format = C.WASMOFFICE_FORMAT_INSPECT
	FormatDocx     Format = C.WASMOFFICE_FORMAT_DOCX
	FormatXlsx     Format = C.WASMOFFICE_FORMAT_XLSX
	FormatPptx     Format = C.WASMOFFICE_FORMAT_PPTX
	FormatPdf      Format = C.WASMOFFICE_FORMAT_PDF
	FormatImporter Format = C.WASMOFFICE_FORMAT_IMPORTER
)

func (f Format) String() string {
	switch f {
	case FormatInspect:
		return "inspect"
	case FormatDocx:
		return "docx"
	case FormatXlsx:
		return "xlsx"
	case FormatPptx:
		return "pptx"
	case FormatPdf:
		return "pdf"
	case FormatImporter:
		return "importer"
	default:
		return fmt.Sprintf("format(%d)", int32(f))
	}
}

// Error is a structured native or bridge error returned by wasmoffice calls.
type Error struct {
	Kind    string
	Code    string
	Message string
	Part    string
	Offset  int64
}

func (e *Error) Error() string {
	if e.Part != "" {
		return fmt.Sprintf("[%s:%s] %s (part=%s)", e.Kind, e.Code, e.Message, e.Part)
	}
	return fmt.Sprintf("[%s:%s] %s", e.Kind, e.Code, e.Message)
}

var (
	initOnce sync.Once
	initErr  error
)

// Init initializes the MoonBit native runtime once and strictly enforces ABI 19 and SDK 0.0.3.
func Init() error {
	initOnce.Do(func() {
		st := C.wasmoffice_init()
		if st != C.WASMOFFICE_OK {
			initErr = statusError(st, "wasmoffice_init failed")
			return
		}
		abi := int32(C.wasmoffice_abi_version())
		if abi != ExpectedABIVersion {
			initErr = &Error{
				Kind:    "library",
				Code:    "abi-mismatch",
				Message: fmt.Sprintf("ABI mismatch: expected %d, got %d", ExpectedABIVersion, abi),
				Offset:  -1,
			}
			return
		}
		cver := C.wasmoffice_sdk_version()
		if cver == nil {
			initErr = &Error{
				Kind:    "library",
				Code:    "sdk-version-mismatch",
				Message: "Native library returned null SDK version",
				Offset:  -1,
			}
			return
		}
		ver := C.GoString(cver)
		if ver != ExpectedSDKVersion {
			initErr = &Error{
				Kind:    "library",
				Code:    "sdk-version-mismatch",
				Message: fmt.Sprintf("SDK version mismatch: expected %q, got %q", ExpectedSDKVersion, ver),
				Offset:  -1,
			}
			return
		}
	})
	return initErr
}

// ABIVersion returns the native library ABI version.
func ABIVersion() int32 {
	return int32(C.wasmoffice_abi_version())
}

// SDKVersion returns the native library SDK version string.
func SDKVersion() string {
	cver := C.wasmoffice_sdk_version()
	if cver == nil {
		return ""
	}
	return C.GoString(cver)
}

func statusError(st C.wasmoffice_status_t, msg string) error {
	switch st {
	case C.WASMOFFICE_ERR_INVALID_ARG:
		return &Error{Kind: "invalid-arg", Code: "invalid-arg", Message: msg, Offset: -1}
	case C.WASMOFFICE_ERR_INVALID_UTF8:
		return &Error{Kind: "invalid-utf8", Code: "invalid-utf8", Message: msg, Offset: -1}
	case C.WASMOFFICE_ERR_BUDGET_EXCEEDED:
		return &Error{Kind: "budget", Code: "limit-exceeded", Message: msg, Offset: -1}
	case C.WASMOFFICE_ERR_CLOSED_CONTEXT:
		return &Error{Kind: "closed", Code: "closed-session", Message: msg, Offset: -1}
	case C.WASMOFFICE_ERR_NOT_FOUND:
		return &Error{Kind: "not-found", Code: "not-found", Message: msg, Offset: -1}
	case C.WASMOFFICE_ERR_NOT_INITIALIZED:
		return &Error{Kind: "library", Code: "not-initialized", Message: msg, Offset: -1}
	default:
		return &Error{Kind: "internal", Code: "internal", Message: msg, Offset: -1}
	}
}

// Session owns a single isolated native engine context and must be released via Close.
type Session struct {
	mu     sync.Mutex
	format Format
	ctx    *C.wasmoffice_context_t
}

// OpenSession initializes the runtime and opens a new isolated context for format.
func OpenSession(format Format) (*Session, error) {
	if err := Init(); err != nil {
		return nil, err
	}
	var ctx *C.wasmoffice_context_t
	st := C.wasmoffice_context_new(C.wasmoffice_format_t(format), &ctx)
	if st != C.WASMOFFICE_OK {
		return nil, statusError(st, fmt.Sprintf("Failed to create %s context", format))
	}
	if ctx == nil {
		return nil, &Error{
			Kind:    "internal",
			Code:    "null-context",
			Message: fmt.Sprintf("Native runtime returned null %s context", format),
			Offset:  -1,
		}
	}
	return &Session{format: format, ctx: ctx}, nil
}

// Format returns the session format.
func (s *Session) Format() Format { return s.format }

// IsClosed reports whether the underlying native context has been closed.
func (s *Session) IsClosed() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.ctx == nil || C.wasmoffice_context_is_closed(s.ctx) != 0
}

// Close deterministically closes and frees the native context. Safe to call multiple times.
func (s *Session) Close() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ctx == nil {
		return nil
	}
	ctx := s.ctx
	s.ctx = nil
	st := C.wasmoffice_context_close(ctx)
	C.wasmoffice_context_free(ctx)
	if st != C.WASMOFFICE_OK {
		return statusError(st, "wasmoffice_context_close failed")
	}
	return nil
}

func (s *Session) ensureOpenLocked() (*C.wasmoffice_context_t, error) {
	if s.ctx == nil || C.wasmoffice_context_is_closed(s.ctx) != 0 {
		return nil, &Error{Kind: "closed", Code: "closed-session", Message: "Session is closed", Offset: -1}
	}
	return s.ctx, nil
}

func lastErrorLocked(ctx *C.wasmoffice_context_t, fallback string) string {
	var ptr *C.uint8_t
	var length C.size_t
	if C.wasmoffice_last_error(ctx, &ptr, &length) == C.WASMOFFICE_OK && ptr != nil && length > 0 {
		return string(C.GoBytes(unsafe.Pointer(ptr), C.int(length)))
	}
	return fallback
}

func copyAndFreeOwned(owned *C.wasmoffice_owned_bytes_t) []byte {
	defer C.wasmoffice_bytes_free(owned)
	if owned.data == nil || owned.len == 0 {
		return []byte{}
	}
	return C.GoBytes(unsafe.Pointer(owned.data), C.int(owned.len))
}

func parseEnvelope(raw []byte) (json.RawMessage, error) {
	var env struct {
		OK    bool            `json:"ok"`
		Value json.RawMessage `json:"value"`
		Error *struct {
			Code    string `json:"code"`
			Message string `json:"message"`
			Part    string `json:"part"`
			Offset  int64  `json:"offset"`
		} `json:"error"`
	}
	if err := json.Unmarshal(raw, &env); err != nil {
		return nil, &Error{Kind: "internal", Code: "invalid-bridge-json", Message: err.Error(), Offset: -1}
	}
	if env.OK {
		if len(env.Value) == 0 {
			return json.RawMessage("null"), nil
		}
		return env.Value, nil
	}
	if env.Error != nil {
		return nil, &Error{
			Kind:    "input",
			Code:    env.Error.Code,
			Message: env.Error.Message,
			Part:    env.Error.Part,
			Offset:  env.Error.Offset,
		}
	}
	return nil, &Error{
		Kind:    "internal",
		Code:    "invalid-bridge-envelope",
		Message: "Bridge response missing ok/error envelope",
		Offset:  -1,
	}
}

// AddFont registers a font payload with identity on this session.
func (s *Session) AddFont(fontBytes []byte, identity string) (json.RawMessage, error) {
	if identity == "" {
		return nil, &Error{Kind: "invalid-arg", Code: "invalid-arg", Message: "Font identity must be non-empty", Offset: -1}
	}
	if len(fontBytes) > InputByteBudget {
		return nil, &Error{Kind: "budget", Code: "limit-exceeded", Message: "Font bytes exceed 256 MiB budget", Offset: -1}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	ctx, err := s.ensureOpenLocked()
	if err != nil {
		return nil, err
	}
	var fPtr *C.uint8_t
	if len(fontBytes) > 0 {
		fPtr = (*C.uint8_t)(unsafe.Pointer(&fontBytes[0]))
	}
	idBytes := []byte(identity)
	idPtr := (*C.uint8_t)(unsafe.Pointer(&idBytes[0]))
	var owned C.wasmoffice_owned_bytes_t
	st := C.wasmoffice_add_font(ctx, fPtr, C.size_t(len(fontBytes)), idPtr, C.size_t(len(idBytes)), &owned)
	if st != C.WASMOFFICE_OK {
		msg := lastErrorLocked(ctx, "wasmoffice_add_font failed")
		C.wasmoffice_bytes_free(&owned)
		return nil, statusError(st, msg)
	}
	return parseEnvelope(copyAndFreeOwned(&owned))
}

// CallJSON sends a JSON request and zero or more binary attachments copied into the MoonBit runtime.
func (s *Session) CallJSON(req any, attachments ...[]byte) (json.RawMessage, error) {
	reqBytes, err := json.Marshal(req)
	if err != nil {
		return nil, err
	}
	total := 0
	var pinner runtimePinner
	defer pinner.unpin()

	var cSlices []C.wasmoffice_slice_t
	if len(attachments) > 0 {
		cSlices = make([]C.wasmoffice_slice_t, len(attachments))
		for i, att := range attachments {
			if len(att) > InputByteBudget-total {
				return nil, &Error{Kind: "budget", Code: "limit-exceeded", Message: "Cumulative attachment bytes exceed 256 MiB budget", Offset: -1}
			}
			total += len(att)
			if len(att) > 0 {
				p := &att[0]
				pinner.pin(p)
				cSlices[i] = C.wasmoffice_slice_t{
					ptr: (*C.uint8_t)(unsafe.Pointer(p)),
					len: C.size_t(len(att)),
				}
			}
		}
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	ctx, err := s.ensureOpenLocked()
	if err != nil {
		return nil, err
	}
	var slicePtr *C.wasmoffice_slice_t
	if len(cSlices) > 0 {
		slicePtr = &cSlices[0]
	}
	var reqPtr *C.uint8_t
	if len(reqBytes) > 0 {
		reqPtr = (*C.uint8_t)(unsafe.Pointer(&reqBytes[0]))
	}
	var owned C.wasmoffice_owned_bytes_t
	st := C.wasmoffice_call(ctx, reqPtr, C.size_t(len(reqBytes)), slicePtr, C.size_t(len(cSlices)), &owned)
	if st != C.WASMOFFICE_OK {
		msg := lastErrorLocked(ctx, "wasmoffice_call failed")
		C.wasmoffice_bytes_free(&owned)
		return nil, statusError(st, msg)
	}
	return parseEnvelope(copyAndFreeOwned(&owned))
}

// Execute pairs a JSON request payload with a strongly typed response value T.
func Execute[T any](s *Session, req any, attachments ...[]byte) (T, error) {
	var zero T
	if s == nil {
		return zero, errors.New("wasmoffice: nil session")
	}
	raw, err := s.CallJSON(req, attachments...)
	if err != nil {
		return zero, err
	}
	var out T
	if err := json.Unmarshal(raw, &out); err != nil {
		return zero, &Error{Kind: "internal", Code: "response-deserialize", Message: err.Error(), Offset: -1}
	}
	return out, nil
}

// TakeOutput consumes output byte slot once and returns a Go-owned copy.
func (s *Session) TakeOutput(slot int32) ([]byte, bool, error) {
	if slot < 0 {
		return nil, false, &Error{Kind: "invalid-arg", Code: "invalid-arg", Message: fmt.Sprintf("Negative output slot: %d", slot), Offset: -1}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	ctx, err := s.ensureOpenLocked()
	if err != nil {
		return nil, false, err
	}
	var owned C.wasmoffice_owned_bytes_t
	var found C.int32_t
	st := C.wasmoffice_take_output(ctx, C.int32_t(slot), &owned, &found)
	if st != C.WASMOFFICE_OK {
		msg := lastErrorLocked(ctx, "wasmoffice_take_output failed")
		C.wasmoffice_bytes_free(&owned)
		return nil, false, statusError(st, msg)
	}
	data := copyAndFreeOwned(&owned)
	return data, found != 0, nil
}
