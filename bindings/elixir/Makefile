MIX_APP_PATH ?= $(CURDIR)/_build/dev/lib/wasmoffice
PRIV_DIR = $(MIX_APP_PATH)/priv
NIF_SO = $(PRIV_DIR)/wasmoffice_nif.so

CC ?= cc
CFLAGS = -O2 -fPIC -Wall -Wextra -I"$(ERTS_INCLUDE_DIR)" -Ic_src

UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Darwin)
  LDFLAGS = -dynamiclib -undefined dynamic_lookup
else
  LDFLAGS = -shared -ldl
endif

all: $(NIF_SO) fetch_native

$(PRIV_DIR):
	mkdir -p "$(PRIV_DIR)"

$(NIF_SO): c_src/wasmoffice_nif.c c_src/wasmoffice.h | $(PRIV_DIR)
	$(CC) $(CFLAGS) c_src/wasmoffice_nif.c -o "$(NIF_SO)" $(LDFLAGS)

fetch_native: | $(PRIV_DIR)
	elixir scripts/fetch_native.exs "$(PRIV_DIR)"

clean:
	rm -f "$(NIF_SO)"
