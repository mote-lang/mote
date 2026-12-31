CC = cc
CFLAGS = -std=c11 -Wall -Wextra -Wpedantic -Wshadow -O1 -g

# The address sanitizer does not start on every Mac, so test it before relying on it.
ADDRESS := $(shell mkdir -p build && echo 'int main(void) { return 0; }' > build/probe.c && \
	$(CC) -fsanitize=address -o build/probe build/probe.c 2>/dev/null && \
	build/probe 2>/dev/null && echo address,)
SANITIZE = -fsanitize=$(ADDRESS)undefined -fno-sanitize-recover=all -DSEPARATE_BLOCKS

# The compiler makes executable files itself, so an older copy of it in bootstrap/ builds the new one. That one
# then compiles itself twice. Where bootstrap/ has no copy for this system, the C seed makes the first one.
TARGET = $(if $(filter Darwin,$(shell uname -s)),mac,linux)
OLDER = $(or $(wildcard bootstrap/$(TARGET)),build/from-seed)
RUNTIME = runtime/runtime.mt
LIMITS = MOTE_SECONDS=60 MOTE_MEGABYTES=2000

# $(call native,compiler,result) compiles the compiler. The result holds the errors if there are any.
native = (echo "text $(TARGET) $$(wc -c < $(RUNTIME) | tr -d ' ') compiler/mote.mt" && \
	cat $(RUNTIME) compiler/mote.mt) | $(LIMITS) $(1) > $(2) || { cat $(2) >&2; exit 1; }; chmod +x $(2)

build/mote-compiler: compiler/mote.mt $(RUNTIME) $(OLDER)
	@mkdir -p build
	@$(call native,$(OLDER),build/first)
	@$(call native,build/first,build/second)
	@$(call native,build/second,build/third)
	@cmp build/second build/third || { echo 'the compiler does not reproduce itself' >&2; exit 1; }
	@mv build/second $@
	@echo 'the compiler was built, and reproduces itself'

# ---- The way from C, which is kept to check the other one ----
# The seed, in C, compiles stage 1. Each stage compiles the next, and the last one compiles compiler/mote.mt.
# See "Rules for self-hosting" in docs/COMPILER.md.
SOURCES = $(wildcard seed/*.c)
STAGES = $(shell ls compiler/stages | sed 's/[.]mt//' | sort -n)
LAST = $(lastword $(STAGES))
C_RUNTIME = runtime/mote_runtime.h
NATIVE = $(CC) -std=gnu11 -w -O2 -Iruntime

# $(call compile,compiler,source,result) writes result.c, which holds the errors if there are any.
compile = (echo "text build $(2)" && cat $(2)) | $(LIMITS) $(1) > $(3).c || { cat $(3).c >&2; exit 1; }

build/from-seed: compiler/mote.mt build/stage$(LAST) $(C_RUNTIME)
	@$(call compile,build/stage$(LAST),$<,$@)
	$(NATIVE) -o $@ $@.c -lm

build/stage1: compiler/stages/1.mt build/mote-seed $(C_RUNTIME)
	build/mote-seed $< > build/stage1.c
	$(NATIVE) -o $@ build/stage1.c -lm

define stage
build/stage$(1): compiler/stages/$(1).mt build/stage$(shell expr $(1) - 1) $(C_RUNTIME)
	@$$(call compile,build/stage$(shell expr $(1) - 1),$$<,$$@)
	$(NATIVE) -o $$@ $$@.c -lm
endef
$(foreach n,$(filter-out 1,$(STAGES)),$(eval $(call stage,$(n))))

build/mote-seed:$(SOURCES) seed/mote.h
	@mkdir -p build
	$(CC) $(CFLAGS) -o $@ $(SOURCES)

# The same program, which stops at any memory mistake or undefined behaviour. Tests use this one.
build/mote-seed-checked: $(SOURCES) seed/mote.h
	@mkdir -p build
	$(CC) $(CFLAGS) $(SANITIZE) -o $@ $(SOURCES)

.PHONY: test test-c test-seed fuzz compare trust freeze clean
test: build/mote-compiler
	python3 tests/run.py native
	python3 tests/command.py
	python3 tests/reals.py

test-c: build/mote-compiler
	python3 tests/run.py mote

# Builds the compiler without the stored copy. The result must be the same, byte for byte, so nothing can be
# hidden in that copy.
trust: build/mote-compiler build/from-seed
	@$(call native,build/from-seed,build/trusted)
	@cmp build/trusted build/mote-compiler
	@echo 'the way from C leads to the same compiler'

test-seed: build/mote-seed-checked
	@$(if $(ADDRESS),true,echo 'note: no address sanitizer here, so memory mistakes may be missed')
	python3 tests/run.py seed

fuzz: build/mote-compiler
	python3 tests/fuzz.py

compare: build/mote-seed-checked build/stage1
	python3 tests/compare.py

# Makes the current compiler the one that builds the next. After that, its source may use its newest features.
freeze: test trust
	cp compiler/mote.mt compiler/stages/$(shell expr $(LAST) + 1).mt
	@mkdir -p bootstrap
	cp build/mote-compiler bootstrap/$(TARGET)

clean:
	rm -rf build
