# The compiler is written in Mote and makes executable files itself. So a stored copy of it, in bootstrap/,
# builds the new one, which then compiles itself twice.
# `arm` is Linux on 64-bit ARM.
TARGET = $(if $(filter Darwin,$(shell uname -s)),mac,$(if $(filter aarch64 arm64,$(shell uname -m)),arm,linux))
# Another compiler can take the place of the stored one: make -B OLDER=path/to/mote-compiler
OLDER = bootstrap/$(TARGET)
RUNTIME = runtime/runtime.mt
# The modules of the compiler: every other file in compiler/. Their order changes the result, so it is fixed.
MODULES = $(shell find compiler -name '*.mt' ! -path compiler/mote.mt | LC_ALL=C sort)
LIMITS = MOTE_SECONDS=60 MOTE_MEGABYTES=2000

# $(call compile,compiler,system,result) compiles the compiler. The result holds the errors if there are any.
compile = (for m in $(MODULES:compiler/%.mt=%); do \
		echo "module $$(wc -c < compiler/$$m.mt | tr -d ' ') $$m"; done && \
	echo "text $(2) $$(wc -c < $(RUNTIME) | tr -d ' ') compiler/mote.mt" && \
	cat $(RUNTIME) $(MODULES) compiler/mote.mt) | $(LIMITS) $(1) > $(3) || { cat $(3) >&2; exit 1; }; chmod +x $(3)

all: build/mote-compiler build/mote-start

build/mote-compiler: compiler/mote.mt $(MODULES) $(RUNTIME) $(OLDER)
	@mkdir -p build
	@$(call compile,$(OLDER),$(TARGET),build/first)
	@$(call compile,build/first,$(TARGET),build/second)
	@$(call compile,build/second,$(TARGET),build/third)
	@cmp build/second build/third || { echo 'the compiler does not reproduce itself' >&2; exit 1; }
	@mv build/second $@
	@echo 'the compiler was built, and reproduces itself'

# The helper that starts a program without a file. All of it belongs to the runtime, so the program itself is empty.
build/mote-start: build/mote-compiler $(RUNTIME) runtime/start.mt
	@(echo "text $(TARGET) $$(cat $(RUNTIME) runtime/start.mt | wc -c | tr -d ' ') start" && \
		cat $(RUNTIME) runtime/start.mt) | $(LIMITS) build/mote-compiler > $@ || { cat $@ >&2; rm $@; exit 1; }
	@chmod +x $@

.PHONY: all test fuzz linux arm bench chain hooks package freeze clean
test: all
	python3 tests/run.py
	python3 tests/command.py
	python3 tests/reals.py
	python3 tests/network.py

fuzz: build/mote-compiler
	python3 tests/fuzz.py

# Builds and tests on Linux, in a container that can change nothing here.
linux:
	docker run --rm --network none -v "$(CURDIR)":/mote:ro python:3 sh -c 'mkdir /w && cd /mote && \
		cp -R Makefile README.md bin VERSION bootstrap compiler docs runtime std tests /w && cd /w && \
		make test && python3 tests/fuzz.py 1000'

# The same for Linux on ARM. Docker emulates the processor if this one is another, which is slow. The second container
# runs damaged programs for both processors, which must do the same.
arm: build/mote-compiler
	@$(call compile,build/mote-compiler,arm,build/for-arm)
	docker run --rm --network none --platform linux/arm64 -v "$(CURDIR)":/mote:ro python:3 sh -c 'mkdir /w && cd /mote && \
		cp -R Makefile README.md bin VERSION bootstrap compiler docs runtime std tests /w && cd /w && \
		make OLDER=/mote/build/for-arm test'
	docker run --rm --network none --platform linux/amd64 -v "$(CURDIR)":/mote:ro python:3 sh -c 'mkdir /w && cd /mote && \
		cp -R Makefile README.md bin VERSION bootstrap compiler docs runtime std tests /w && cd /w && \
		make && python3 tests/fuzz.py 1000 --also-arm'

# Measures the compiler and its programs against Rust, Go and C, in a container.
bench:
	python3 tests/bench/bench.py

# Rebuilds every stored compiler with the one before it, from the git history. See tests/chain.py.
chain:
	python3 tests/chain.py

# Lets git check each commit, so that the chain cannot break.
hooks:
	@git config core.hooksPath .githooks
	@git config push.followTags true

# Makes the files of a release, for macOS and Linux. The steps of a release are in docs/COMPILER.md.
package: test chain
	python3 tools/package.py

# Stores the current compiler as the one that builds the next. After that, its source may use its newest
# features. Commit the files in bootstrap/ together with the source that they were made from.
freeze: test hooks
	@$(call compile,build/mote-compiler,mac,build/for-mac)
	@$(call compile,build/mote-compiler,linux,build/for-linux)
	@$(call compile,build/mote-compiler,arm,build/for-arm)
	cp build/for-mac bootstrap/mac
	cp build/for-linux bootstrap/linux
	cp build/for-arm bootstrap/arm

clean:
	rm -rf build
