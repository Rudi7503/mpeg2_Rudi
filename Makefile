CC_AMIGA ?= /home/papa/Vampire_V4/ApolloCrossDev/Compilers/GCC-6.50-Dev/bin/m68k-amigaos-gcc
AS_AMIGA ?= /home/papa/Vampire_V4/ApolloCrossDev/Compilers/GCC-6.50-Dev/bin/vasmm68k_mot
CC_HOST  ?= gcc

CFLAGS_COMMON := -O2 -Isrc -Ithird_party/libmpeg2/include -Ithird_party/libmpeg2/libmpeg2
CFLAGS_AMIGA  := $(CFLAGS_COMMON) -I../mpega_rudi_combo/src -m68020 -m68881 -ffast-math -fomit-frame-pointer -noixemul -fno-builtin
CFLAGS_HOST   := $(CFLAGS_COMMON)
ASFLAGS       := -Fhunk -m68080 -opt-speed
LDFLAGS_AMIGA := -noixemul -lm

LIBMPEG2_SRCS := \
	third_party/libmpeg2/libmpeg2/alloc.c \
	third_party/libmpeg2/libmpeg2/cpu_accel.c \
	third_party/libmpeg2/libmpeg2/cpu_state.c \
	third_party/libmpeg2/libmpeg2/decode.c \
	third_party/libmpeg2/libmpeg2/header.c \
	third_party/libmpeg2/libmpeg2/idct.c \
	third_party/libmpeg2/libmpeg2/motion_comp.c \
	third_party/libmpeg2/libmpeg2/slice.c

AMIGA_OBJS := $(LIBMPEG2_SRCS:.c=.amiga.o) src/vob_bench.amiga.o src/saga_display.amiga.o asm/idct_ammx.o asm/mc_ammx.o asm/yuv2saga_ammx.o asm/vlc_68080.o asm/slice_68080_fast.o asm/scan_68080.o
PROF_OBJS  := $(LIBMPEG2_SRCS:.c=.amiga.o) src/vob_bench.prof.o src/saga_display.amiga.o asm/idct_ammx.o asm/mc_ammx.o asm/yuv2saga_ammx.o asm/vlc_68080.o asm/slice_68080.o asm/scan_68080.o
HOST_OBJS  := $(LIBMPEG2_SRCS:.c=.host.o)  src/vob_bench.host.o src/saga_display.host.o

.PHONY: all clean

all: vob_bench vob_bench_prof vob_bench_host idct_harness mc_harness vob_play vob_play_host

vob_play: $(LIBMPEG2_SRCS:.c=.amiga.o) src/demux_ps.amiga.o src/stream_ps.amiga.o src/saga_display.amiga.o src/audio_arne.amiga.o src/vob_play.amiga.o asm/idct_ammx.o asm/mc_ammx.o asm/yuv2saga_ammx.o asm/vlc_68080.o asm/slice_68080_fast.o asm/scan_68080.o
	$(CC_AMIGA) $(CFLAGS_AMIGA) -o $@ $(LIBMPEG2_SRCS:.c=.amiga.o) src/demux_ps.amiga.o src/stream_ps.amiga.o src/saga_display.amiga.o src/audio_arne.amiga.o src/vob_play.amiga.o asm/idct_ammx.o asm/mc_ammx.o asm/yuv2saga_ammx.o asm/vlc_68080.o asm/slice_68080_fast.o asm/scan_68080.o $(LDFLAGS_AMIGA)

vob_play_host: $(LIBMPEG2_SRCS:.c=.host.o) src/demux_ps.host.o src/stream_ps.host.o src/saga_display.host.o src/audio_arne.host.o src/vob_play.host.o
	$(CC_HOST) $(CFLAGS_HOST) -o $@ $(LIBMPEG2_SRCS:.c=.host.o) src/demux_ps.host.o src/stream_ps.host.o src/saga_display.host.o src/audio_arne.host.o src/vob_play.host.o -lm

asm/idct_ammx.o: asm/idct_ammx.s
	$(AS_AMIGA) $(ASFLAGS) $< -o $@

asm/mc_ammx.o: asm/mc_ammx.s
	$(AS_AMIGA) $(ASFLAGS) $< -o $@

asm/yuv2saga_ammx.o: asm/yuv2saga_ammx.s
	$(AS_AMIGA) $(ASFLAGS) $< -o $@

asm/vlc_68080.o: asm/vlc_68080.s
	$(AS_AMIGA) $(ASFLAGS) $< -o $@

asm/slice_68080.o: asm/slice_68080.s
	$(AS_AMIGA) $(ASFLAGS) $< -o $@

asm/slice_68080_fast.o: asm/slice_68080.s
	$(AS_AMIGA) $(ASFLAGS) -DDIRECT_REG=1 $< -o $@

asm/scan_68080.o: asm/scan_68080.s
	$(AS_AMIGA) $(ASFLAGS) $< -o $@

tests/idct_harness.amiga.o: tests/idct_harness.c src/config.h src/mpeg2_prof.h
	$(CC_AMIGA) $(CFLAGS_AMIGA) -c $< -o $@

tests/mc_harness.amiga.o: tests/mc_harness.c src/config.h src/mpeg2_prof.h
	$(CC_AMIGA) $(CFLAGS_AMIGA) -c $< -o $@

idct_harness: $(LIBMPEG2_SRCS:.c=.amiga.o) asm/idct_ammx.o asm/vlc_68080.o asm/slice_68080.o asm/scan_68080.o tests/idct_harness.amiga.o
	$(CC_AMIGA) $(CFLAGS_AMIGA) -o $@ $(LIBMPEG2_SRCS:.c=.amiga.o) asm/idct_ammx.o asm/vlc_68080.o asm/slice_68080.o asm/scan_68080.o tests/idct_harness.amiga.o $(LDFLAGS_AMIGA)

mc_harness: $(LIBMPEG2_SRCS:.c=.amiga.o) asm/mc_ammx.o asm/vlc_68080.o asm/slice_68080.o asm/scan_68080.o tests/mc_harness.amiga.o
	$(CC_AMIGA) $(CFLAGS_AMIGA) -o $@ $(LIBMPEG2_SRCS:.c=.amiga.o) asm/mc_ammx.o asm/vlc_68080.o asm/slice_68080.o asm/scan_68080.o tests/mc_harness.amiga.o $(LDFLAGS_AMIGA)

%.amiga.o: %.c src/config.h
	$(CC_AMIGA) $(CFLAGS_AMIGA) -c $< -o $@

src/vob_bench.prof.o: src/vob_bench.c src/config.h src/mpeg2_prof.h
	$(CC_AMIGA) $(CFLAGS_AMIGA) -DMPEG2_PROFILE -c $< -o $@

%.host.o: %.c src/config.h
	$(CC_HOST) $(CFLAGS_HOST) -c $< -o $@

vob_bench: $(AMIGA_OBJS)
	$(CC_AMIGA) $(CFLAGS_AMIGA) -o $@ $(AMIGA_OBJS) $(LDFLAGS_AMIGA)

vob_bench_prof: $(PROF_OBJS)
	$(CC_AMIGA) $(CFLAGS_AMIGA) -DMPEG2_PROFILE -Wl,--wrap=mpeg2_slice -o $@ $(PROF_OBJS) $(LDFLAGS_AMIGA)

vob_bench_host: $(HOST_OBJS)
	$(CC_HOST) $(CFLAGS_HOST) -o $@ $(HOST_OBJS) -lm

clean:
	rm -f $(AMIGA_OBJS) src/vob_bench.prof.o $(HOST_OBJS) vob_bench vob_bench_prof vob_bench_host
