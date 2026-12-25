package wasmoffice

import "runtime"

type runtimePinner struct {
	p runtime.Pinner
}

func (rp *runtimePinner) pin(ptr any) {
	rp.p.Pin(ptr)
}

func (rp *runtimePinner) unpin() {
	rp.p.Unpin()
}
