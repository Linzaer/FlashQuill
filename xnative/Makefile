BUILD ?= ../target/xnative
AUDIO ?= ../target/xasr-audio
DEPS := $(AUDIO)/deps
KNF := $(DEPS)/kaldi-native-fbank-1.23.3
KISS := $(DEPS)/kissfft-febd4caeed32e33ad8b2e0bb5ea77542c40f18ec
CXX := clang++
RUSTC ?= rustc
PYTHON ?= python3
FLAGS := -O3 -DNDEBUG -std=c++17 -MMD -MP -arch arm64 -mcpu=apple-m1 -Wall -ffp-contract=off -Iinclude -I$(KNF) -I$(KISS) $(EXTRA)
OBJS := $(addprefix $(BUILD)/,sme.o dispatch.o ops.o embedding.o encoder.o decoder.o bias.o api.o softmax.o)
DEPOBJS := $(addprefix $(AUDIO)/obj/,feature-window.o mel-computations.o kaldi-math.o kiss_fft.o kiss_fftr.o)
LIB := $(BUILD)/libxnative.a
.PHONY: all pack deps
all: $(BUILD)/xasr
deps: $(DEPS)/.verified
$(DEPS)/.verified: tools/deps.sh
	bash $< $(DEPS)
$(OBJS) $(DEPOBJS): Makefile
$(OBJS): | deps
$(AUDIO)/obj:
	mkdir -p $@
AUDIO_FLAGS := -O3 -DNDEBUG -MMD -MP -fvisibility=hidden -arch arm64 -I$(KNF) -I$(KISS)
$(filter %/kiss_fft.o %/kiss_fftr.o,$(DEPOBJS)): $(AUDIO)/obj/%.o: $(DEPS)/.verified | $(AUDIO)/obj
	clang $(AUDIO_FLAGS) -ffast-math -c $(KISS)/$*.c -o $@
$(filter-out %/kiss_fft.o %/kiss_fftr.o,$(DEPOBJS)): $(AUDIO)/obj/%.o: $(DEPS)/.verified | $(AUDIO)/obj
	$(CXX) $(AUDIO_FLAGS) -std=c++17 -ffp-contract=on -c $(KNF)/kaldi-native-fbank/csrc/$*.cc -o $@
$(BUILD):
	mkdir -p $@
$(BUILD)/sme.o: FLAGS := $(filter-out -mcpu=apple-m1,$(FLAGS)) -march=armv8.6-a+sme2+nosve
$(BUILD)/%.o: src/%.cpp | $(BUILD)
	$(CXX) $(FLAGS) -c $< -o $@
$(LIB): $(OBJS) $(DEPOBJS)
	libtool -static -o $@ $^
$(BUILD)/xasr: src/cli.rs src/native.rs $(LIB) $(BUILD)/libxasr_core.rlib
	$(RUSTC) $(RUSTFLAGS) $< --extern xasr_core=$(BUILD)/libxasr_core.rlib -L $(BUILD) -l static=xnative -l c++ -o $@
pack: | $(BUILD)
	$(PYTHON) tools/pack.py "$(XASR_SOURCE)" $(BUILD)/model.xai
	cp "$(XASR_SOURCE)/tokens.txt" "$(BUILD)/tokens.txt"
-include $(wildcard $(BUILD)/*.d)

MAC := ../src-tauri/mac
HOST := $(addprefix $(BUILD)/mac-,host.o hud.o delivery.o settings.o preferences.o run.o)
FRAMEWORKS := QuartzCore AppKit Carbon UniformTypeIdentifiers ServiceManagement CoreAudio AVFoundation AudioToolbox ApplicationServices
MACFLAGS := -O3 -arch arm64 -MMD -MP -fobjc-arc -fblocks -DXASR_NATIVE -Wall -Wno-unused-parameter
RUSTFLAGS := -C link-arg=$(shell clang -print-resource-dir)/lib/darwin/libclang_rt.osx.a --edition 2021 -C opt-level=3
export MACOSX_DEPLOYMENT_TARGET := 15.0
$(HOST) $(BUILD)/libxasr_core.rlib: Makefile
$(BUILD)/mac-%.o: $(MAC)/%.m | $(BUILD)
	clang $(MACFLAGS) -c $< -o $@
$(BUILD)/mac-run.o: app/run.m | $(BUILD)
	clang $(MACFLAGS) -c $< -o $@
$(BUILD)/libxasr_core.rlib: $(wildcard ../core/src/*.rs) | $(BUILD)
	$(RUSTC) $(RUSTFLAGS) --crate-type=rlib --crate-name xasr_core ../core/src/lib.rs -o $@
$(BUILD)/xasr-mac: app/host.rs app/passes.rs src/native.rs ../src-tauri/src/engine.rs $(BUILD)/libxasr_core.rlib $(HOST) $(LIB)
	$(RUSTC) $(RUSTFLAGS) $< --extern xasr_core=$(BUILD)/libxasr_core.rlib -L $(BUILD) -l static=xnative -l c++ $(addprefix -C link-arg=,$(HOST)) $(addprefix -l framework=,$(FRAMEWORKS)) -o $@
.PHONY: app
app: $(BUILD)/xasr-mac $(BUILD)/xasr
OUTPUT ?= ../dist
$(BUILD)/check-words: tools/check_words.rs $(BUILD)/libxasr_core.rlib
	$(RUSTC) $(RUSTFLAGS) $< --extern xasr_core=$(BUILD)/libxasr_core.rlib -o $@
.PHONY: package check-words
check-words: $(BUILD)/check-words
	$(BUILD)/check-words "$(BUILD)/tokens.txt"
package: app check-words
	bash tools/package.sh "$(BUILD)" "$(OUTPUT)" "$(KNF)" "$(KISS)"

$(BUILD)/test-api: tests/api.cpp $(LIB)
	$(CXX) $(FLAGS) $< $(LIB) -o $@
.PHONY: check-api sanitize
MODEL ?= $(BUILD)/model.xai
check-api: $(BUILD)/test-api
	$(BUILD)/test-api "$(MODEL)" "$(PCM)"
sanitize:
	$(MAKE) BUILD="$(BUILD)/san" EXTRA="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer" MODEL="$(abspath $(MODEL))" PCM="$(abspath $(PCM))" check-api

$(BUILD)/test-segments: tests/segments.rs src/native.rs app/passes.rs $(BUILD)/libxasr_core.rlib $(LIB)
	$(RUSTC) $(RUSTFLAGS) $< --extern xasr_core=$(BUILD)/libxasr_core.rlib -L $(BUILD) -l static=xnative -l c++ -o $@
.PHONY: test-bins
test-bins: $(BUILD)/test-api $(BUILD)/test-segments

.PHONY: check-settings
check-settings:
	@set -e; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	for mode in legacy native; do \
	  flags=""; if [ "$$mode" = native ]; then flags="-DXASR_NATIVE -DXASR_SETTINGS_TEST"; fi; \
	  clang -fobjc-arc -fblocks -I$(MAC) $$flags $(addprefix -framework ,$(FRAMEWORKS)) \
	    ../tests/mac/settings_check.m -o "$$dir/$$mode-$$(basename "$$dir")"; \
	  "$$dir/$$mode-$$(basename "$$dir")"; \
	done

# Explicit opt-in because Carbon must really reserve the two test shortcuts.
.PHONY: check-shortcuts
check-shortcuts: $(filter-out $(BUILD)/mac-host.o $(BUILD)/mac-run.o,$(HOST))
	@set -e; dir=$$(mktemp -d); trap 'rm -rf "$$dir"' EXIT; \
	clang -DXASR_NATIVE -fobjc-arc -fblocks -I$(MAC) ../tests/mac/shortcut_check.m $^ \
	    $(addprefix -framework ,$(FRAMEWORKS)) -o "$$dir/events"; \
	"$$dir/events"

.PHONY: setup-signing
setup-signing:
	@bash tools/local-signing.sh setup

.PHONY: update-local
update-local:
	@bash tools/update-local.sh
.PHONY: check-bias
$(BUILD)/test-bias: tests/bias.cpp $(LIB)
	$(CXX) $(FLAGS) $< $(LIB) -o $@
check-bias: $(BUILD)/test-bias
	$(BUILD)/test-bias
