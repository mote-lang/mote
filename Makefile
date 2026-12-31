CC = cc
CFLAGS = -std=c11 -Wall -Wextra -Wpedantic -Wshadow -O1 -g

# The address sanitizer does not start on every Mac, so test it before relying on it.
ADDRESS := $(shell mkdir -p build && echo 'int main(void) { return 0; }' > build/probe.c && \
	$(CC) -fsanitize=address -o build/probe build/probe.c 2>/dev/null && \
	build/probe 2>/dev/null && echo address,)
SANITIZE = -fsanitize=$(ADDRESS)undefined -fno-sanitize-recover=all -DSEPARATE_BLOCKS

# The compiler is built in steps. The seed, in C, compiles stage 1. Each stage compiles the next, and the
# last one compiles compiler/mote.mote. See "Rules for self-hosting" in docs/COMPILER.md.
SOURCES = $(wildcard seed/*.c)
STAGES = $(shell ls compiler/stages | sed 's/[.]mote//' | sort -n)
LAST = $(lastword $(STAGES))
RUNTIME = runtime/mote_runtime.h
NATIVE = $(CC) -std=gnu11 -w -O2 -Iruntime
LIMITS = MOTE_SECONDS=60 MOTE_MEGABYTES=2000

# $(call compile,compiler,source,result) writes result.c, which holds the errors if there are any.
compile = (echo "text build $(2)" && cat $(2)) | $(LIMITS) $(1) > $(3).c || { cat $(3).c >&2; exit 1; }

build/mote-compiler: compiler/mote.mote build/stage$(LAST) $(RUNTIME)
	@$(call compile,build/stage$(LAST),$<,build/first)
	@$(NATIVE) -o build/first build/first.c -lm
	@$(call compile,build/first,$<,build/second)
	@$(NATIVE) -o build/second build/second.c -lm
	@$(call compile,build/second,$<,build/third)
	@cmp build/second.c build/third.c || { echo 'the compiler does not reproduce itself' >&2; exit 1; }
	@mv build/second $@
	@echo 'the compiler was built, and reproduces itself'

build/stage1: compiler/stages/1.mote build/mote-seed $(RUNTIME)
	build/mote-seed $< > build/stage1.c
	$(NATIVE) -o $@ build/stage1.c -lm

define stage
build/stage$(1): compiler/stages/$(1).mote build/stage$(shell expr $(1) - 1) $(RUNTIME)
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

.PHONY: test test-seed fuzz compare freeze clean
test: build/mote-compiler
	python3 tests/run.py mote
	python3 tests/command.py

test-seed: build/mote-seed-checked
	@$(if $(ADDRESS),true,echo 'note: no address sanitizer here, so memory mistakes may be missed')
	python3 tests/run.py seed

fuzz: build/mote-compiler
	python3 tests/fuzz.py

compare: build/mote-seed-checked build/stage1
	python3 tests/compare.py

# Makes the current compiler the next stage. After that, its source may use its newest features.
freeze: test
	cp compiler/mote.mote compiler/stages/$(shell expr $(LAST) + 1).mote

clean:
	rm -rf build
