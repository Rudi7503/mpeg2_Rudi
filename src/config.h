#ifndef LIBMPEG2_CONFIG_H
#define LIBMPEG2_CONFIG_H

#define PACKAGE "mpeg2dec"
#define VERSION "0.5.1"
#define PACKAGE_NAME "mpeg2dec"
#define PACKAGE_VERSION "0.5.1"
#define PACKAGE_STRING "mpeg2dec 0.5.1"
#define PACKAGE_TARNAME "mpeg2dec"

#define STDC_HEADERS 1
#define HAVE_STDINT_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRING_H 1
#define HAVE_STRINGS_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_UNISTD_H 1
#define HAVE_TIME_H 1
#define HAVE_SYS_TIME_H 1
#define HAVE_STRUCT_TIMEVAL 1
#define TIME_WITH_SYS_TIME 1

#define SIZEOF_CHAR 1
#define SIZEOF_SHORT 2
#define SIZEOF_INT 4
#define SIZEOF_LONG 4
#define SIZEOF_VOIDP 4

#if defined(__m68k__) || defined(__BIG_ENDIAN__) || (defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__)
#define WORDS_BIGENDIAN 1
#endif

#define ATTRIBUTE_ALIGNED_MAX 16
#define HAVE_BUILTIN_EXPECT 1

#ifndef __cplusplus
#define inline __inline__
#endif
#define restrict __restrict

#endif /* LIBMPEG2_CONFIG_H */
