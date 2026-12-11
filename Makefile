LANGC ?= langc
OUT ?= build/lean-tool
PREFIX ?= $(HOME)/.local

.PHONY: all build check fmt test install clean

all: build

build: $(OUT)

$(OUT): lean_tool.lang
	mkdir -p $(dir $(OUT))
	$(LANGC) build lean_tool.lang main -o $(OUT)

check:
	$(LANGC) fmt --check lean_tool.lang
	$(LANGC) check --json lean_tool.lang

fmt:
	$(LANGC) fmt lean_tool.lang > lean_tool.lang.tmp
	mv lean_tool.lang.tmp lean_tool.lang

test: check
	$(LANGC) run lean_tool.lang testSelf

install: $(OUT)
	mkdir -p "$(PREFIX)/bin"
	cp "$(OUT)" "$(PREFIX)/bin/lean-tool"

clean:
	rm -rf build lean_tool.lang.tmp
