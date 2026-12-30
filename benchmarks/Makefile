# SPDX-License-Identifier: MIT
# Works with GNU make 3.81, which macOS ships.

CC      ?= cc
CFLAGS  ?= -O3 -std=c11 -Wall -Wextra
BUILD   ?= build
BENCHES := b1-latency-staircase b2-mlp-chains b3-set-conflicts b4-copy-bandwidth b5-translation b6-line-pingpong b13-store-buffer-litmus b16-gemm-stages b17-spsc-stages b18-lookup-stages

ifeq ($(shell uname -s),Darwin)
RUNNER := ./run_host_a.sh
else
RUNNER := ./run_host_b.sh
endif

.DEFAULT_GOAL := help
.PHONY: help check build run smoke bundle tune restore
.PHONY: strict strict-gcc strict-clang strict-arm64

help:
	@echo "make check     tools, topology and settings; changes nothing"
	@echo "make build     compile the four benchmarks into $(BUILD)/"
	@echo "make run       measure, summarize and bundle; skips finished benchmarks"
	@echo "               one benchmark: make run BENCH=b1-latency-staircase"
	@echo "make bundle    pack the results for copying back"
	@echo "make smoke     small sizes into a temporary directory, never artifacts/"
	@echo "make tune      Host B, needs root: print and apply measurement settings"
	@echo "make restore   Host B, needs root: undo make tune"
	@echo "make strict    warnings as errors with gcc and clang, plus ARM64 objects"

check:
	$(RUNNER) --check

build: $(BENCHES:%=$(BUILD)/%)

run:
	$(RUNNER) $(if $(BENCH),--bench $(BENCH))

smoke:
	$(RUNNER) --smoke

bundle:
	$(RUNNER) --bundle

tune:
	$(RUNNER) --tune-only

restore:
	$(RUNNER) --restore

# The build directory ignores itself, so the root .gitignore needs no entry.
$(BUILD)/.gitignore:
	@mkdir -p $(BUILD)
	@echo '*' > $@

define bench_rule
$(BUILD)/$(1): $(subst -,_,$(1)).c common.h Makefile | $(BUILD)/.gitignore
	$$(CC) $$(CFLAGS) -pthread -DBENCH_CFLAGS='"$$(CFLAGS)"' -o $$@ $$<
endef
$(foreach bench,$(BENCHES),$(eval $(call bench_rule,$(bench))))

# Compiling to an object makes clang assemble the inline ARM64 instructions.
# Stock Ubuntu has only x86-64 C library headers, so two of them are shadowed to
# select the 64-bit layout. With a real cross compiler installed, use instead:
#   make strict-arm64 ARM64_CC=aarch64-linux-gnu-gcc
STRICT   := -O3 -std=c11 -Wall -Wextra -Werror
SHADOW   := $(BUILD)/arm64/include
ARM64_CC ?= clang --target=aarch64-linux-gnu -I$(SHADOW) -isystem /usr/include/x86_64-linux-gnu

strict: strict-gcc strict-clang strict-arm64

strict-gcc strict-clang: strict-%:
	$(MAKE) build CC=$* CFLAGS="$(STRICT)" BUILD=$(BUILD)/$*

strict-arm64: $(BENCHES:%=$(BUILD)/arm64/%.o)

$(SHADOW)/ready: | $(BUILD)/.gitignore
	@mkdir -p $(SHADOW)/bits $(SHADOW)/gnu
	@echo '#define __WORDSIZE 64' > $(SHADOW)/bits/wordsize.h
	@echo '#include <gnu/stubs-64.h>' > $(SHADOW)/gnu/stubs.h
	@printf '#include_next <bits/pthreadtypes-arch.h>\n#undef __cleanup_fct_attribute\n#define __cleanup_fct_attribute\n' > $(SHADOW)/bits/pthreadtypes-arch.h
	@touch $@

define arm64_rule
$(BUILD)/arm64/$(1).o: $(subst -,_,$(1)).c common.h Makefile $(SHADOW)/ready
	$$(ARM64_CC) $$(STRICT) -c -o $$@ $$<
endef
$(foreach bench,$(BENCHES),$(eval $(call arm64_rule,$(bench))))
