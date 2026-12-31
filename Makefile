CC = cc
CFLAGS = -std=c11 -Wall -Wextra -Wpedantic -Wshadow -O1 -g

# The address sanitizer does not start on every Mac, so test it before relying on it.
ADDRESS := $(shell mkdir -p build && echo 'int main(void) { return 0; }' > build/probe.c && \
	$(CC) -fsanitize=address -o build/probe build/probe.c 2>/dev/null && \
	build/probe 2>/dev/null && echo address,)
SANITIZE = -fsanitize=$(ADDRESS)undefined -fno-sanitize-recover=all -DSEPARATE_BLOCKS

SOURCES = $(wildcard compiler/*.c)

build/mote-parse: $(SOURCES) compiler/mote.h
	@mkdir -p build
	$(CC) $(CFLAGS) -o $@ $(SOURCES)

# The same program, which stops at any memory mistake or undefined behaviour. Tests use this one.
build/mote-parse-checked: $(SOURCES) compiler/mote.h
	@mkdir -p build
	$(CC) $(CFLAGS) $(SANITIZE) -o $@ $(SOURCES)

.PHONY: test fuzz clean
test: build/mote-parse-checked
	@$(if $(ADDRESS),true,echo 'note: no address sanitizer here, so memory mistakes may be missed')
	python3 tests/run.py

fuzz: build/mote-parse-checked
	python3 tests/fuzz.py

clean:
	rm -rf build
